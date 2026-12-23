// NewDesk desktop home: main-area panels (welcome, login progress, device,
// device grid, assist).

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/common/widgets/login.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/desktop_home_page.dart'
    show setPasswordDialog;
import 'package:flutter_hbb/desktop/pages/desktop_setting_page.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart';

import 'nd_sidebar.dart' show ndPeerName;
import 'nd_style.dart';

const _contentPadding = EdgeInsets.fromLTRB(28, 26, 28, 26);

/// Two-column layout that stacks on narrow windows.
class _TwoColumns extends StatelessWidget {
  final Widget left;
  final Widget right;
  final int leftFlex;
  final int rightFlex;
  final double gap;
  final CrossAxisAlignment crossAxisAlignment;
  const _TwoColumns({
    required this.left,
    required this.right,
    this.leftFlex = 105,
    this.rightFlex = 100,
    this.gap = 28,
    this.crossAxisAlignment = CrossAxisAlignment.center,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, cons) {
      if (cons.maxWidth < 720) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [left, SizedBox(height: gap), right],
        );
      }
      return Row(
        crossAxisAlignment: crossAxisAlignment,
        children: [
          Expanded(flex: leftFlex, child: left),
          SizedBox(width: gap),
          Expanded(flex: rightFlex, child: right),
        ],
      );
    });
  }
}

/// Scrollable page body; vertically centered when it fits.
class _PageBody extends StatelessWidget {
  final Widget child;
  final bool center;
  const _PageBody({required this.child, this.center = false});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, cons) {
      return SingleChildScrollView(
        padding: _contentPadding,
        child: ConstrainedBox(
          constraints: BoxConstraints(
              minHeight: center
                  ? (cons.maxHeight - _contentPadding.vertical)
                      .clamp(0, double.infinity)
                  : 0),
          child: center ? Center(child: child) : child,
        ),
      );
    });
  }
}

// ---------------------------------------------------------------------------
// Device screen (gradient hero) shared by the welcome preview and device view.

Gradient _screenGradient(String platform, {bool dim = false}) {
  final List<Color> colors;
  final Alignment center;
  if (platform == kPeerPlatformWindows) {
    colors = const [Color(0xFF2A8DE0), Color(0xFF173A66), Color(0xFF0E1B2E)];
    center = const Alignment(0.6, -1);
  } else {
    colors = const [Color(0xFF3E6FD8), Color(0xFF22314F), Color(0xFF151C29)];
    center = const Alignment(-0.6, -0.8);
  }
  return RadialGradient(
    center: center,
    radius: 1.4,
    colors: dim
        ? colors
            .map((e) => Color.alphaBlend(Colors.black.withOpacity(0.35), e))
            .toList()
        : colors,
    stops: const [0, 0.55, 1],
  );
}

class _EnterButton extends StatefulWidget {
  final VoidCallback? onTap;
  final double fontSize;
  const _EnterButton({this.onTap, this.fontSize = 20});

  @override
  State<_EnterButton> createState() => _EnterButtonState();
}

class _EnterButtonState extends State<_EnterButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    return MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          padding: EdgeInsets.symmetric(
              horizontal: widget.fontSize * 1.1,
              vertical: widget.fontSize * 0.6),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(_hover && enabled ? 0.22 : 0.14),
            border: Border.all(color: Colors.white.withOpacity(0.28)),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('进入桌面',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: widget.fontSize,
                      fontWeight: FontWeight.w600)),
              const SizedBox(width: 10),
              Icon(Icons.arrow_forward_rounded,
                  color: Colors.white, size: widget.fontSize + 2),
            ],
          ),
        ),
      ),
    );
  }
}

class NdAction {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const NdAction(this.icon, this.label, this.onTap);
}

class _ActionsRow extends StatelessWidget {
  final List<NdAction> actions;
  final void Function(Offset globalPos)? onMore;
  final double height;
  final bool showLabels;
  const _ActionsRow(
      {required this.actions,
      this.onMore,
      this.height = 58,
      this.showLabels = true});

