// NewDesk desktop home: left sidebar (我的设备 / 远程协助 / 服务状态).

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/common/widgets/login.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:get/get.dart';

import 'nd_style.dart';
import 'nd_update_card.dart';

/// What the sidebar needs to know about the account device list.
enum NdDeviceListState { loading, error, empty, ready }

class NdSidebar extends StatefulWidget {
  final bool showDevices;
  final bool isLogin;
  final NdDeviceListState listState;
  final String listError;
  final VoidCallback onRetryList;
  final List<Peer> devices;
  final int totalDevices;
  final String myId;
  final String? selectedPeerId;
  final bool allDevicesSelected;
  final bool assistSelected;
  final bool favoritesSelected;
  final ValueChanged<Peer> onSelectPeer;
  final VoidCallback onSelectAll;
  final VoidCallback onSelectAssist;
  final VoidCallback onSelectFavorites;
  final VoidCallback onLogin;
  final Widget helpCards;
  final RxBool svcStopped;

  const NdSidebar({
    Key? key,
    required this.showDevices,
    required this.isLogin,
    required this.listState,
    required this.listError,
    required this.onRetryList,
    required this.devices,
    required this.totalDevices,
    required this.myId,
    required this.selectedPeerId,
    required this.allDevicesSelected,
    required this.assistSelected,
    required this.favoritesSelected,
    required this.onSelectPeer,
    required this.onSelectAll,
    required this.onSelectAssist,
    required this.onSelectFavorites,
    required this.onLogin,
    required this.helpCards,
    required this.svcStopped,
  }) : super(key: key);

  @override
  State<NdSidebar> createState() => _NdSidebarState();
}

class _NdSidebarState extends State<NdSidebar> {
  bool _devicesExpanded = true;
  bool _assistExpanded = true;
  final _scroll = ScrollController();

  // 侧栏宽度：拖动右边缘调整（双击恢复默认），记在本地配置里。
  static const _kWidthKey = 'nd-sidebar-width';
  static const _kDefaultWidth = 250.0;
  static const _kMinWidth = 200.0;
  static const _kMaxWidth = 420.0;
  late double _width = _loadWidth();
  bool _dragging = false;

  double _loadWidth() {
    final v = double.tryParse(bind.mainGetLocalOption(key: _kWidthKey));
    if (v == null) return _kDefaultWidth;
    return v.clamp(_kMinWidth, _kMaxWidth).toDouble();
  }

  void _saveWidth() {
    bind.mainSetLocalOption(
        key: _kWidthKey, value: _width.round().toString());
  }

