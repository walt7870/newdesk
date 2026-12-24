//! 同账号免密直连（协议见 desk-hub docs/web-control.md「同账号客户端直连」）。
//!
//! 主控端登录后连自己账号下的设备：向 desk-hub 要一次性凭证，当作密码走 RustDesk 原有的加盐挑战；
//! 被控端本地密码对不上时，把 salt、challenge 和收到的应答交给 desk-hub 比对，对上即放行。
//! 凭证只在 desk-hub 内存里，60 秒过期、用一次作废；被控端拿不到凭证本身。日志里不打令牌和凭证。

use hbb_common::{
    anyhow::anyhow,
    config::{Config, LocalConfig},
    log, ResultType,
};
use serde_json::json;
use std::time::Duration;

/// poll 里声明的能力名（与 desk-hub 的 CAP_ACCOUNT_TICKET 一致）。
pub const CAP_ACCOUNT_TICKET: &str = "account-ticket";
/// 被控端设置项：为 N 时不接受网页会话和同账号免密直连（与 web_agent 共用）。
const OPTION_ALLOW_WEB_SESSION: &str = "allow-web-session";
const DEFAULT_VIEWER_NAME: &str = "同账号设备";
const MAX_VIEWER_NAME_CHARS: usize = 64;
/// 连接流程在等这个请求，超时就放弃，照原来的密码 / 点击接受流程走。
const TICKET_TIMEOUT: Duration = Duration::from_secs(4);

fn valid_ticket(t: &str) -> bool {
    t.len() == 32 && t.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
}

fn sanitize_viewer_name(name: &str) -> String {
    let cleaned: String = name
        .chars()
        .filter(|c| !c.is_control())
        .collect::<String>()
        .trim()
        .chars()
        .take(MAX_VIEWER_NAME_CHARS)
        .collect();
    if cleaned.is_empty() {
        DEFAULT_VIEWER_NAME.to_owned()
    } else {
        cleaned
    }
}

async fn post_json(
    url: &str,
    token: &str,
    body: &serde_json::Value,
) -> ResultType<(u16, String)> {
    let client = crate::hbbs_http::create_http_client_async_with_url_strict(url).await?;
    let resp = client
        .post(url)
        .bearer_auth(token)
        .json(body)
        .timeout(TICKET_TIMEOUT)
        .send()
        .await
        .map_err(|err| anyhow!("{}", err))?;
    let status = resp.status().as_u16();
    let text = resp.text().await.map_err(|err| anyhow!("{}", err))?;
    Ok((status, text))
}


/// desk-hub 地址与本机统一登录令牌；没登录、用的公共服务器时返回 None。
fn api_and_token() -> Option<(String, String)> {
    let api = crate::common::get_api_server(
        Config::get_option("api-server"),
        Config::get_option("custom-rendezvous-server"),
    );
    if api.is_empty() || crate::is_public(&api) {
        return None;
    }
    let token = LocalConfig::get_option_from_file("access_token")
        .trim()
        .to_owned();
    if token.is_empty() {
        return None;
    }
    Some((api, token))
}

/// 主控端：连本账号下的设备前向 desk-hub 要一次性凭证（当作密码用）。
/// 对方不在本账号、未登录或版本不支持时返回 None，照原来的密码 / 点击接受流程走。
pub async fn fetch_account_ticket(peer_id: &str) -> Option<String> {
    let (api, token) = api_and_token()?;
    let url = format!("{}/api/connect-ticket", api);
    let body = json!({ "id": peer_id });
    match post_json(&url, &token, &body).await {
        Ok((200, text)) => {
            let v: serde_json::Value = serde_json::from_str(&text).ok()?;
            let t = v.get("ticket")?.as_str()?.to_owned();
            if valid_ticket(&t) {
                log::info!("account ticket issued for {}", peer_id);
                Some(t)
            } else {
                None
            }
        }
        Ok((status, _)) => {
            log::info!("no account ticket for {}: HTTP {}", peer_id, status);
            None
        }
        Err(err) => {
            log::info!("no account ticket for {}: {}", peer_id, err);
            None
        }
    }
}

/// 被控端：本地密码对不上时，把 salt、challenge 和收到的应答交给 desk-hub 比对同账号凭证。
/// 通过返回查看者的统一登录显示名。关掉「允许网页 / 同账号免密连接」时不核验。
pub async fn verify_account_ticket(salt: &str, challenge: &str, response: &[u8]) -> Option<String> {
    if response.is_empty() || Config::get_option(OPTION_ALLOW_WEB_SESSION) == "N" {
        return None;
    }
    let (api, token) = api_and_token()?;
    let url = format!("{}/api/connect-ticket/verify", api);
    let body = json!({
        "id": Config::get_id(),
        "uuid": crate::encode64(hbb_common::get_uuid()),
        "salt": salt,
        "challenge": challenge,
        "response": crate::encode64(response),
    });
    match post_json(&url, &token, &body).await {
        Ok((200, text)) => {
            let v: serde_json::Value = serde_json::from_str(&text).ok()?;
            let name = v
                .get("viewer_name")
                .and_then(|n| n.as_str())
                .map(sanitize_viewer_name)
                .unwrap_or_else(|| DEFAULT_VIEWER_NAME.to_owned());
            Some(name)
        }
        Ok((status, _)) => {
            log::info!("account ticket not accepted: HTTP {}", status);
            None
        }
        Err(err) => {
            log::info!("account ticket verify failed: {}", err);
            None
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ticket_format() {
        assert!(valid_ticket("0123456789abcdef0123456789abcdef"));
        assert!(!valid_ticket("0123456789ABCDEF0123456789abcdef"));
        assert!(!valid_ticket("short"));
    }

    #[test]
    fn viewer_name_is_sanitized() {
        assert_eq!(sanitize_viewer_name("  牛\u{7}万成 "), "牛万成");
        assert_eq!(sanitize_viewer_name(""), DEFAULT_VIEWER_NAME);
    }
}