  @override
  Widget build(BuildContext context) {
    final c = NdPalette.of(context);
    Widget cell(Widget child, {VoidCallback? onTap, String? tooltip}) {
      Widget w = InkWell(
        onTap: onTap,
        child: SizedBox(height: height, child: Center(child: child)),
      );
      if (tooltip != null) w = Tooltip(message: tooltip, child: w);
      return w;
    }

    final children = <Widget>[];
    for (final a in actions) {
      children.add(Expanded(
        child: cell(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(a.icon, size: 18, color: showLabels ? c.t1 : c.t3),
              if (showLabels) ...[
                const SizedBox(width: 9),
                Flexible(
                  child: Text(a.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, color: c.t1)),
                ),
              ],
            ],
          ),
          onTap: a.onTap,
          tooltip: showLabels ? null : a.label,
        ),
      ));
      children.add(VerticalDivider(width: 1, color: c.line));
    }
    if (onMore != null) {
      children.add(SizedBox(
        width: 56,
        child: Builder(builder: (ctx) {
          return cell(Icon(Icons.more_horiz_rounded, size: 20, color: c.t1),
              tooltip: '更多', onTap: () {
            final box = ctx.findRenderObject() as RenderBox;
            onMore!(box.localToGlobal(box.size.bottomCenter(Offset.zero)));
          });
        }),
      ));
    } else if (children.isNotEmpty) {
      children.removeLast();
    }
    return Container(
      decoration: BoxDecoration(border: Border(top: BorderSide(color: c.line))),
      child: IntrinsicHeight(child: Row(children: children)),
    );
  }
}

// ---------------------------------------------------------------------------
// 二、未登录欢迎页

