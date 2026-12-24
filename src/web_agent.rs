//! 网页控制被控端：已统一登录时长轮询 desk-hub 取浏览器的 WebRTC offer，作为 answerer
//! 建 `WebRTCStream`，通道打开后交给现有连接层处理（RustDesk 协议原样跑在 DataChannel 上）。
//!
//! 协议见 remotedesk 仓库 `docs/web-control.md`。要点：
//! - `POST {api}/api/web-agent/poll`（Bearer access_token，body `{"id","uuid"}`），服务端最多挂 25 秒；
//!   有 offer 回 `{"session","offer","viewer_name"}`，没有回 `{}`。
//! - 不用 trickle：answer 等 ICE 收集完再 `POST {api}/api/web-agent/answer`；失败回 `{"session","error"}`。
//! - 经这里建立的连接在 `ConnectionMeta::web_session` 上打标记，连接层据此免密、跳过点击接受。
//!
//! 整个进程只跑一份（`start` 内有守卫），和 `RendezvousMediator::start_all` 在同一进程。

use std::{
    net::{IpAddr, Ipv4Addr, SocketAddr},
    sync::atomic::{AtomicBool, Ordering},
    time::Duration,
};

use hbb_common::{
    anyhow::anyhow,
    config::{self, Config, LocalConfig, CONNECT_TIMEOUT},
    log,
    tokio::{self, time::Instant},
    webrtc::WebRTCStream,
    ResultType, Stream,
};
use serde::Deserialize;
use serde_json::json;

use crate::{
    rendezvous_mediator::AnswererSlot,
    server::{ConnectionMeta, ServerPtr, WebSessionInfo},
};

/// 设置项：为 `N` 时不轮询、不接受网页会话（默认允许）。
pub const OPTION_ALLOW_WEB_SESSION: &str = "allow-web-session";

/// 网页会话在连接层使用的对端地址。WebRTC 流拿不到浏览器真实地址，连接层又按地址做
/// IP 白名单、未授权连接的每地址名额和登录失败计数，所以给所有网页会话一个固定的
/// RFC 5737 文档保留地址（TEST-NET-1）：不会与任何真实来源（包括本机回环）混淆，
/// 管理员也可以在 IP 白名单里单独放行它。
pub const WEB_SESSION_PEER_ADDR: SocketAddr =
    SocketAddr::new(IpAddr::V4(Ipv4Addr::new(192, 0, 2, 1)), 0);

/// 服务端最多挂起 25 秒，客户端超时留 5 秒余量。
const POLL_TIMEOUT: Duration = Duration::from_secs(30);
const ANSWER_TIMEOUT: Duration = Duration::from_secs(12);
/// 未登录 / 被关闭 / 服务端说 token 无效时，隔多久再看一次。
const LOGIN_CHECK_INTERVAL: Duration = Duration::from_secs(10);
/// 两次 poll 的最小间隔：服务端若不挂起而是立即回 `{}`，也不至于空转。
const MIN_POLL_INTERVAL: Duration = Duration::from_secs(1);
const BACKOFF_INITIAL: Duration = Duration::from_secs(1);
const BACKOFF_MAX: Duration = Duration::from_secs(60);
/// `get_local_endpoint` 自身不设上限（等 ICE 收集完），这里兜底。STUN 不通时收集会卡到
/// 各候选超时；desk-hub 从创建起 60 秒未应答就置失败，这里远小于它。
const ICE_GATHER_TIMEOUT: Duration = Duration::from_secs(10);

const MAX_SESSION_LEN: usize = 128;
const MAX_OFFER_LEN: usize = 256 * 1024;
const MAX_VIEWER_NAME_CHARS: usize = 64;
const DEFAULT_VIEWER_NAME: &str = "网页用户";
/// 同账号免密直连：poll 里声明的能力名（与 desk-hub 的 CAP_ACCOUNT_TICKET 一致）。
const CAP_ACCOUNT_TICKET: &str = crate::account_ticket::CAP_ACCOUNT_TICKET;

static STARTED: AtomicBool = AtomicBool::new(false);

/// 启动轮询任务；同一进程重复调用只有第一次生效。须在 tokio 运行时内调用。
pub fn start(server: ServerPtr) {
    if STARTED.swap(true, Ordering::SeqCst) {
        return;
    }
    log::info!("web agent started");
    tokio::spawn(run(server));
}

/// 一次 poll 所需的现场信息；token 每轮都从配置文件现读，所以登出、换号立即生效。
#[derive(Clone)]
struct PollContext {
    api: String,
    token: String,
    id: String,
    uuid: String,
}

