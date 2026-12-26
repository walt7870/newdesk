// NewDesk: redesigned desktop main page (sidebar + main area).
//
// Shown by DesktopHomePage for the normal (not incoming-only) layout. The
// state that DesktopHomePage owns (window method handler, uni links,
// service-stop flag, help cards) stays there; this page takes over what
// ConnectionPage/OnlineStatusWidget used to do for the main window
// (window close/fullscreen handling, service status, online queries).

import 'dart:async';

import 'package:collection/collection.dart'; // ignore: depend_on_referenced_packages
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/widgets/login.dart';
import 'package:flutter_hbb/common/widgets/peer_card.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/desktop_tab_page.dart';
import 'package:flutter_hbb/desktop/widgets/material_mod_popup_menu.dart'
    as mod_menu;
import 'package:flutter_hbb/desktop/widgets/popup_menu.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/peer_tab_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:window_manager/window_manager.dart';

import '../widgets/newdesk/nd_panels.dart';
import '../widgets/newdesk/nd_sidebar.dart';
import '../widgets/newdesk/nd_style.dart';

enum NdView { auto, device, allDevices, assist, favorites }

class NewDeskHomePage extends StatefulWidget {
  final Widget helpCards;
  final Widget presetPasswordWarning;
  final RxBool svcStopped;

  const NewDeskHomePage({
    Key? key,
    required this.helpCards,
    required this.presetPasswordWarning,
    required this.svcStopped,
  }) : super(key: key);

  @override
  State<NewDeskHomePage> createState() => _NewDeskHomePageState();
}

class _NewDeskHomePageState extends State<NewDeskHomePage> with WindowListener {
  static const _sidebarLimit = 8;

  NdView _view = NdView.auto;
  String _peerId = '';
  PeerTabIndex _peerTab = PeerTabIndex.group;

  /// This machine's ID, kept current by DesktopHomePage's fetchID timer.
  String get _myId {
    final text = gFFI.serverModel.serverId.text.replaceAll(' ', '');
    // Placeholder ("Generating ...") while the ID is not ready.
    return RegExp(r'^[0-9A-Za-z_\-]+$').hasMatch(text) ? text : '';
  }

  // Auto-selection is pinned once, so the device under the cursor does not
  // change when online states arrive and the list re-sorts.
  DateTime? _autoListSince;

  // After login this machine may join the account a moment later; re-pull a
  // few times until it shows up.
  int _repullCount = 0;
  DateTime _lastRepull = DateTime.fromMillisecondsSinceEpoch(0);
  static const _maxRepull = 5;
  String _apiServer = '';
  String _version = '';
  List<String> _favIds = [];
  bool _windowActive = true;
  bool _isWindowMinimized = false;
  bool _usingPublicServer = true;

  Timer? _onlineTimer;

  Timer? _listTimer;
  DateTime _lastOnlineQuery = DateTime.fromMillisecondsSinceEpoch(0);
  Set<String> _lastOnlineIds = {};
  final List<StreamSubscription> _subs = [];
  late final Listenable _models;