class NdWelcomePanel extends StatelessWidget {
  final VoidCallback onLogin;
  final VoidCallback onAssist;
  const NdWelcomePanel(
      {Key? key, required this.onLogin, required this.onAssist})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    final c = NdPalette.of(context);
    final login = NewDeskOidcLogin.instance;
    Widget tick(String text) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2, right: 10),
                child: Icon(Icons.check_rounded, size: 18, color: c.p),
              ),
              Expanded(
                  child:
                      Text(text, style: TextStyle(fontSize: 14, color: c.t2))),
            ],
          ),
        );
    final left = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('登录一次，\n你的每台设备都在左边',
            style: TextStyle(
                fontSize: 26,
                height: 1.3,
                fontWeight: FontWeight.w700,
                color: c.t1)),
        const SizedBox(height: 12),
        Text('用统一登录登录后，这台电脑会自动加入你的设备列表；在任何一台设备上，点名字就能进入它的桌面。',
            style: TextStyle(fontSize: 14, height: 1.6, color: c.t2)),
        const SizedBox(height: 20),
        tick('不用再记设备 ID 和密码'),
        tick('在线状态一眼看清，离线设备上线后自动变绿'),
        tick('账号只在名单里开通，设备只属于登录它的账号'),
        const SizedBox(height: 16),
        AnimatedBuilder(
          animation: login,
          builder: (context, _) => NdButton(
            text: '用统一登录登录',
            kind: NdButtonKind.primary,
            height: 46,
            fontSize: 15,
            busy: login.inProgress,
            onPressed: login.inProgress ? null : onLogin,
          ),
        ),
        const SizedBox(height: 12),
        Text.rich(
          TextSpan(children: [
            const TextSpan(text: '会在浏览器打开统一登录，确认后自动回到这里。\n不登录也可以在'),
            WidgetSpan(
              alignment: PlaceholderAlignment.baseline,
              baseline: TextBaseline.alphabetic,
              child: InkWell(
                onTap: onAssist,
                child:
                    Text('「开始协助」', style: TextStyle(fontSize: 12, color: c.p)),
              ),
            ),
            const TextSpan(text: '里按 ID 连接。'),
          ]),
          style: TextStyle(fontSize: 12, height: 1.6, color: c.t3),
        ),
      ],
    );
    final right = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('登录后，选中一台设备就是这样', style: TextStyle(fontSize: 12, color: c.t3)),
        const SizedBox(height: 8),
        ExcludeSemantics(
          child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: c.side,
              border: Border.all(color: c.line),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              children: [
                Container(
                  height: 200,
                  decoration: BoxDecoration(
                      gradient: _screenGradient(kPeerPlatformMacOS)),
                  child: const Center(child: _EnterButton(fontSize: 16)),
                ),
                IgnorePointer(
                  child: _ActionsRow(
                    height: 44,
                    showLabels: false,
                    actions: [
                      NdAction(
                          Icons.drive_folder_upload_outlined, '文件传输', () {}),
                      NdAction(Icons.terminal_rounded, '终端', () {}),
                      NdAction(Icons.swap_horiz_rounded, '端口转发', () {}),
                      NdAction(Icons.more_horiz_rounded, '更多', () {}),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
    return _PageBody(
        center: true, child: _TwoColumns(left: left, right: right));
  }
}

// ---------------------------------------------------------------------------
// 三、登录中：三步进度

enum _StepState { pending, now, done, failed }

class NdLoginProgressPanel extends StatelessWidget {
  final String myId;
  const NdLoginProgressPanel({Key? key, required this.myId}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final c = NdPalette.of(context);
    final login = NewDeskOidcLogin.instance;
    return AnimatedBuilder(
      animation: login,
      builder: (context, _) {
        final phase = login.phase;
        final failed = phase == NewDeskLoginPhase.failed;
        final hasUrl = login.url.isNotEmpty;
        _StepState s1, s2, s3;
        if (failed) {
          s1 = hasUrl ? _StepState.done : _StepState.failed;
          s2 = hasUrl ? _StepState.failed : _StepState.pending;
          s3 = _StepState.pending;
        } else if (phase == NewDeskLoginPhase.finishing) {
          s1 = _StepState.done;
          s2 = _StepState.done;
          s3 = _StepState.now;
        } else if (hasUrl) {
          s1 = _StepState.done;
          s2 = _StepState.now;
          s3 = _StepState.pending;
        } else {
          s1 = _StepState.now;
          s2 = _StepState.pending;
          s3 = _StepState.pending;
        }
        final linkStyle = TextStyle(
            fontSize: 13,
            color: c.p,
            decoration: TextDecoration.underline,
            decorationColor: c.p);
        Widget link(String text, VoidCallback onTap) =>
            InkWell(onTap: onTap, child: Text(text, style: linkStyle));

        final left = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(failed ? '登录没有完成' : '在浏览器里确认登录',
                style: TextStyle(
                    fontSize: 26,
                    height: 1.3,
                    fontWeight: FontWeight.w700,
                    color: c.t1)),
            const SizedBox(height: 12),
            Text(
                failed
                    ? '可以重新发起登录；不登录也能在「开始协助」里按 ID 连接。'
                    : '已经在浏览器打开统一登录。确认后这里自动完成，不用回来点。',
                style: TextStyle(fontSize: 14, height: 1.6, color: c.t2)),
            const SizedBox(height: 4),
            _Step(
              index: 1,
              state: s1,
              title: '打开登录页',
              subtitle: s1 == _StepState.now
                  ? Text('正在打开登录页…',
                      style: TextStyle(fontSize: 13, color: c.t3))
                  : hasUrl
                      ? Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text('没看到浏览器？',
                                style: TextStyle(fontSize: 13, color: c.t3)),
                            link('重新打开', login.openUrl),
                            Text('  ·  ',
                                style: TextStyle(fontSize: 13, color: c.t3)),
                            link('复制链接', login.copyUrl),
                          ],
                        )
                      : Text('没能打开登录页',
                          style: TextStyle(fontSize: 13, color: c.t3)),
            ),
            _Step(
              index: 2,
              state: s2,
              title: '在浏览器里点「允许登录」',
              subtitle: Text(
                  s2 == _StepState.done
                      ? '已确认'
                      : s2 == _StepState.now
                          ? '等待确认中… $kNewDeskOidcTimeoutMinutes 分钟内有效'
                          : '核对设备 ID 后确认',
                  style: TextStyle(fontSize: 13, color: c.t3)),
            ),
            _Step(
              index: 3,
              state: s3,
              title: '这台电脑加入你的设备',
              subtitle: Text(s3 == _StepState.now ? '正在完成登录…' : '完成后左边自动出现设备列表',
                  style: TextStyle(fontSize: 13, color: c.t3)),
            ),
            if (failed) ...[
              const SizedBox(height: 18),
              NdErrorText(message: login.error),
            ],
            const SizedBox(height: 26),
            Row(children: [
              if (failed) ...[
                NdButton(
                    text: '重新登录',
                    kind: NdButtonKind.primary,
                    onPressed: login.start),
                const SizedBox(width: 10),
              ],
              NdButton(
                  text: failed ? '返回' : '取消',
                  onPressed: phase == NewDeskLoginPhase.finishing
                      ? null
                      : login.cancel),
            ]),
          ],
        );
        final right = NdBox(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('核对设备 ID', style: TextStyle(fontSize: 12, color: c.t3)),
              const SizedBox(height: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: SelectableText(myId.isEmpty ? '…' : formatID(myId),
                    style: ndMono(34, c.t1)),
              ),
              const SizedBox(height: 10),
              Text('浏览器确认页会显示要登录的设备 ID，和这里一致再点「允许登录」。',
                  style: TextStyle(fontSize: 13, height: 1.6, color: c.t3)),
            ],
          ),
        );
        return _PageBody(
            center: true, child: _TwoColumns(left: left, right: right));
      },
    );
  }
}