  Widget _withResizeHandle(NdPalette c, Widget child) {
    return Stack(clipBehavior: Clip.none, children: [
      child,
      Positioned(
        top: 0,
        bottom: 0,
        right: -4,
        width: 8,
        child: MouseRegion(
          cursor: SystemMouseCursors.resizeLeftRight,
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragStart: (_) => setState(() => _dragging = true),
            onHorizontalDragUpdate: (d) => setState(() => _width =
                (_width + d.delta.dx).clamp(_kMinWidth, _kMaxWidth).toDouble()),
            onHorizontalDragEnd: (_) {
              setState(() => _dragging = false);
              _saveWidth();
            },
            onDoubleTap: () {
              setState(() => _width = _kDefaultWidth);
              _saveWidth();
            },
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: _dragging ? 2 : 0,
                color: c.p,
              ),
            ),
          ),
        ),
      ),
    ]);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = NdPalette.of(context);
    return _withResizeHandle(c, Container(
      width: _width,
      decoration: BoxDecoration(
        color: c.side,
        border: Border(right: BorderSide(color: c.line)),
      ),
      child: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(10, 12, 10, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.showDevices) ...[
                    _section(
                        context,
                        Icons.devices_outlined,
                        '我的设备',
                        _devicesExpanded,
                        () => setState(
                            () => _devicesExpanded = !_devicesExpanded)),
                    if (_devicesExpanded) _buildDevices(context),
                    const SizedBox(height: 8),
                  ],
                  _section(
                      context,
                      Icons.screen_share_outlined,
                      '远程协助',
                      _assistExpanded,
                      () => setState(() => _assistExpanded = !_assistExpanded)),
                  if (_assistExpanded) ...[
                    _item(
                      context,
                      leading: NdSquareIcon(
                          icon: Icons.desktop_windows_outlined, color: c.p),
                      label: '开始协助',
                      selected: widget.assistSelected,
                      onTap: widget.onSelectAssist,
                    ),
                    _item(
                      context,
                      leading: const NdSquareIcon(
                          icon: Icons.star_outline_rounded,
                          color: Color(0xFFF59E0B)),
                      label: '收藏设备',
                      selected: widget.favoritesSelected,
                      onTap: widget.onSelectFavorites,
                    ),
                  ],
                  const NdUpdateCard(),
                  widget.helpCards,
                ],
              ),
            ),
          ),
          NdServiceStatus(svcStopped: widget.svcStopped),
        ],
      ),
    ));
  }

  Widget _section(BuildContext context, IconData icon, String title,
      bool expanded, VoidCallback onToggle) {
    final c = NdPalette.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onToggle,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(
          children: [
            Icon(icon, size: 15, color: c.t3),
            const SizedBox(width: 8),
            Expanded(
              child: Text(title,
                  style: TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w600, color: c.t3)),
            ),
            Icon(
                expanded
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded,
                size: 16,
                color: c.t3),
          ],
        ),
      ),
    );
  }

  Widget _item(BuildContext context,
      {required Widget leading,
      required String label,
      required bool selected,
      required VoidCallback onTap,
      bool dim = false,
      bool? online,
      Widget? trailing,
      String? tooltip}) {
    final c = NdPalette.of(context);
    Widget w = Material(
      color: selected ? c.sel : Colors.transparent,
      borderRadius: BorderRadius.circular(7),
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 5, 10, 5),
          child: Row(
            children: [
              leading,
              const SizedBox(width: 10),
              Expanded(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
                        color: dim ? c.t3 : c.t1)),
              ),
              if (trailing != null) ...[const SizedBox(width: 8), trailing],
            ],
          ),
        ),
      ),
    );
    if (online == true) {
      w = Stack(
        children: [
          w,
          Positioned(
            left: 4,
            top: 0,
            bottom: 0,
            child: Center(
              child: Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(color: c.ok, shape: BoxShape.circle),
              ),
            ),
          ),
        ],
      );
    }
    if (tooltip != null) {
      w = Tooltip(message: tooltip, waitDuration: kNdTooltipWait, child: w);
    }
    return w;
  }

  Widget _buildDevices(BuildContext context) {
    final c = NdPalette.of(context);
    if (!widget.isLogin) {
      return _LoginCard(onLogin: widget.onLogin);
    }
    switch (widget.listState) {
      case NdDeviceListState.loading:
        return Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
          child: Row(children: [
            const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 10),
            Text('正在加载设备…', style: TextStyle(fontSize: 13, color: c.t2)),
          ]),
        );
      case NdDeviceListState.error:
        return Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 10, 8),
          child: NdErrorText(
              message: widget.listError,
              onAction: widget.onRetryList,
              compact: true),
        );
      case NdDeviceListState.empty:
        return Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 10, 8),
          child: Text('账号下还没有设备。其他电脑用同一账号登录后，会自动出现在这里。',
              style: TextStyle(fontSize: 12, color: c.t3, height: 1.5)),
        );
      case NdDeviceListState.ready:
        break;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final p in widget.devices)
          _item(
            context,
            leading: NdOsBadge(platform: p.platform, online: p.online),
            label: ndPeerName(p),
            selected: widget.selectedPeerId == p.id,
            dim: !p.online,
            online: p.online,
            tooltip: '${p.online ? '在线' : '离线'} · ID ${formatID(p.id)}',
            trailing: p.id == widget.myId
                ? Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                        color: c.ps, borderRadius: BorderRadius.circular(5)),
                    child:
                        Text('本机', style: TextStyle(fontSize: 11, color: c.pt)),
                  )
                : null,
            onTap: () => widget.onSelectPeer(p),
          ),
        _item(
          context,
          leading: const NdSquareIcon(
              icon: Icons.grid_view_rounded, color: Color(0xFF64748B)),
          label: '全部设备',
          selected: widget.allDevicesSelected,
          trailing: Text('${widget.totalDevices}',
              style: TextStyle(fontSize: 12, color: c.t3)),
          onTap: widget.onSelectAll,
        ),
      ],
    );
  }
}

const kNdTooltipWait = Duration(milliseconds: 500);

String ndPeerName(Peer p) {
  if (p.alias.trim().isNotEmpty) return p.alias.trim();
  if (p.hostname.trim().isNotEmpty) return p.hostname.trim();
  return formatID(p.id);
}