impl PollContext {
    fn current() -> Option<Self> {
        if !web_session_allowed(&Config::get_option(OPTION_ALLOW_WEB_SESSION)) {
            return None;
        }
        if config::option2bool("stop-service", &Config::get_option("stop-service")) {
            return None;
        }
        let api = crate::common::get_api_server(
            Config::get_option("api-server"),
            Config::get_option("custom-rendezvous-server"),
        );
        if api.is_empty() || crate::is_public(&api) {
            return None;
        }
        // LocalConfig 由界面进程写，不经 IPC 同步到服务进程：读文件而不是读内存缓存。
        let token = LocalConfig::get_option_from_file("access_token")
            .trim()
            .to_owned();
        if token.is_empty() {
            return None;
        }
        let id = Config::get_id();
        if id.is_empty() {
            return None;
        }
        Some(Self {
            api,
            token,
            id,
            uuid: crate::encode64(hbb_common::get_uuid()),
        })
    }
}

fn web_session_allowed(option: &str) -> bool {
    option != "N"
}

/// 浏览器的一次连接请求。
#[derive(Debug, Clone, PartialEq, Eq)]
struct WebOffer {
    session: String,
    offer: String,
    viewer_name: String,
}

#[derive(Debug, PartialEq, Eq)]
enum PollReply {
    /// 没有待处理的 offer。
    Idle,
    Offer(WebOffer),
    /// 有会话号但 offer 不可用：给 desk-hub 回错误，让浏览器尽快看到失败。
    Invalid { session: String, reason: &'static str },
}

#[derive(Deserialize, Default)]
struct RawPollReply {
    #[serde(default)]
    session: String,
    #[serde(default)]
    offer: String,
    #[serde(default)]
    viewer_name: String,
}

fn valid_session(session: &str) -> bool {
    !session.is_empty()
        && session.len() <= MAX_SESSION_LEN
        && session
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
}

/// 显示名：去掉控制字符、首尾空白，截到 64 个字符；为空时用默认名。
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

fn parse_poll_reply(body: &str) -> ResultType<PollReply> {
    let value: serde_json::Value = serde_json::from_str(body)?;
    if !value.is_object() {
        return Err(anyhow!("poll reply is not a JSON object"));
    }
    let raw: RawPollReply = serde_json::from_value(value)?;
    if raw.session.is_empty() {
        return Ok(PollReply::Idle);
    }
    if !valid_session(&raw.session) {
        return Err(anyhow!("invalid web session id in poll reply"));
    }
    // 空 offer 会让 WebRTCStream::new 把本机当成 offerer，必须在这里挡住。
    if raw.offer.is_empty()
        || raw.offer.len() > MAX_OFFER_LEN
        || !hbb_common::webrtc::is_webrtc_endpoint(&raw.offer)
    {
        return Ok(PollReply::Invalid {
            session: raw.session,
            reason: "连接请求格式不正确",
        });
    }
    Ok(PollReply::Offer(WebOffer {
        session: raw.session,
        offer: raw.offer,
        viewer_name: sanitize_viewer_name(&raw.viewer_name),
    }))
}

#[derive(Debug, PartialEq, Eq)]
enum StatusClass {
    Ok,
    /// token 失效或未登录：按未登录处理，10 秒后再看。
    Unauthorized,
    /// 403（设备不属于该账号）、5xx 等：退避重试。
    Failed,
}

fn classify_status(status: u16) -> StatusClass {
    match status {
        200..=299 => StatusClass::Ok,
        401 => StatusClass::Unauthorized,
        _ => StatusClass::Failed,
    }
}

/// 指数退避：1、2、4 … 秒，最长 60 秒；成功一次就复位。
#[derive(Debug)]
struct Backoff {
    next: Duration,
}

impl Backoff {
    fn new() -> Self {
        Self {
            next: BACKOFF_INITIAL,
        }
    }

    fn reset(&mut self) {
        self.next = BACKOFF_INITIAL;
    }