class _Step extends StatelessWidget {
  final int index;
  final _StepState state;
  final String title;
  final Widget subtitle;
  const _Step(
      {required this.index,
      required this.state,
      required this.title,
      required this.subtitle});

  @override
  Widget build(BuildContext context) {
    final c = NdPalette.of(context);
    Widget circle;
    switch (state) {
      case _StepState.done:
        circle = Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(color: c.ok, shape: BoxShape.circle),
          child: const Icon(Icons.check_rounded, size: 18, color: Colors.white),
        );
        break;
      case _StepState.failed:
        circle = Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(color: c.danger, shape: BoxShape.circle),
          child: const Icon(Icons.priority_high_rounded,
              size: 18, color: Colors.white),
        );
        break;
      case _StepState.now:
        circle = Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: c.canvas,
            border: Border.all(color: c.p),
            boxShadow: [BoxShadow(color: c.ps, spreadRadius: 3)],
          ),
          child: Center(
            child: index == 1 || index == 3
                ? SizedBox(
                    width: 14,
                    height: 14,
                    child:
                        CircularProgressIndicator(strokeWidth: 2, color: c.p))
                : Text('$index',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: c.pt)),
          ),
        );
        break;
      case _StepState.pending:
        circle = Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
              shape: BoxShape.circle, border: Border.all(color: c.line2)),
          child: Center(
            child: Text('$index',
                style: TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w700, color: c.pt)),
          ),
        );
        break;
    }
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          circle,
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: state == _StepState.pending ? c.t2 : c.t1)),
                const SizedBox(height: 2),
                subtitle,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 四、选中设备

class NdDevicePanel extends StatelessWidget {
  final Peer peer;
  final bool isSelf;
  final VoidCallback onConnect;
  final List<NdAction> actions;
  final void Function(Offset globalPos) onMore;