class _LoginCard extends StatelessWidget {
  final VoidCallback onLogin;
  const _LoginCard({required this.onLogin});

  @override
  Widget build(BuildContext context) {
    final c = NdPalette.of(context);
    final login = NewDeskOidcLogin.instance;
    return AnimatedBuilder(
      animation: login,
      builder: (context, _) {
        final waiting = login.inProgress;
        final failed = login.phase == NewDeskLoginPhase.failed;
        return Container(
          margin: const EdgeInsets.fromLTRB(4, 6, 4, 10),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: c.canvas,
            border: Border.all(color: c.line),
            borderRadius: BorderRadius.circular(11),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('登录后，设备自动出现在这里',
                  style: TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600, color: c.t1)),
              const SizedBox(height: 4),
              Text('用统一登录登录一次', style: TextStyle(fontSize: 12, color: c.t3)),
              const SizedBox(height: 10),
              NdButton(
                text: waiting
                    ? (login.phase == NewDeskLoginPhase.preparing
                        ? '正在打开登录页…'
                        : '等待浏览器确认…')
                    : (failed ? '重新登录' : '用统一登录登录'),
                kind: NdButtonKind.primary,
                height: 34,
                fontSize: 13,
                block: true,
                onPressed: onLogin,
              ),
              if (failed) ...[
                const SizedBox(height: 8),
                Text(login.error,
                    style: TextStyle(fontSize: 12, color: c.danger)),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// Bottom service status, replacing OnlineStatusWidget for the new layout.
/// It also keeps [stateGlobal.svcStatus] updated, as OnlineStatusWidget did.
class NdServiceStatus extends StatefulWidget {
  final RxBool svcStopped;
  const NdServiceStatus({Key? key, required this.svcStopped}) : super(key: key);

  @override
  State<NdServiceStatus> createState() => _NdServiceStatusState();
}

class _NdServiceStatusState extends State<NdServiceStatus> {
  Timer? _timer;
  bool _starting = false;

  @override
  void initState() {
    super.initState();
    _timer = periodic_immediate(const Duration(seconds: 1), _update);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _update() async {
    try {
      final status =
          jsonDecode(await bind.mainGetConnectStatus()) as Map<String, dynamic>;
      final statusNum = status['status_num'] as int;
      if (statusNum == 0) {
        stateGlobal.svcStatus.value = SvcStatus.connecting;
      } else if (statusNum == 1) {
        stateGlobal.svcStatus.value = SvcStatus.ready;
      } else {
        stateGlobal.svcStatus.value = SvcStatus.notReady;
      }
      try {
        stateGlobal.videoConnCount.value = status['video_conn_count'] as int;
      } catch (_) {}
    } catch (e) {
      debugPrint('newdesk: get connect status failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = NdPalette.of(context);
    final outgoingOnly = bind.isOutgoingOnly();
    return Obx(() {
      final stopped = widget.svcStopped.value;
      final status = stateGlobal.svcStatus.value;
      final Color dot;
      final String text;
      if (stopped) {
        dot = kColorWarn;
        text = '服务未运行 · 本机不能被连接';
      } else if (status == SvcStatus.connecting) {
        dot = kColorWarn;
        text = '正在连接服务器…';
      } else if (status == SvcStatus.notReady) {
        dot = const Color.fromARGB(255, 224, 79, 95);
        text = '未连上服务器，请检查网络';
      } else {
        dot = c.ok;
        text = outgoingOnly ? '已连上服务器' : '服务运行中 · 本机可被连接';
      }
      return Container(
        padding: const EdgeInsets.fromLTRB(20, 10, 12, 12),
        decoration:
            BoxDecoration(border: Border(top: BorderSide(color: c.line))),
        child: Row(
          children: [
            Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(text,
                  maxLines: 2, style: TextStyle(fontSize: 12, color: c.t2)),
            ),
            if (stopped && !outgoingOnly)
              InkWell(
                onTap: _starting
                    ? null
                    : () async {
                        setState(() => _starting = true);
                        try {
                          await start_service(true);
                        } finally {
                          if (mounted) setState(() => _starting = false);
                        }
                      },
                child: Text(_starting ? '启动中…' : '启动服务',
                    style: TextStyle(
                        fontSize: 12, color: c.p, fontWeight: FontWeight.w600)),
              ),
          ],
        ),
      );
    });
  }
}