    fn next_delay(&mut self) -> Duration {
        let delay = self.next;
        self.next = (self.next * 2).min(BACKOFF_MAX);
        delay
    }
}

fn web_session_meta(viewer_name: &str) -> ConnectionMeta {
    ConnectionMeta {
        web_session: Some(WebSessionInfo {
            viewer_name: viewer_name.to_owned(),
        }),
        ..Default::default()
    }
}

/// POST JSON，带 Bearer token，返回状态码和正文。只走 HTTPS 严格客户端：不做不校验证书的回退，
/// 也不走会重放请求的 TCP 代理回退（poll 的 offer 只下发一次，重放会丢）。日志里不打 token。
async fn post_json(
    url: &str,
    token: &str,
    body: &serde_json::Value,
    timeout: Duration,
) -> ResultType<(u16, String)> {
    let client = crate::hbbs_http::create_http_client_async_with_url_strict(url).await?;
    let resp = client
        .post(url)
        .bearer_auth(token)
        .json(body)
        .timeout(timeout)
        .send()
        .await
        .map_err(|err| anyhow!("{}", err))?;
    let status = resp.status().as_u16();
    let text = resp.text().await.map_err(|err| anyhow!("{}", err))?;
    Ok((status, text))
}

enum PollError {
    Unauthorized,
    Other(String),
}

async fn poll_once(ctx: &PollContext) -> Result<PollReply, PollError> {
    let url = format!("{}/api/web-agent/poll", ctx.api);
    // caps：声明本机支持同账号免密直连，desk-hub 才会给连本机的主控端签凭证。
    let body = json!({ "id": ctx.id, "uuid": ctx.uuid, "caps": [CAP_ACCOUNT_TICKET] });
    let (status, text) = post_json(&url, &ctx.token, &body, POLL_TIMEOUT)
        .await
        .map_err(|err| PollError::Other(format!("request failed: {}", err)))?;
    match classify_status(status) {
        StatusClass::Ok => {
            parse_poll_reply(&text).map_err(|err| PollError::Other(format!("bad reply: {}", err)))
        }
        StatusClass::Unauthorized => Err(PollError::Unauthorized),
        StatusClass::Failed if status == 403 => Err(PollError::Other(
            "HTTP 403: device id/uuid does not belong to the logged-in account".to_owned(),
        )),
        StatusClass::Failed => Err(PollError::Other(format!("HTTP {}", status))),
    }
}

async fn run(server: ServerPtr) {
    let mut backoff = Backoff::new();
    let mut warned_plain_http = false;
    loop {
        let Some(ctx) = PollContext::current() else {
            backoff.reset();
            tokio::time::sleep(LOGIN_CHECK_INTERVAL).await;
            continue;
        };
        if !ctx.api.starts_with("https://") {
            if !warned_plain_http {
                log::warn!("web agent disabled: the api server is not HTTPS");
                warned_plain_http = true;
            }
            tokio::time::sleep(LOGIN_CHECK_INTERVAL).await;
            continue;
        }
        let started = Instant::now();
        match poll_once(&ctx).await {
            Ok(reply) => {
                backoff.reset();
                match reply {
                    PollReply::Idle => {}
                    PollReply::Offer(offer) => {
                        log::info!("web agent got a web session request");
                        tokio::spawn(handle_offer(server.clone(), ctx.clone(), offer));
                    }
                    PollReply::Invalid { session, reason } => {
                        log::warn!("web agent got an unusable offer: {}", reason);
                        let ctx = ctx.clone();
                        tokio::spawn(async move { post_error(&ctx, &session, reason).await });
                    }
                }
                let elapsed = started.elapsed();
                if elapsed < MIN_POLL_INTERVAL {
                    tokio::time::sleep(MIN_POLL_INTERVAL - elapsed).await;
                }
            }
            Err(PollError::Unauthorized) => {
                backoff.reset();
                hbb_common::throttled_log!(
                    Duration::from_secs(600),
                    info,
                    "web agent poll unauthorized, waiting for login"
                );
                tokio::time::sleep(LOGIN_CHECK_INTERVAL).await;
            }
            Err(PollError::Other(err)) => {
                let delay = backoff.next_delay();
                hbb_common::throttled_log!(
                    Duration::from_secs(300),
                    warn,
                    "web agent poll failed: {}, retry in {:?}",
                    err,
                    delay
                );
                tokio::time::sleep(delay).await;
            }
        }
    }
}

/// 应答只发一次，不重试：会话归属按「与取走 offer 的 poll 是同一 token」判断（所以沿用
/// 该次 poll 的 ctx），409 表示会话已结束（超时或已应答），调用方直接丢弃 pc。
async fn post_answer_body(ctx: &PollContext, body: serde_json::Value) -> ResultType<()> {
    let url = format!("{}/api/web-agent/answer", ctx.api);
    let (status, _) = post_json(&url, &ctx.token, &body, ANSWER_TIMEOUT).await?;
    match status {
        200..=299 => Ok(()),
        409 => Err(anyhow!("HTTP 409: the web session has already ended")),
        404 => Err(anyhow!("HTTP 404: the web session is unknown to this account")),
        _ => Err(anyhow!("HTTP {}", status)),
    }
}

async fn post_error(ctx: &PollContext, session: &str, error: &str) {
    if let Err(err) = post_answer_body(ctx, json!({ "session": session, "error": error })).await {
        log::warn!("web agent failed to report a session error: {}", err);
    }
}

/// 一个网页会话的完整生命周期，照 `spawn_webrtc_answerer`：占 answerer 名额 → 建 pc →
/// 等收集完发 answer → 等通道打开 → 交给连接层跑完整个会话 → 关闭 pc。`new` 成功后，
/// 任何失败路径都要关掉 pc，否则它留在 SESSIONS 里。
async fn handle_offer(server: ServerPtr, ctx: PollContext, offer: WebOffer) {
    let WebOffer {
        session,
        offer,
        viewer_name,
    } = offer;
    // 设置可能在挂起的这次 poll 期间被关掉。
    if !web_session_allowed(&Config::get_option(OPTION_ALLOW_WEB_SESSION)) {
        post_error(&ctx, &session, "被控端已关闭网页控制").await;
        return;
    }
    // 代理下 ICE 会绕过代理、暴露真实地址，与 rendezvous 的 WebRTC 应答同一规则。
    if Config::is_proxy() {
        post_error(&ctx, &session, "被控端使用了代理，不支持网页直连").await;
        return;
    }
    let Some(slot) = AnswererSlot::take() else {
        post_error(&ctx, &session, "被控端繁忙，请稍后再试").await;
        return;
    };
    let mut stream = match WebRTCStream::new(&offer, false, CONNECT_TIMEOUT).await {
        Ok(stream) => stream,
        Err(err) => {
            log::warn!("web agent failed to create the WebRTC answerer: {}", err);
            drop(slot);
            post_error(&ctx, &session, "被控端无法建立 WebRTC 连接").await;
            return;
        }
    };
    // 同一 offer（同一 DTLS 指纹）命中缓存时，`take_local_ice_rx` 只有第一个拿得到：
    // 拿不到说明已有一个应答在处理它，不能再起第二个连接任务读同一通道。
    // 拿到就直接丢掉：不用 trickle，候选都在等收集完的 answer 里。
    if stream.take_local_ice_rx().is_none() {
        log::warn!("web agent ignored a duplicate offer");
        drop(slot);
        post_error(&ctx, &session, "重复的连接请求").await;
        return;
    }
    let answer = match tokio::time::timeout(ICE_GATHER_TIMEOUT, stream.get_local_endpoint()).await
    {
        Ok(Ok(answer)) => answer,
        Ok(Err(err)) => {
            log::warn!("web agent failed to get the local endpoint: {}", err);
            stream.close_detached_with(slot);
            post_error(&ctx, &session, "被控端生成应答失败").await;
            return;
        }
        Err(_) => {
            log::warn!("web agent timed out gathering ICE candidates");
            stream.close_detached_with(slot);
            post_error(&ctx, &session, "被控端收集网络地址超时").await;
            return;
        }
    };
    if let Err(err) =
        post_answer_body(&ctx, json!({ "session": session, "answer": answer })).await
    {
        log::warn!("web agent failed to post the answer: {}", err);
        stream.close_detached_with(slot);
        return;
    }
    if let Err(err) = stream.wait_connected(CONNECT_TIMEOUT).await {
        log::warn!("web agent wait_connected failed: {}", err);
        stream.close_detached_with(slot);
        return;
    }
    // 通道已打开：此后就是一条普通连接，受连接层自己的限制。
    drop(slot);
    log::info!("web session data channel open");
    let stream_for_cleanup = stream.clone();
    if let Err(err) = crate::server::create_tcp_connection(
        server,
        Stream::WebRTC(stream),
        WEB_SESSION_PEER_ADDR,
        true,
        web_session_meta(&viewer_name),
    )
    .await
    {
        log::warn!("web agent failed to create the server connection: {}", err);
    }
    stream_for_cleanup.close().await;
    log::info!("web session closed");
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn empty_reply_is_idle() {
        assert_eq!(parse_poll_reply("{}").unwrap(), PollReply::Idle);
        assert_eq!(
            parse_poll_reply(r#"{"session":"","offer":"webrtc://x"}"#).unwrap(),
            PollReply::Idle
        );
    }

    #[test]
    fn offer_reply_is_parsed() {
        let body = r#"{"session":"0123456789abcdef0123456789abcdef","offer":"webrtc://eyJ0eXBlIjoib2ZmZXIifQ==","viewer_name":"牛万成"}"#;
        assert_eq!(
            parse_poll_reply(body).unwrap(),
            PollReply::Offer(WebOffer {
                session: "0123456789abcdef0123456789abcdef".to_owned(),
                offer: "webrtc://eyJ0eXBlIjoib2ZmZXIifQ==".to_owned(),
                viewer_name: "牛万成".to_owned(),
            })
        );
    }

    #[test]
    fn unknown_fields_are_ignored() {
        let body = r#"{"session":"abc","offer":"webrtc://e30=","viewer_name":"a","extra":1}"#;
        assert!(matches!(
            parse_poll_reply(body).unwrap(),
            PollReply::Offer(_)
        ));
    }

    #[test]
    fn bad_offer_is_reported_back() {
        for offer in ["", "v=0", "http://x"] {
            let body = json!({ "session": "abc", "offer": offer }).to_string();
            assert_eq!(
                parse_poll_reply(&body).unwrap(),
                PollReply::Invalid {
                    session: "abc".to_owned(),
                    reason: "连接请求格式不正确"
                }
            );
        }
        let huge = format!("webrtc://{}", "A".repeat(MAX_OFFER_LEN));
        let body = json!({ "session": "abc", "offer": huge }).to_string();
        assert!(matches!(
            parse_poll_reply(&body).unwrap(),
            PollReply::Invalid { .. }
        ));
    }

    #[test]
    fn bad_session_or_json_is_an_error() {
        assert!(parse_poll_reply("not json").is_err());
        assert!(parse_poll_reply("[]").is_err());
        assert!(parse_poll_reply(r#"{"session":"a/b","offer":"webrtc://e30="}"#).is_err());
        let long = "a".repeat(MAX_SESSION_LEN + 1);
        let body = json!({ "session": long, "offer": "webrtc://e30=" }).to_string();
        assert!(parse_poll_reply(&body).is_err());
    }

    #[test]
    fn viewer_name_is_sanitized() {
        assert_eq!(sanitize_viewer_name("  张三 "), "张三");
        assert_eq!(sanitize_viewer_name(""), DEFAULT_VIEWER_NAME);
        assert_eq!(sanitize_viewer_name(" \n\t "), DEFAULT_VIEWER_NAME);
        assert_eq!(sanitize_viewer_name("a\u{0}b\nc"), "abc");
        let long: String = "名".repeat(100);
        assert_eq!(
            sanitize_viewer_name(&long).chars().count(),
            MAX_VIEWER_NAME_CHARS
        );
    }

    #[test]
    fn backoff_doubles_up_to_sixty_seconds_and_resets() {
        let mut b = Backoff::new();
        let delays: Vec<u64> = (0..9).map(|_| b.next_delay().as_secs()).collect();
        assert_eq!(delays, vec![1, 2, 4, 8, 16, 32, 60, 60, 60]);
        b.reset();
        assert_eq!(b.next_delay(), Duration::from_secs(1));
    }

    #[test]
    fn status_classification() {
        assert_eq!(classify_status(200), StatusClass::Ok);
        assert_eq!(classify_status(401), StatusClass::Unauthorized);
        assert_eq!(classify_status(403), StatusClass::Failed);
        assert_eq!(classify_status(404), StatusClass::Failed);
        assert_eq!(classify_status(502), StatusClass::Failed);
    }

    #[test]
    fn allow_web_session_defaults_on() {
        assert!(web_session_allowed(""));
        assert!(web_session_allowed("Y"));
        assert!(!web_session_allowed("N"));
    }

    #[test]
    fn web_session_meta_marks_the_connection() {
        let meta = web_session_meta("张三");
        let web = meta.web_session.expect("web session mark");
        assert_eq!(web.viewer_name, "张三");
        assert_eq!(web.peer_display_name(), "网页：张三");
        assert!(meta.control_permissions.is_none());
        assert!(meta.controlled_context.is_none());
        assert!(!meta.is_kcp);
        assert!(ConnectionMeta::default().web_session.is_none());
    }

    #[test]
    fn web_session_peer_addr_is_reserved() {
        let IpAddr::V4(ip) = WEB_SESSION_PEER_ADDR.ip() else {
            panic!("expected IPv4");
        };
        assert!(!ip.is_loopback());
        assert_eq!(ip.octets()[..3], [192, 0, 2]);
    }
}