  /// Only known for this machine; empty hides the item.
  final String selfVersion;
  const NdDevicePanel({
    Key? key,
    required this.peer,
    this.selfVersion = '',
    required this.isSelf,
    required this.onConnect,
    required this.actions,
    required this.onMore,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final c = NdPalette.of(context);
    final metaItems = <(String, String)>[
      ('设备名', ndPeerName(peer)),
      if (peer.username.trim().isNotEmpty) ('系统用户', peer.username.trim()),
      if (peer.loginName.trim().isNotEmpty) ('所属账号', peer.loginName.trim()),
      // The client version is only known for this machine.
      if (isSelf && selfVersion.isNotEmpty)
        ('客户端', '${bind.mainGetAppNameSync()} $selfVersion'),
    ];
    final devInfo = <String>[
      if (peer.platform.isNotEmpty) ndPlatformLabel(peer.platform),
      'ID ${formatID(peer.id)}',
    ];
    final hero = Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: c.canvas,
        border: Border.all(color: c.line),
        borderRadius: BorderRadius.circular(14),
        boxShadow: [
          BoxShadow(
              color: const Color(0xFF141E32).withOpacity(0.06),
              blurRadius: 24,
              offset: const Offset(0, 8)),
        ],
      ),
      child: Column(
        children: [
          LayoutBuilder(builder: (context, cons) {
            return Container(
              height: (cons.maxWidth * 0.32).clamp(220.0, 330.0),
              decoration: BoxDecoration(
                  gradient: _screenGradient(peer.platform, dim: !peer.online)),
              child: Stack(
                children: [
                  Center(
                    child: isSelf
                        ? Column(
                            mainAxisSize: MainAxisSize.min,
                            children: const [
                              Text('这台电脑就是本机',
                                  style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 20,
                                      fontWeight: FontWeight.w600)),
                              SizedBox(height: 8),
                              Text('在其他设备上登录同一账号，点它的名字就能连进来',
                                  style: TextStyle(
                                      color: Colors.white70, fontSize: 13)),
                            ],
                          )
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _EnterButton(onTap: onConnect),
                              if (!peer.online) ...[
                                const SizedBox(height: 10),
                                const Text('设备当前离线，连接可能失败',
                                    style: TextStyle(
                                        color: Colors.white70, fontSize: 13)),
                              ],
                            ],
                          ),
                  ),
                  Positioned(
                    left: 24,
                    bottom: 20,
                    right: 24,
                    child: Wrap(
                      spacing: 14,
                      children: devInfo
                          .map((e) => Text(e,
                              style: TextStyle(
                                  color: Colors.white.withOpacity(0.85),
                                  fontSize: 12)))
                          .toList(),
                    ),
                  ),
                ],
              ),
            );
          }),
          if (!isSelf) _ActionsRow(actions: actions, onMore: onMore),
        ],
      ),
    );
    return _PageBody(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          hero,
          const SizedBox(height: 18),
          Wrap(
            spacing: 28,
            runSpacing: 12,
            children: metaItems
                .map((e) => Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(e.$1, style: TextStyle(fontSize: 12, color: c.t3)),
                        const SizedBox(height: 2),
                        SelectableText(e.$2,
                            style: TextStyle(fontSize: 13, color: c.t2)),
                      ],
                    ))
                .toList(),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 全部设备 / 收藏设备

class NdDeviceGridPanel extends StatelessWidget {
  final List<Peer> peers;
  final String myId;
  final bool loading;
  final String error;
  final VoidCallback? onRetry;
  final VoidCallback? onRefresh;
  final bool refreshing;
  final String emptyTitle;
  final String emptyText;
  final ValueChanged<Peer> onSelect;
  final String summary;

  const NdDeviceGridPanel({
    Key? key,
    required this.peers,
    required this.myId,
    required this.onSelect,
    required this.emptyTitle,
    required this.emptyText,
    required this.summary,
    this.loading = false,
    this.error = '',
    this.onRetry,
    this.onRefresh,
    this.refreshing = false,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final c = NdPalette.of(context);
    Widget body;
    if (loading && peers.isEmpty) {
      body = Padding(
        padding: const EdgeInsets.only(top: 40),
        child: Center(
          child: Column(children: [
            const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(height: 12),
            Text('正在加载设备…', style: TextStyle(fontSize: 13, color: c.t2)),
          ]),
        ),
      );
    } else if (error.isNotEmpty && peers.isEmpty) {
      body = Padding(
        padding: const EdgeInsets.only(top: 24),
        child: NdErrorText(message: error, onAction: onRetry),
      );
    } else if (peers.isEmpty) {
      body = Padding(
        padding: const EdgeInsets.only(top: 40),
        child: Center(
          child: Column(children: [
            Icon(Icons.devices_other_outlined, size: 40, color: c.t3),
            const SizedBox(height: 12),
            Text(emptyTitle,
                style: TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w600, color: c.t1)),
            const SizedBox(height: 6),
            Text(emptyText,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: c.t3, height: 1.6)),
          ]),
        ),
      );
    } else {
      body = Wrap(
        spacing: 12,
        runSpacing: 12,
        children: peers.map((p) => _tile(context, p)).toList(),
      );
    }
    return _PageBody(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(
                child:
                    Text(summary, style: TextStyle(fontSize: 13, color: c.t2))),
            if (onRefresh != null)
              NdButton.small(
                text: refreshing ? '刷新中…' : '刷新',
                icon: Icons.refresh_rounded,
                busy: refreshing,
                onPressed: refreshing ? null : onRefresh,
              ),
          ]),
          if (error.isNotEmpty && peers.isNotEmpty) ...[
            const SizedBox(height: 12),
            NdErrorText(message: error, onAction: onRetry, compact: true),
          ],
          const SizedBox(height: 16),
          body,
        ],
      ),
    );
  }

  Widget _tile(BuildContext context, Peer p) {
    final c = NdPalette.of(context);
    final isSelf = p.id == myId;
    return SizedBox(
      width: 232,
      child: Material(
        color: c.canvas,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: BorderSide(color: c.line)),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => onSelect(p),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                NdOsBadge(platform: p.platform, online: p.online, size: 34),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Flexible(
                          child: Text(ndPeerName(p),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: p.online ? c.t1 : c.t3)),
                        ),
                        if (isSelf) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(
                                color: c.ps,
                                borderRadius: BorderRadius.circular(5)),
                            child: Text('本机',
                                style: TextStyle(fontSize: 11, color: c.pt)),
                          ),
                        ],
                      ]),
                      const SizedBox(height: 2),
                      Row(children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                              color: p.online ? c.ok : c.offIcon,
                              shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                              '${p.online ? '在线' : '离线'} · ${formatID(p.id)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: c.t3)),
                        ),
                      ]),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 五、开始协助