  NewDeskOidcLogin get _login => NewDeskOidcLogin.instance;
  bool get _accountEnabled => !bind.isDisableAccount();
  bool get _showDevices => _accountEnabled && !bind.isDisableGroupPanel();

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    _models = Listenable.merge([
      _login,
      gFFI.groupModel.peersModel,
      gFFI.favoritePeersModel,
      gFFI.serverModel,
    ]);
    _models.addListener(_onModelChanged);
    gFFI.favoritePeersModel.addListener(_reloadFavIds);
    final user = gFFI.userModel;
    final group = gFFI.groupModel;
    _subs.addAll([
      user.userName.listen((_) => _onLoginChanged()),
      user.networkError.listen((_) => _onModelChanged()),
      group.groupLoading.listen((_) => _onModelChanged()),
      group.groupLoadError.listen((_) => _onModelChanged()),
      // loadCache() fills the list without a peers-model event.
      group.peers.listen((_) => _onModelChanged()),
    ]);
    group.loadCache();
    // 缓存只用来先显示；已登录就静默向服务端拉一次，之后每 60 秒再拉，设备改名/新增能自动出现。
    if (user.isLogin) group.pull(force: true, quiet: true);
    _listTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (gFFI.userModel.isLogin)
        gFFI.groupModel.pull(force: true, quiet: true);
    });
    bind.mainLoadFavPeers();
    bind.mainLoadRecentPeers();
    _reloadFavIds();
    () async {
      final api = await bind.mainGetApiServer();
      final version = await bind.mainGetVersion();
      final pub = await bind.mainIsUsingPublicServer();
      if (!mounted) return;
      setState(() {
        _apiServer = api.trim();
        _version = version;
        _usingPublicServer = pub;
      });
    }();
    _onlineTimer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    _models.removeListener(_onModelChanged);
    gFFI.favoritePeersModel.removeListener(_reloadFavIds);
    for (final s in _subs) {
      s.cancel();
    }
    _onlineTimer?.cancel();
    _listTimer?.cancel();
    super.dispose();
  }

  void _onModelChanged() {
    if (mounted) setState(() {});
  }

  void _onLoginChanged() {
    if (!mounted) return;
    () async {
      final api = await bind.mainGetApiServer();
      if (mounted) setState(() => _apiServer = api.trim());
    }();
    setState(() {
      if (!gFFI.userModel.isLogin && _peerTab == PeerTabIndex.group) {
        // Logged out: the account device list is gone.
        if (_view == NdView.device || _view == NdView.allDevices) {
          _view = NdView.auto;
        }
      } else if (gFFI.userModel.isLogin && _view == NdView.auto) {
        // Logged in: auto-select a device once the list arrives.
        _peerId = '';
      }
      _repullCount = 0;
      _autoListSince = null;
    });
  }

  Future<void> _reloadFavIds() async {
    final favs = (await bind.mainGetFav()).toList();
    if (mounted) setState(() => _favIds = favs);
  }

  // ---- window events (previously in ConnectionPage) ----

  @override
  void onWindowEvent(String eventName) {
    super.onWindowEvent(eventName);
    if (eventName == 'minimize') {
      _isWindowMinimized = true;
    } else if (eventName == 'maximize' || eventName == 'restore') {
      if (_isWindowMinimized && isWindows) {
        // windows can't update when minimized.
        Get.forceAppUpdate();
      }
      _isWindowMinimized = false;
    }
  }

  @override
  void onWindowEnterFullScreen() {
    stateGlobal.resizeEdgeSize.value = 0;
  }

  @override
  void onWindowLeaveFullScreen() {
    stateGlobal.resizeEdgeSize.value = stateGlobal.isMaximized.isTrue
        ? kMaximizeEdgeSize
        : windowResizeEdgeSize;
  }

  @override
  void onWindowClose() {
    super.onWindowClose();
    bind.mainOnMainWindowClose();
  }

  @override
  void onWindowFocus() {
    _windowActive = true;
  }

  @override
  void onWindowBlur() {
    _windowActive = false;
  }

  // ---- online status (previously driven by _PeersView) ----

  Set<String> _onlineQueryIds() {
    final ids = <String>{};
    if (gFFI.userModel.isLogin && _showDevices) {
      ids.addAll(gFFI.groupModel.peersModel.peers.map((e) => e.id));
    }
    if (_view == NdView.favorites || _peerTab == PeerTabIndex.fav) {
      ids.addAll(gFFI.favoritePeersModel.peers.map((e) => e.id));
    }
    ids.remove('');
    return ids;
  }

  void _tick() {
    _tickOnlines();
    _tickRepull();
    if (_view == NdView.auto && _autoListSince != null) {
      // Re-run build so the pending auto-selection can be pinned.
      setState(() {});
    }
  }

  void _tickRepull() {
    final user = gFFI.userModel;
    final group = gFFI.groupModel;
    if (!user.isLogin || !_showDevices) return;
    if (!group.initialized || group.groupLoading.value) return;
    if (user.networkError.value.isNotEmpty) return;
    if (group.groupLoadError.value.isNotEmpty) return;
    final myId = _myId;
    if (myId.isEmpty || _repullCount >= _maxRepull) return;
    if (group.peers.any((e) => e.id == myId)) {
      _repullCount = _maxRepull;
      return;
    }
    final now = DateTime.now();
    if (now.difference(_lastRepull) < const Duration(seconds: 3)) return;
    _lastRepull = now;
    _repullCount++;
    group.pull(force: true, quiet: true);
  }

  void _tickOnlines() {
    final ids = _onlineQueryIds();
    if (ids.isEmpty) return;
    final now = DateTime.now();
    final changed = !setEquals(ids, _lastOnlineIds);
    final interval = Duration(seconds: _usingPublicServer ? 20 : 6);
    if (!changed) {
      // Pause while the window is not focused, as _PeersView does.
      if (!_windowActive) return;
      if (now.difference(_lastOnlineQuery) < interval) return;
    }
    bind.queryOnlines(ids: ids.toList(growable: false));
    _lastOnlineQuery = now;
    _lastOnlineIds = ids;
  }

  // ---- data ----

  List<Peer> _groupPeers() {
    final list = gFFI.groupModel.peersModel.peers.toList();
    list.sort((a, b) {
      if (a.online != b.online) return a.online ? -1 : 1;
      return ndPeerName(a).toLowerCase().compareTo(ndPeerName(b).toLowerCase());
    });
    return list;
  }

  /// Favorites as stored locally, completed with account devices that were
  /// favorited but never connected (they have no local peer config).
  List<Peer> _favoritePeers() {
    final list = gFFI.favoritePeersModel.peers.toList();
    final known = list.map((e) => e.id).toSet();
    for (final id in _favIds) {
      if (known.contains(id)) continue;
      final g =
          gFFI.groupModel.peersModel.peers.firstWhereOrNull((e) => e.id == id);
      if (g != null) list.add(g);
    }
    return list;
  }

  String _groupError() {
    final user = gFFI.userModel;
    if (user.networkError.value.isNotEmpty) {
      return user.networkErrorFromServer.value
          ? '服务器返回错误：${user.networkError.value}'
          : '连不上服务器，请检查网络';
    }
    final err = gFFI.groupModel.groupLoadError.value;
    if (err.isNotEmpty) return '设备列表加载失败，请重试';
    return '';
  }

  NdDeviceListState _listState(List<Peer> peers) {
    final group = gFFI.groupModel;
    if (peers.isNotEmpty) return NdDeviceListState.ready;
    if (_groupError().isNotEmpty) return NdDeviceListState.error;
    if (group.groupLoading.value || !group.initialized) {
      return NdDeviceListState.loading;
    }
    return NdDeviceListState.empty;
  }

  void _retryList() {
    if (gFFI.userModel.networkError.value.isNotEmpty) {
      gFFI.userModel.refreshCurrentUser();
    } else {
      gFFI.groupModel.pull(force: true);
    }
  }

  Peer? _findPeer(String id, PeerTabIndex tab) {
    if (id.isEmpty) return null;
    if (tab == PeerTabIndex.fav) {
      return _favoritePeers().firstWhereOrNull((e) => e.id == id);
    }
    if (!gFFI.userModel.isLogin) return null;
    return gFFI.groupModel.peersModel.peers.firstWhereOrNull((e) => e.id == id);
  }

  /// Device selected automatically after login / at startup.
  Peer? _autoPeer(List<Peer> peers) {
    final others = peers.where((e) => e.id != _myId).toList();
    return others.firstWhereOrNull((e) => e.online) ??
        others.firstOrNull ??
        peers.firstOrNull;
  }

  void _maybePinAuto(List<Peer> peers, Peer? peer) {
    if (peer == null) {
      _autoListSince = null;
      return;
    }
    _autoListSince ??= DateTime.now();
    final settled = peers.any((e) => e.online) ||
        DateTime.now().difference(_autoListSince!) > const Duration(seconds: 3);
    if (!settled) return;
    final id = peer.id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _view != NdView.auto) return;
      setState(() {
        _view = NdView.device;
        _peerId = id;
        _peerTab = PeerTabIndex.group;
        _autoListSince = null;
      });
    });
  }

  void _select(NdView view, {Peer? peer, PeerTabIndex? tab}) {
    setState(() {
      _view = view;
      if (peer != null) {
        _peerId = peer.id;
        _peerTab = tab ?? PeerTabIndex.group;
      } else if (view != NdView.device) {
        _peerId = '';
      }
    });
    if (view == NdView.favorites) {
      bind.mainLoadFavPeers();
      _reloadFavIds();
    }
  }

  void _startLogin() {
    if (!_accountEnabled) return;
    setState(() => _view = NdView.auto);
    _login.start();
  }

  // ---- actions ----

  void _connectPeer(Peer peer, PeerTabIndex tab,
      {bool isFileTransfer = false,
      bool isTerminal = false,
      bool isTcpTunneling = false}) {
    connectInPeerTab(context, peer, tab,
        isFileTransfer: isFileTransfer,
        isTerminal: isTerminal,
        isTcpTunneling: isTcpTunneling);
  }

  List<NdAction> _actionsFor(Peer peer, PeerTabIndex tab) => [
        NdAction(Icons.drive_folder_upload_outlined, '文件传输',
            () => _connectPeer(peer, tab, isFileTransfer: true)),
        if (!isTerminalMenuHidden())
          NdAction(Icons.terminal_rounded, '终端',
              () => _connectPeer(peer, tab, isTerminal: true)),
        if (isDesktop &&
            peer.platform != kPeerPlatformAndroid &&
            !isTcpTunnelingMenuHidden())
          NdAction(Icons.swap_horiz_rounded, '端口转发',
              () => _connectPeer(peer, tab, isTcpTunneling: true)),
      ];

  Future<void> _showPeerMenu(Offset pos, Peer peer, PeerTabIndex tab) async {
    final items = await buildPeerCardMenuEntries(context, peer, tab,
        menuPadding: kDesktopMenuPadding);
    if (!mounted) return;
    final favs = (await bind.mainGetFav()).toList();
    if (!mounted) return;
    if (tab == PeerTabIndex.group) {
      // The account device card has no favorite entry; add a real one.
      final isFav = favs.contains(peer.id);
      final extra = <MenuEntryBase<String>>[
        MenuEntryDivider<String>(),
        MenuEntryButton<String>(
          childBuilder: (style) => Text(isFav ? '取消收藏' : '添加到收藏', style: style),
          proc: () async {
            final list = (await bind.mainGetFav()).toList();
            if (isFav) {
              list.remove(peer.id);
            } else if (!list.contains(peer.id)) {
              list.add(peer.id);
            }
            await bind.mainStoreFav(favs: list);
            bind.mainLoadFavPeers();
            await _reloadFavIds();
            showToast(isFav ? '已取消收藏' : '已添加到收藏');
          },
          padding: kDesktopMenuPadding,
          dismissOnClicked: true,
        ),
      ];
      items.addAll(extra
          .map((e) => e.build(
              context,
              const MenuConfig(
                  commonColor: CustomPopupMenuTheme.commonColor,
                  height: CustomPopupMenuTheme.height,
                  dividerHeight: CustomPopupMenuTheme.dividerHeight)))
          .expand((i) => i));
    }
    await mod_menu.showMenu(
      context: context,
      position: RelativeRect.fromLTRB(pos.dx, pos.dy, pos.dx, pos.dy),
      items: items,
      elevation: 8,
    );
  }

  void _openWebConsole() {
    if (_apiServer.isEmpty) return;
    final base = _apiServer.endsWith('/')
        ? _apiServer.substring(0, _apiServer.length - 1)
        : _apiServer;
    launchUrl(Uri.parse('$base/app/'), mode: LaunchMode.externalApplication);
  }

  void _openSettings() => DesktopTabPage.onAddSetting();

  // ---- build ----

  @override
  Widget build(BuildContext context) {
    final c = NdPalette.of(context);
    final isLogin = gFFI.userModel.isLogin;
    final groupPeers = _showDevices && isLogin ? _groupPeers() : <Peer>[];
    final listState = _listState(groupPeers);

    // Resolve what the main area shows.
    late final String title;
    Peer? peer;
    PeerTabIndex peerTab = _peerTab;
    Widget content;
    NdView effective = _view;

    if (_view == NdView.device) {
      peer = _findPeer(_peerId, _peerTab);
      if (peer == null) effective = NdView.auto;
    }
    if (effective == NdView.auto) {
      if (!_accountEnabled) {
        effective = NdView.assist;
      } else if (!isLogin) {
        effective = NdView.auto;
      } else if (_showDevices) {
        peer = _autoPeer(groupPeers);
        peerTab = PeerTabIndex.group;
        effective = peer != null ? NdView.device : NdView.allDevices;
        _maybePinAuto(groupPeers, peer);
      } else {
        effective = NdView.assist;
      }
    }

    // The inline login progress replaces the welcome page while active; the
    // user can still switch to 开始协助 / 收藏 in the meantime.
    final loginPanelActive =
        !isLogin && _login.active && effective == NdView.auto;
    if (loginPanelActive) {
      title = '登录';
      content = NdLoginProgressPanel(myId: _myId);
    } else {
      switch (effective) {
        case NdView.auto:
          title = '欢迎使用${bind.mainGetAppNameSync()}';
          content = NdWelcomePanel(
              onLogin: _startLogin, onAssist: () => _select(NdView.assist));
          break;
        case NdView.device:
          final p = peer!;
          title = ndPeerName(p);
          content = NdDevicePanel(
            key: ValueKey('device-${p.id}'),
            peer: p,
            isSelf: p.id == _myId,
            selfVersion: _version,
            onConnect: () => _connectPeer(p, peerTab),
            actions: _actionsFor(p, peerTab),
            onMore: (pos) => _showPeerMenu(pos, p, peerTab),
          );
          break;
        case NdView.allDevices:
          title = '全部设备';
          final online = groupPeers.where((e) => e.online).length;
          content = NdDeviceGridPanel(
            peers: groupPeers,
            myId: _myId,
            loading: listState == NdDeviceListState.loading,
            error: _groupError(),
            onRetry: _retryList,
            onRefresh: _retryList,
            refreshing: gFFI.groupModel.groupLoading.value,
            summary: groupPeers.isEmpty
                ? '账号下的设备'
                : '共 ${groupPeers.length} 台，$online 台在线',
            emptyTitle: '账号下还没有设备',
            emptyText: '其他电脑用同一账号登录后，会自动出现在这里。',
            onSelect: (p) =>
                _select(NdView.device, peer: p, tab: PeerTabIndex.group),
          );
          break;
        case NdView.assist:
          title = '开始协助';
          content = const NdAssistPanel();
          break;
        case NdView.favorites:
          title = '收藏设备';
          final favs = _favoritePeers();
          content = NdDeviceGridPanel(
            peers: favs,
            myId: _myId,
            summary: favs.isEmpty ? '收藏的设备' : '共 ${favs.length} 台',
            emptyTitle: '还没有收藏的设备',
            emptyText: '选中一台设备后，在设备名旁的 ⋮ 菜单里点「添加到收藏」。',
            onSelect: (p) =>
                _select(NdView.device, peer: p, tab: PeerTabIndex.fav),
          );
          break;
      }
    }

    final showDevicePill = !loginPanelActive && effective == NdView.device;
    final sidebarSelectedPeer =
        showDevicePill && peerTab == PeerTabIndex.group ? peer?.id : null;
    final sidebarPeers = groupPeers.take(_sidebarLimit).toList();
    if (sidebarSelectedPeer != null &&
        !sidebarPeers.any((e) => e.id == sidebarSelectedPeer)) {
      final sel =
          groupPeers.firstWhereOrNull((e) => e.id == sidebarSelectedPeer);
      if (sel != null && sidebarPeers.isNotEmpty) {
        sidebarPeers[sidebarPeers.length - 1] = sel;
      }
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NdSidebar(
          showDevices: _showDevices,
          isLogin: isLogin,
          listState: listState,
          listError: _groupError(),
          onRetryList: _retryList,
          devices: sidebarPeers,
          totalDevices: groupPeers.length,
          myId: _myId,
          selectedPeerId: sidebarSelectedPeer,
          allDevicesSelected:
              !loginPanelActive && effective == NdView.allDevices,
          assistSelected: !loginPanelActive && effective == NdView.assist,
          favoritesSelected:
              (!loginPanelActive && effective == NdView.favorites) ||
                  (showDevicePill && peerTab == PeerTabIndex.fav),
          onSelectPeer: (p) =>
              _select(NdView.device, peer: p, tab: PeerTabIndex.group),
          onSelectAll: () => _select(NdView.allDevices),
          onSelectAssist: () => _select(NdView.assist),
          onSelectFavorites: () => _select(NdView.favorites),
          onLogin: () {
            if (_login.inProgress) {
              // Bring the progress back into view.
              _select(NdView.auto);
            } else {
              _startLogin();
            }
          },
          helpCards: widget.helpCards,
          svcStopped: widget.svcStopped,
        ),
        Expanded(
          child: Container(
            color: c.canvas,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _topBar(context, title,
                    peer: showDevicePill ? peer : null, peerTab: peerTab),
                if (!bind.isOutgoingOnly()) widget.presetPasswordWarning,
                Expanded(child: content),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _topBar(BuildContext context, String title,
      {Peer? peer, required PeerTabIndex peerTab}) {
    final c = NdPalette.of(context);
    return Container(
      height: 56,
      padding: const EdgeInsets.fromLTRB(28, 0, 18, 0),
      decoration:
          BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
      child: Row(
        children: [
          if (peer != null) ...[
            _statusPill(context, peer.online),
            const SizedBox(width: 12),
          ],
          // 标题和 ⋮ 占满中间，齿轮和头像固定在最右；标题放不下才省略。
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: c.t1)),
                ),
                if (peer != null && peer.id != _myId)
                  Builder(builder: (ctx) {
                    return IconButton(
                      tooltip: '更多操作',
                      splashRadius: 18,
                      icon:
                          Icon(Icons.more_vert_rounded, size: 20, color: c.t3),
                      onPressed: () {
                        final box = ctx.findRenderObject() as RenderBox;
                        _showPeerMenu(
                            box.localToGlobal(
                                box.size.bottomCenter(Offset.zero)),
                            peer,
                            peerTab);
                      },
                    );
                  }),
              ],
            ),
          ),
          if (!bind.isDisableSettings())
            IconButton(
              tooltip: '设置',
              splashRadius: 18,
              icon: Icon(Icons.settings_outlined, size: 20, color: c.t2),
              onPressed: _openSettings,
            ),
          if (_accountEnabled) ...[
            const SizedBox(width: 6),
            Obx(() => _avatarMenu(context)),
          ],
        ],
      ),
    );
  }

  Widget _statusPill(BuildContext context, bool online) {
    final c = NdPalette.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 2, 10, 2),
      decoration: BoxDecoration(
        color: online ? const Color(0xFF1B2129) : c.sel,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(
              color: online ? const Color(0xFF35D16A) : const Color(0xFFAAB3BC),
              shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(online ? '在线' : '离线',
            style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: online ? Colors.white : c.t2)),
      ]),
    );
  }

  Widget _avatar(BuildContext context, String name, {double size = 30}) {
    final c = NdPalette.of(context);
    final trimmed = name.trim();
    final letter =
        trimmed.isEmpty ? '?' : trimmed.characters.first.toUpperCase();
    final known = trimmed.isNotEmpty;
    return Container(
      width: size,
      height: size,
      decoration:
          BoxDecoration(color: known ? c.ps : c.sel, shape: BoxShape.circle),
      child: Center(
        child: Text(letter,
            style: TextStyle(
                fontSize: size * 0.43,
                fontWeight: FontWeight.w700,
                color: known ? c.pt : c.t3)),
      ),
    );
  }

  Widget _avatarMenu(BuildContext context) {
    final c = NdPalette.of(context);
    final user = gFFI.userModel;
    final isLogin = user.isLogin;
    final name = isLogin ? user.displayNameOrUserName : '';
    const method = '统一登录';
    PopupMenuItem<String> item(String value, IconData icon, String text,
            {Color? color}) =>
        PopupMenuItem<String>(
          value: value,
          height: 40,
          child: Row(children: [
            Icon(icon, size: 18, color: color ?? c.t1),
            const SizedBox(width: 10),
            Text(text, style: TextStyle(fontSize: 13, color: color ?? c.t1)),
          ]),
        );
    return PopupMenuButton<String>(
      tooltip: isLogin ? '账号' : '未登录',
      offset: const Offset(0, 44),
      color: c.canvas,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: c.line)),
      constraints: const BoxConstraints(minWidth: 240, maxWidth: 280),
      onSelected: (v) {
        switch (v) {
          case 'web':
            _openWebConsole();
            break;
          case 'settings':
            _openSettings();
            break;
          case 'logout':
            logOutConfirmDialog();
            break;
          case 'login':
            _startLogin();
            break;
        }
      },
      itemBuilder: (context) => [
        if (isLogin)
          PopupMenuItem<String>(
            enabled: false,
            child: Row(children: [
              _avatar(context, name),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: c.t1)),
                    Text(
                        user.displayName.value.trim().isNotEmpty &&
                                user.displayName.value != user.userName.value
                            ? '@${user.userName.value} · $method'
                            : method,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: c.t3)),
                  ],
                ),
              ),
            ]),
          )
        else
          PopupMenuItem<String>(
            enabled: false,
            child: Text('还没有登录', style: TextStyle(fontSize: 13, color: c.t3)),
          ),
        const PopupMenuDivider(),
        if (isLogin && _apiServer.isNotEmpty)
          item('web', Icons.language_rounded, '在网页管理设备'),
        if (!isLogin && !_login.inProgress)
          item('login', Icons.login_rounded, '用统一登录登录'),
        if (!bind.isDisableSettings())
          item('settings', Icons.settings_outlined, '设置'),
        if (isLogin)
          item('logout', Icons.logout_rounded, '退出登录', color: c.danger),
      ],
      child: _avatar(context, name),
    );
  }
}