class NdAssistPanel extends StatefulWidget {
  const NdAssistPanel({Key? key}) : super(key: key);

  @override
  State<NdAssistPanel> createState() => _NdAssistPanelState();
}

class _NdAssistPanelState extends State<NdAssistPanel> {
  final _idController = IDTextEditingController();
  final _focus = FocusNode();
  Timer? _timer;

  /// null: unknown yet.
  bool? _permanentSet;
  bool _presetPassword = false;

  @override
  void initState() {
    super.initState();
    bind.mainLoadRecentPeers();
    _timer = periodic_immediate(const Duration(seconds: 2), _refreshPassword);
  }

  @override
  void dispose() {
    _timer?.cancel();
    _idController.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _refreshPassword() async {
    final local =
        (await bind.mainGetCommon(key: 'local-permanent-password-set')) ==
            'true';
    final any =
        (await bind.mainGetCommon(key: 'permanent-password-set')) == 'true';
    if (!mounted) return;
    if (_permanentSet != any || _presetPassword != (any && !local)) {
      setState(() {
        _permanentSet = any;
        _presetPassword = any && !local;
      });
    }
  }

  void _copy(String text) {
    Clipboard.setData(ClipboardData(text: text));
    showToast('已复制');
  }

  void _connect([String? id]) {
    final target = (id ?? _idController.id).replaceAll(' ', '');
    if (target.isEmpty) {
      _focus.requestFocus();
      return;
    }
    connect(context, target);
  }

  @override
  Widget build(BuildContext context) {
    final c = NdPalette.of(context);
    final showIncoming = !bind.isOutgoingOnly();
    final connectBox = NdBox(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('连接别人',
              style: TextStyle(
                  fontSize: 17, fontWeight: FontWeight.w700, color: c.t1)),
          const SizedBox(height: 4),
          Text('输入对方告诉你的设备 ID。', style: TextStyle(fontSize: 13, color: c.t3)),
          const SizedBox(height: 18),
          Row(children: [
            Expanded(
              child: SizedBox(
                height: 46,
                child: TextField(
                  controller: _idController,
                  focusNode: _focus,
                  autocorrect: false,
                  enableSuggestions: false,
                  keyboardType: TextInputType.visiblePassword,
                  inputFormatters: [IDTextInputFormatter()],
                  style: TextStyle(fontSize: 15, color: c.t1),
                  decoration: InputDecoration(
                    hintText: '对方的设备 ID',
                    hintStyle: TextStyle(color: c.t3),
                    filled: true,
                    fillColor: c.canvas,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 12),
                    enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(9),
                        borderSide: BorderSide(color: c.line2)),
                    focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(9),
                        borderSide: BorderSide(color: c.p, width: 1.5)),
                  ),
                  onSubmitted: (_) => _connect(),
                ),
              ),
            ),
            const SizedBox(width: 10),
            NdButton(
                text: '连接',
                kind: NdButtonKind.primary,
                height: 46,
                onPressed: () => _connect()),
          ]),
          AnimatedBuilder(
            animation: gFFI.recentPeersModel,
            builder: (context, _) {
              final recent = gFFI.recentPeersModel.peers.take(8).toList();
              if (recent.isEmpty) return const SizedBox.shrink();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 16),
                  Text('最近连接', style: TextStyle(fontSize: 12, color: c.t3)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: recent.map((p) {
                      final label =
                          p.alias.isNotEmpty ? p.alias : formatID(p.id);
                      final tip = [
                        if (p.hostname.isNotEmpty) p.hostname,
                        'ID ${formatID(p.id)}',
                        '点击连接',
                      ].join(' · ');
                      return Tooltip(
                        message: tip,
                        child: NdButton.small(
                            text: label, onPressed: () => _connect(p.id)),
                      );
                    }).toList(),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
    if (!showIncoming) {
      return _PageBody(child: connectBox);
    }
    final incomingBox = AnimatedBuilder(
      animation: gFFI.serverModel,
      builder: (context, _) => _incomingBox(context, gFFI.serverModel),
    );
    return _PageBody(
      child: _TwoColumns(
        left: incomingBox,
        right: connectBox,
        leftFlex: 1,
        rightFlex: 1,
        gap: 20,
        crossAxisAlignment: CrossAxisAlignment.start,
      ),
    );
  }

  Widget _incomingBox(BuildContext context, ServerModel model) {
    final c = NdPalette.of(context);
    final id = model.serverId.text;
    final clickOnly = model.approveMode == 'click';
    final showOneTime =
        !clickOnly && model.verificationMethod != kUsePermanentPassword;
    final showPermanent =
        !clickOnly && model.verificationMethod != kUseTemporaryPassword;
    final canEditSettings = !bind.isDisableSettings();
    Widget kv(String k, Widget v, List<Widget> actions) => Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration:
              BoxDecoration(border: Border(top: BorderSide(color: c.line))),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(k, style: TextStyle(fontSize: 12, color: c.t3)),
                    const SizedBox(height: 2),
                    v,
                  ],
                ),
              ),
              for (var i = 0; i < actions.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                actions[i],
              ],
            ],
          ),
        );
    final note = TextStyle(fontSize: 13, color: c.t2);
    String permanentText;
    if (_permanentSet == null) {
      permanentText = '…';
    } else if (_presetPassword) {
      permanentText = '已由管理员预设';
    } else if (_permanentSet!) {
      permanentText = '已设置';
    } else {
      permanentText = '未设置 · 自己的电脑建议设一个';
    }
    return NdBox(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('让别人连我',
              style: TextStyle(
                  fontSize: 17, fontWeight: FontWeight.w700, color: c.t1)),
          const SizedBox(height: 4),
          Text(
              clickOnly
                  ? '把下面的设备 ID 告诉对方，对方连接时需要你在这台电脑上点「接受」。'
                  : '把下面的设备 ID 和密码告诉对方。',
              style: TextStyle(fontSize: 13, color: c.t3)),
          const SizedBox(height: 18),
          kv(
            '设备 ID',
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: SelectableText(id, style: ndMono(22, c.t1)),
            ),
            [
              NdButton.small(
                  text: '复制',
                  onPressed: model.serverId.text.replaceAll(' ', '').isEmpty
                      ? null
                      : () => _copy(model.serverId.text.replaceAll(' ', ''))),
            ],
          ),
          if (showOneTime)
            kv(
              '一次性密码',
              SelectableText(
                  (model.serverPasswd.text.isEmpty ||
                          model.serverPasswd.text == '-')
                      ? '-'
                      : model.serverPasswd.text,
                  style: ndMono(22, c.t1)),
              [
                NdButton.small(
                    text: '换一个',
                    onPressed: () => bind.mainUpdateTemporaryPassword()),
                NdButton.small(
                    text: '复制',
                    onPressed: (model.serverPasswd.text.isEmpty ||
                            model.serverPasswd.text == '-')
                        ? null
                        : () => _copy(model.serverPasswd.text)),
              ],
            ),
          if (clickOnly)
            kv('密码', Text('当前设置为只接受手动确认，不使用密码', style: note), [
              if (canEditSettings)
                NdButton.small(
                    text: '更改',
                    onPressed: () =>
                        DesktopSettingPage.switch2page(SettingsTabKey.safety)),
            ]),
          if (showPermanent)
            kv('固定密码', Text(permanentText, style: note), [
              if (canEditSettings)
                NdButton.small(
                    text: _permanentSet == true ? '修改' : '设置',
                    onPressed: () => setPasswordDialog(
                        notEmptyCallback: () => _refreshPassword())),
            ]),
        ],
      ),
    );
  }
}
