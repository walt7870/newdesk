import 'dart:async';

import 'package:auto_size_text_field/auto_size_text_field.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/models/nd_update_model.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/common/widgets/connection_page_title.dart';
import 'package:flutter_hbb/common/widgets/login.dart';
import 'package:flutter_hbb/common/widgets/peer_card.dart';
import 'package:flutter_hbb/models/peer_tab_model.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter_hbb/models/peer_model.dart';

import '../../common.dart';
import '../../common/widgets/peer_tab_page.dart';
import '../../common/widgets/autocomplete.dart';
import '../../consts.dart';
import '../../models/model.dart';
import '../../models/platform_model.dart';
import '../widgets/nd_mobile.dart';
import 'home_page.dart';

/// Connection page for connecting to a remote peer.
///
/// NewDesk (Android): the account's devices first (online state, one tap to
/// connect), with a sign-in prompt when not signed in; recent and favorite
/// devices one tap away; the ID field keeps direct connections.
class ConnectionPage extends StatefulWidget implements PageShape {
  ConnectionPage({Key? key, required this.appBarActions}) : super(key: key);

  @override
  final icon = const Icon(Icons.devices_outlined);

  @override
  final title = translate("Connection");

  @override
  final List<Widget> appBarActions;

  @override
  State<ConnectionPage> createState() => _ConnectionPageState();

  /// Bumped to bring the "我的设备" list to front (e.g. sign-in started from
  /// the settings page, whose progress card lives in that list).
  static final showDevicesRequest = ValueNotifier<int>(0);
}

enum _NdList { devices, recent, favorites }

enum _NdListState { loading, error, empty, ready }

/// State for the connection page.
class _ConnectionPageState extends State<ConnectionPage> {
  /// Controller for the id input bar.
  final _idController = IDTextEditingController();
  final RxBool _idEmpty = true.obs;

  final FocusNode _idFocusNode = FocusNode();
  final TextEditingController _idEditingController = TextEditingController();

  final AllPeersLoader _allPeersLoader = AllPeersLoader();

  StreamSubscription? _uniLinksSubscription;

  // https://github.com/flutter/flutter/issues/157244
  Iterable<Peer> _autocompleteOpts = [];

  // ---- NewDesk device lists ----
  _NdList _list = _NdList.recent;
  String _myId = '';
  List<String> _favIds = [];
  bool _usingPublicServer = true;
  Timer? _onlineTimer;
  Timer? _listTimer;
  DateTime _lastOnlineQuery = DateTime.fromMillisecondsSinceEpoch(0);
  Set<String> _lastOnlineIds = {};
  final List<StreamSubscription> _subs = [];
  Listenable? _models;

  NewDeskOidcLogin get _login => NewDeskOidcLogin.instance;
  bool get _accountEnabled => !isWeb && !bind.isDisableAccount();
  bool get _showDevices => _accountEnabled && !bind.isDisableGroupPanel();

  _ConnectionPageState() {
    if (!isWeb) _uniLinksSubscription = listenUniLinks();
    _idController.addListener(() {
      _idEmpty.value = _idController.text.isEmpty;
    });
    Get.put<IDTextEditingController>(_idController);
  }

  @override
  void initState() {
    super.initState();
    _allPeersLoader.init(setState);
    _idFocusNode.addListener(onFocusChanged);
    if (_idController.text.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final lastRemoteId = await bind.mainGetLastRemoteId();
        if (lastRemoteId != _idController.id) {
          setState(() {
            _idController.id = lastRemoteId;
          });
        }
      });
    }
    Get.put<TextEditingController>(_idEditingController);
    if (!isWeb) _initDeviceLists();
  }

  void _onShowDevicesRequest() {
    if (_showDevices && _list != _NdList.devices) {
      setState(() => _list = _NdList.devices);
    }
  }

  void _initDeviceLists() {
    if (_showDevices) _list = _NdList.devices;
    ConnectionPage.showDevicesRequest.addListener(_onShowDevicesRequest);
    _models = Listenable.merge([
      _login,
      gFFI.groupModel.peersModel,
      gFFI.recentPeersModel,
      gFFI.favoritePeersModel,
    ]);
    _models!.addListener(_onModelChanged);
    final user = gFFI.userModel;
    final group = gFFI.groupModel;
    _subs.addAll([
      user.userName.listen((_) => _onModelChanged()),
      user.networkError.listen((_) => _onModelChanged()),
      group.groupLoading.listen((_) => _onModelChanged()),
      group.groupLoadError.listen((_) => _onModelChanged()),
      // loadCache() fills the list without a peers-model event.
      group.peers.listen((_) => _onModelChanged()),
    ]);
    if (_showDevices) {
      group.loadCache();
      // 缓存先显示；已登录就静默拉一次，之后每 60 秒再拉，设备改名/新增能自动出现。
      if (user.isLogin) group.pull(force: true, quiet: true);
      _listTimer = Timer.periodic(const Duration(seconds: 60), (_) {
        if (gFFI.userModel.isLogin) {
          gFFI.groupModel.pull(force: true, quiet: true);
        }
      });
    }
    bind.mainLoadRecentPeers();
    bind.mainLoadFavPeers();
    _reloadFavIds();
    () async {
      final id = await bind.mainGetMyId();
      final pub = await bind.mainIsUsingPublicServer();
      if (!mounted) return;
      setState(() {
        _myId = id;
        _usingPublicServer = pub;
      });
    }();
    _onlineTimer =
        Timer.periodic(const Duration(seconds: 1), (_) => _tickOnlines());
  }

  void _onModelChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _reloadFavIds() async {
    final favs = (await bind.mainGetFav()).toList();
    if (mounted) setState(() => _favIds = favs);
  }

  // ---- data ----

  List<Peer> _groupPeers() {
    if (!_showDevices || !gFFI.userModel.isLogin) return [];
    final list = gFFI.groupModel.peersModel.peers.toList();
    list.sort((a, b) {
      if (a.online != b.online) return a.online ? -1 : 1;
      return ndMobilePeerName(a)
          .toLowerCase()
          .compareTo(ndMobilePeerName(b).toLowerCase());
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

  List<Peer> _recentPeers() => gFFI.recentPeersModel.peers.toList();

  List<Peer> _currentPeers() {
    switch (_list) {
      case _NdList.devices:
        return _groupPeers();
      case _NdList.recent:
        return _recentPeers();
      case _NdList.favorites:
        return _favoritePeers();
    }
  }

  PeerTabIndex get _peerTab {
    switch (_list) {
      case _NdList.devices:
        return PeerTabIndex.group;
      case _NdList.recent:
        return PeerTabIndex.recent;
      case _NdList.favorites:
        return PeerTabIndex.fav;
    }
  }

  String _groupError() {
    final user = gFFI.userModel;
    if (user.networkError.value.isNotEmpty) {
      return user.networkErrorFromServer.value
          ? '服务器返回错误：${user.networkError.value}'
          : '连不上服务器，请检查网络';
    }
    if (gFFI.groupModel.groupLoadError.value.isNotEmpty) {
      return '设备列表加载失败';
    }
    return '';
  }

  _NdListState _groupState(List<Peer> peers) {
    final group = gFFI.groupModel;
    if (peers.isNotEmpty) return _NdListState.ready;
    if (_groupError().isNotEmpty) return _NdListState.error;
    if (group.groupLoading.value || !group.initialized) {
      return _NdListState.loading;
    }
    return _NdListState.empty;
  }

  Future<void> _refresh() async {
    if (isAndroid) unawaited(NdUpdate.check());
    switch (_list) {
      case _NdList.devices:
        if (!gFFI.userModel.isLogin) return;
        if (gFFI.userModel.networkError.value.isNotEmpty) {
          gFFI.userModel.refreshCurrentUser();
        } else {
          await gFFI.groupModel.pull(force: true);
        }
        break;
      case _NdList.recent:
        await bind.mainLoadRecentPeers();
        break;
      case _NdList.favorites:
        await bind.mainLoadFavPeers();
        await _reloadFavIds();
        break;
    }
    _lastOnlineIds = {}; // query online states again right away
  }

  void _tickOnlines() {
    final ids = _currentPeers().map((e) => e.id).toSet()..remove('');
    if (ids.isEmpty) return;
    final now = DateTime.now();
    final changed = !setEquals(ids, _lastOnlineIds);
    final interval = Duration(seconds: _usingPublicServer ? 20 : 6);
    if (!changed && now.difference(_lastOnlineQuery) < interval) return;
    bind.queryOnlines(ids: ids.toList(growable: false));
    _lastOnlineQuery = now;
    _lastOnlineIds = ids;
  }

  // ---- actions ----

  /// Callback for the connect button.
  /// Connects to the selected peer.
  void onConnect() {
    var id = _idController.id;
    connect(context, id);
  }

  void _connectPeer(Peer peer,
      {bool isFileTransfer = false, bool isTerminal = false}) {
    connectInPeerTab(context, peer, _peerTab,
        isFileTransfer: isFileTransfer, isTerminal: isTerminal);
  }

  Future<void> _toggleFavorite(Peer peer, bool isFav) async {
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
  }

  void _showPeerActions(Peer peer) {
    final isFav = _favIds.contains(peer.id);
    final isSelf = peer.id == _myId;
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        Widget action(IconData icon, String text, VoidCallback onTap) =>
            ListTile(
              leading: Icon(icon),
              title: Text(text),
              onTap: () {
                Navigator.of(ctx).pop();
                onTap();
              },
            );
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(ndMobilePeerName(peer),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleLarge),
                    const SizedBox(height: 2),
                    Text(_peerSubtitle(peer),
                        style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant)),
                  ],
                ),
              ),
              const Divider(height: 1),
              if (!isSelf) ...[
                action(Icons.cast_connected_outlined, '远程控制',
                    () => _connectPeer(peer)),
                action(Icons.drive_folder_upload_outlined, '文件传输',
                    () => _connectPeer(peer, isFileTransfer: true)),
                if (!isTerminalMenuHidden())
                  action(Icons.terminal_rounded, '终端',
                      () => _connectPeer(peer, isTerminal: true)),
              ],
              action(isFav ? Icons.star_rounded : Icons.star_outline_rounded,
                  isFav ? '取消收藏' : '添加到收藏', () => _toggleFavorite(peer, isFav)),
              action(Icons.copy_rounded, '复制设备 ID', () {
                Clipboard.setData(ClipboardData(text: peer.id));
                showToast(translate('Copied'));
              }),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  String _peerSubtitle(Peer peer) {
    final parts = <String>[
      peer.id == _myId ? '本机' : (peer.online ? '在线' : '离线'),
      if (ndMobilePlatformLabel(peer.platform).isNotEmpty)
        ndMobilePlatformLabel(peer.platform),
      formatID(peer.id),
    ];
    return parts.join(' · ');
  }

  void onFocusChanged() {
    _idEmpty.value = _idEditingController.text.isEmpty;
    if (_idFocusNode.hasFocus) {
      if (_allPeersLoader.needLoad) {
        _allPeersLoader.getAllPeers();
      }

      final textLength = _idEditingController.value.text.length;
      // Select all to facilitate removing text, just following the behavior of address input of chrome.
      _idEditingController.selection =
          TextSelection(baseOffset: 0, extentOffset: textLength);
    }
  }

  // ---- build ----

  @override
  Widget build(BuildContext context) {
    Provider.of<FfiModel>(context);
    if (isWeb) {
      // The web client keeps the original layout.
      return CustomScrollView(
        slivers: [
          SliverList(
              delegate: SliverChildListDelegate([
            _buildRemoteIDTextField(),
          ])),
          SliverFillRemaining(
            hasScrollBody: true,
            child: PeerTabPage(),
          )
        ],
      ).marginOnly(top: 2, left: 10, right: 10);
    }
    final peers = _currentPeers();
    return RefreshIndicator(
      onRefresh: _refresh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (isAndroid) const _NdMobileUpdateBanner(),
                _buildRemoteIDTextField(),
                _buildListSwitcher(),
              ],
            ),
          ),
          ..._buildListSlivers(peers),
          const SliverToBoxAdapter(child: SizedBox(height: 16)),
        ],
      ),
    );
  }

  Widget _buildListSwitcher() {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
      child: SegmentedButton<_NdList>(
        showSelectedIcon: false,
        expandedInsets: EdgeInsets.zero,
        style: SegmentedButton.styleFrom(
          backgroundColor: cs.surfaceContainerHighest,
          foregroundColor: cs.onSurfaceVariant,
          selectedForegroundColor: cs.onPrimaryContainer,
          selectedBackgroundColor: cs.surface,
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
          side: BorderSide.none,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        segments: [
          if (_showDevices)
            const ButtonSegment(value: _NdList.devices, label: Text('我的设备')),
          const ButtonSegment(value: _NdList.recent, label: Text('最近连接')),
          const ButtonSegment(value: _NdList.favorites, label: Text('收藏')),
        ],
        selected: {_list},
        onSelectionChanged: (selection) {
          setState(() => _list = selection.single);
          if (_list == _NdList.favorites) {
            bind.mainLoadFavPeers();
            _reloadFavIds();
          } else if (_list == _NdList.recent) {
            bind.mainLoadRecentPeers();
          }
        },
      ),
    );
  }

  List<Widget> _buildListSlivers(List<Peer> peers) {
    Widget box(Widget w) => SliverToBoxAdapter(child: w);
    switch (_list) {
      case _NdList.devices:
        if (!gFFI.userModel.isLogin) {
          return [box(_buildLoginCard())];
        }
        final state = _groupState(peers);
        final online = peers.where((e) => e.online).length;
        final loading = gFFI.groupModel.groupLoading.value;
        final header = NdSectionHeader(
          peers.isEmpty ? '账号下的设备' : '共 ${peers.length} 台 · $online 台在线',
          trailing: loading && peers.isNotEmpty
              ? const Padding(
                  padding: EdgeInsets.all(12),
                  child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2)))
              : IconButton(
                  tooltip: '刷新',
                  icon: const Icon(Icons.refresh_rounded),
                  onPressed: loading ? null : _refresh),
        );
        switch (state) {
          case _NdListState.loading:
            return [
              box(header),
              box(const NdStateView(
                  icon: Icons.devices_outlined,
                  title: '正在加载设备…',
                  loading: true)),
            ];
          case _NdListState.error:
            return [
              box(header),
              box(NdStateView(
                  icon: Icons.cloud_off_rounded,
                  title: _groupError(),
                  text: '下拉或点下面的按钮重试。',
                  error: true,
                  actionLabel: '重试',
                  onAction: _refresh)),
            ];
          case _NdListState.empty:
            return [
              box(header),
              box(NdStateView(
                  icon: Icons.devices_other_outlined,
                  title: '账号下还没有设备',
                  text: '其他电脑用同一账号登录 NewDesk 后，会自动出现在这里。',
                  actionLabel: '刷新',
                  onAction: _refresh)),
            ];
          case _NdListState.ready:
            final err = _groupError();
            return [
              box(header),
              if (err.isNotEmpty) box(_buildInlineError('$err，列表可能不是最新的')),
              _peerList(peers),
            ];
        }
      case _NdList.recent:
        if (peers.isEmpty) {
          return [
            box(const NdStateView(
                icon: Icons.history_rounded,
                title: '还没有连接记录',
                text: '在上方输入对方的设备 ID 发起连接，连接过的设备会出现在这里。')),
          ];
        }
        return [box(const NdSectionHeader('最近连接')), _peerList(peers)];
      case _NdList.favorites:
        if (peers.isEmpty) {
          return [
            box(const NdStateView(
                icon: Icons.star_outline_rounded,
                title: '还没有收藏的设备',
                text: '点设备右侧的 ⋯，选「添加到收藏」。')),
          ];
        }
        return [box(const NdSectionHeader('收藏的设备')), _peerList(peers)];
    }
  }

  Widget _peerList(List<Peer> peers) {
    return SliverList.builder(
      itemCount: peers.length,
      itemBuilder: (context, i) => _buildPeerTile(peers[i]),
    );
  }

  Widget _buildInlineError(String text) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Row(children: [
        Icon(Icons.error_outline_rounded, size: 18, color: cs.error),
        const SizedBox(width: 8),
        Expanded(
            child: Text(text,
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: cs.error))),
        TextButton(onPressed: _refresh, child: const Text('重试')),
      ]),
    );
  }

  Widget _buildPeerTile(Peer peer) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isSelf = peer.id == _myId;
    final online = peer.online;
    final avatar = Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: online || isSelf
                ? cs.primaryContainer
                : cs.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Icon(ndMobilePlatformIcon(peer.platform),
              size: 22,
              color: online || isSelf
                  ? cs.onPrimaryContainer
                  : cs.onSurfaceVariant),
        ),
        if (!isSelf)
          Positioned(
            right: -1,
            bottom: -1,
            child: Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                color: ndOnlineColor(online),
                shape: BoxShape.circle,
                border: Border.all(color: cs.surface, width: 2),
              ),
            ),
          ),
      ],
    );
    return Card.filled(
        color: cs.surface,
        margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          minVerticalPadding: 11,
          contentPadding: const EdgeInsetsDirectional.only(start: 16, end: 4),
          leading: avatar,
          title: Text(ndMobilePeerName(peer),
              maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(_peerSubtitle(peer),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                  color: online && !isSelf
                      ? ndOnlineColor(true)
                      : cs.onSurfaceVariant)),
          trailing: IconButton(
            tooltip: '更多操作',
            icon: const Icon(Icons.more_horiz_rounded),
            onPressed: () => _showPeerActions(peer),
          ),
          onTap:
              isSelf ? () => _showPeerActions(peer) : () => _connectPeer(peer),
          onLongPress: () => _showPeerActions(peer),
        ));
  }

  /// Sign-in prompt, or the inline progress of a running sign-in.
  Widget _buildLoginCard() {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final phase = _login.phase;
    final failed = phase == NewDeskLoginPhase.failed;
    final busy = _login.inProgress;
    String title;
    String text;
    if (phase == NewDeskLoginPhase.preparing) {
      title = '正在准备登录…';
      text = '马上会打开浏览器。';
    } else if (phase == NewDeskLoginPhase.waiting) {
      title = '请在浏览器里完成登录';
      text = '登录后回到 NewDesk，设备会自动出现。'
          '$kNewDeskOidcTimeoutMinutes 分钟内有效。';
    } else if (phase == NewDeskLoginPhase.finishing) {
      title = '正在完成登录…';
      text = '正在获取账号和设备信息。';
    } else if (failed) {
      title = '没有登录成功';
      text = _login.error;
    } else {
      title = '随时连接你的电脑';
      text = '登录后，即可直接连接同一账号下的设备。';
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 36, 24, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (failed)
              Icon(Icons.error_outline_rounded, size: 44, color: cs.error)
            else
              const NdDeviceArt(),
            const SizedBox(height: 16),
            Text(title,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium?.copyWith(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: failed ? cs.error : cs.onSurface)),
            const SizedBox(height: 8),
            Text(text,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: cs.onSurfaceVariant, height: 1.5)),
            if (busy) ...[
              const SizedBox(height: 16),
              const LinearProgressIndicator(),
            ],
            const SizedBox(height: 24),
            if (!busy)
              Center(
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(184, 46),
                    shape: const StadiumBorder(),
                    textStyle: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  onPressed: _login.start,
                  child: Text(failed ? '重新登录' : '登录 NewDesk'),
                ),
              ),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                if (phase == NewDeskLoginPhase.waiting &&
                    _login.url.isNotEmpty) ...[
                  FilledButton.tonal(
                      onPressed: _login.openUrl, child: const Text('打开登录页')),
                  OutlinedButton(
                      onPressed: _login.copyUrl, child: const Text('复制链接')),
                ],
                if (busy || failed)
                  TextButton(onPressed: _login.cancel, child: const Text('取消')),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// UI for the remote ID TextField.
  /// Search for a peer and connect to it if the id exists.
  Widget _buildRemoteIDTextField() {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final m3 = theme.useMaterial3;
    final w = Padding(
      padding: m3
          ? const EdgeInsets.fromLTRB(16, 12, 16, 8)
          : const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
      // Material 自带底色：上方插入提示横幅后 Ink 的底色不会跟着重画。
      child: Material(
        color: m3 ? cs.surface : theme.cardColor,
        borderRadius: BorderRadius.all(Radius.circular(m3 ? 16 : 13)),
        child: SizedBox(
          height: m3 ? 56 : 68,
          child: Row(
            children: <Widget>[
              if (m3)
                Padding(
                    padding: const EdgeInsets.only(left: 18),
                    child:
                        Icon(Icons.tag_rounded, color: cs.primary, size: 21)),
              Expanded(
                child: Container(
                  padding: EdgeInsets.only(left: m3 ? 12 : 16, right: 8),
                  child: RawAutocomplete<Peer>(
                    optionsBuilder: (TextEditingValue textEditingValue) {
                      if (textEditingValue.text == '') {
                        _autocompleteOpts = const Iterable<Peer>.empty();
                      } else if (_allPeersLoader.peers.isEmpty &&
                          !_allPeersLoader.isPeersLoaded) {
                        Peer emptyPeer = Peer(
                          id: '',
                          username: '',
                          hostname: '',
                          alias: '',
                          platform: '',
                          tags: [],
                          hash: '',
                          password: '',
                          forceAlwaysRelay: false,
                          rdpPort: '',
                          rdpUsername: '',
                          loginName: '',
                          device_group_name: '',
                          note: '',
                        );
                        _autocompleteOpts = [emptyPeer];
                      } else {
                        String textWithoutSpaces =
                            textEditingValue.text.replaceAll(" ", "");
                        if (int.tryParse(textWithoutSpaces) != null) {
                          textEditingValue = TextEditingValue(
                            text: textWithoutSpaces,
                            selection: textEditingValue.selection,
                          );
                        }
                        String textToFind = textEditingValue.text.toLowerCase();

                        _autocompleteOpts = _allPeersLoader.peers
                            .where((peer) =>
                                peer.id.toLowerCase().contains(textToFind) ||
                                peer.username
                                    .toLowerCase()
                                    .contains(textToFind) ||
                                peer.hostname
                                    .toLowerCase()
                                    .contains(textToFind) ||
                                peer.alias.toLowerCase().contains(textToFind))
                            .toList();
                        _allPeersLoader.queryOnlines(_autocompleteOpts);
                      }
                      return _autocompleteOpts;
                    },
                    focusNode: _idFocusNode,
                    textEditingController: _idEditingController,
                    fieldViewBuilder: (BuildContext context,
                        TextEditingController fieldTextEditingController,
                        FocusNode fieldFocusNode,
                        VoidCallback onFieldSubmitted) {
                      updateTextAndPreserveSelection(
                          fieldTextEditingController, _idController.text);
                      return AutoSizeTextField(
                        controller: fieldTextEditingController,
                        focusNode: fieldFocusNode,
                        minFontSize: 16,
                        autocorrect: false,
                        enableSuggestions: false,
                        keyboardType: TextInputType.visiblePassword,
                        textInputAction: TextInputAction.go,
                        // keyboardType: TextInputType.number,
                        onChanged: (String text) {
                          _idController.id = text;
                        },
                        style: m3
                            ? theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w600, letterSpacing: 0.5)
                            : const TextStyle(
                                fontFamily: 'WorkSans',
                                fontWeight: FontWeight.bold,
                                fontSize: 30,
                                color: MyTheme.idColor,
                              ),
                        decoration: InputDecoration(
                          hintText: m3 ? '输入远程设备 ID' : null,
                          labelText: m3 ? null : translate('Remote ID'),
                          hintStyle: m3
                              ? theme.textTheme.bodyMedium
                                  ?.copyWith(color: cs.onSurfaceVariant)
                              : null,
                          border: InputBorder.none,
                          isDense: m3,
                          helperStyle: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                            color: MyTheme.darkGray,
                          ),
                          labelStyle: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 16,
                            letterSpacing: 0.2,
                            color: MyTheme.darkGray,
                          ),
                        ),
                        inputFormatters: [IDTextInputFormatter()],
                        onSubmitted: (_) {
                          onConnect();
                        },
                      );
                    },
                    onSelected: (option) {
                      setState(() {
                        _idController.id = option.id;
                        FocusScope.of(context).unfocus();
                      });
                    },
                    optionsViewBuilder: (BuildContext context,
                        AutocompleteOnSelected<Peer> onSelected,
                        Iterable<Peer> options) {
                      options = _autocompleteOpts;
                      double maxHeight = options.length * 50;
                      if (options.length == 1) {
                        maxHeight = 52;
                      } else if (options.length == 3) {
                        maxHeight = 146;
                      } else if (options.length == 4) {
                        maxHeight = 193;
                      }
                      maxHeight = maxHeight.clamp(0, 200);
                      return Align(
                          alignment: Alignment.topLeft,
                          child: Container(
                              decoration: BoxDecoration(
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withOpacity(0.3),
                                    blurRadius: 5,
                                    spreadRadius: 1,
                                  ),
                                ],
                              ),
                              child: ClipRRect(
                                  borderRadius: BorderRadius.circular(5),
                                  child: Material(
                                      elevation: 4,
                                      child: ConstrainedBox(
                                          constraints: BoxConstraints(
                                            maxHeight: maxHeight,
                                            maxWidth: 320,
                                          ),
                                          child: _allPeersLoader
                                                      .peers.isEmpty &&
                                                  !_allPeersLoader.isPeersLoaded
                                              ? Container(
                                                  height: 80,
                                                  child: Center(
                                                      child:
                                                          CircularProgressIndicator(
                                                    strokeWidth: 2,
                                                  )))
                                              : ListView(
                                                  padding:
                                                      EdgeInsets.only(top: 5),
                                                  children: options
                                                      .map((peer) =>
                                                          AutocompletePeerTile(
                                                              onSelect: () =>
                                                                  onSelected(
                                                                      peer),
                                                              peer: peer))
                                                      .toList(),
                                                ))))));
                    },
                  ),
                ),
              ),
              Obx(() => Offstage(
                    offstage: _idEmpty.value,
                    child: IconButton(
                        tooltip: '清除',
                        onPressed: () {
                          setState(() {
                            _idController.clear();
                          });
                        },
                        icon: Icon(Icons.clear,
                            color:
                                m3 ? cs.onSurfaceVariant : MyTheme.darkGray)),
                  )),
              if (m3)
                Obx(() => Padding(
                      padding: const EdgeInsets.only(right: 7),
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(66, 40),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          disabledBackgroundColor: cs.primaryContainer,
                          disabledForegroundColor: cs.onPrimaryContainer,
                          textStyle: const TextStyle(
                              fontSize: 14, fontWeight: FontWeight.w600),
                        ),
                        onPressed: _idEmpty.value ? null : onConnect,
                        child: const Text('连接'),
                      ),
                    ))
              else
                SizedBox(
                  width: 60,
                  height: 60,
                  child: IconButton(
                    icon: const Icon(Icons.arrow_forward,
                        color: MyTheme.darkGray, size: 45),
                    onPressed: onConnect,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    final child = Column(children: [
      if (isWebDesktop)
        getConnectionPageTitle(context, true)
            .marginOnly(bottom: 10, top: 15, left: 12),
      w
    ]);
    return Align(
        alignment: Alignment.topCenter,
        child: Container(constraints: kMobilePageConstraints, child: child));
  }

  @override
  void dispose() {
    ConnectionPage.showDevicesRequest.removeListener(_onShowDevicesRequest);
    _uniLinksSubscription?.cancel();
    _idController.dispose();
    _idFocusNode.removeListener(onFocusChanged);
    _allPeersLoader.clear();
    _idFocusNode.dispose();
    _idEditingController.dispose();
    _models?.removeListener(_onModelChanged);
    for (final s in _subs) {
      s.cancel();
    }
    _onlineTimer?.cancel();
    _listTimer?.cancel();
    if (Get.isRegistered<IDTextEditingController>()) {
      Get.delete<IDTextEditingController>();
    }
    if (Get.isRegistered<TextEditingController>()) {
      Get.delete<TextEditingController>();
    }
    super.dispose();
  }
}

/// App bar account entry on the mobile home page: the signed-in account with
/// "manage on the web" and "sign out", or a sign-in button.
class NdAccountAction extends StatelessWidget {
  const NdAccountAction({Key? key}) : super(key: key);

  Future<void> _openWebConsole() async {
    final api = (await bind.mainGetApiServer()).trim();
    if (api.isEmpty) return;
    final base = api.endsWith('/') ? api.substring(0, api.length - 1) : api;
    launchUrl(Uri.parse('$base/app/'), mode: LaunchMode.externalApplication);
  }

  void _showSheet(BuildContext context) {
    final user = gFFI.userModel;
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final name = user.displayNameOrUserName;
        final handle = user.displayName.value.trim().isNotEmpty &&
                user.displayName.value != user.userName.value
            ? '@${user.userName.value} · 统一登录'
            : '统一登录';
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: _avatar(ctx, name, 40),
                title: Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium),
                subtitle: Text(handle),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.language_rounded),
                title: const Text('在网页管理设备'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _openWebConsole();
                },
              ),
              ListTile(
                leading:
                    Icon(Icons.logout_rounded, color: theme.colorScheme.error),
                title: Text('退出登录',
                    style: TextStyle(color: theme.colorScheme.error)),
                onTap: () {
                  Navigator.of(ctx).pop();
                  logOutConfirmDialog();
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  static Widget _avatar(BuildContext context, String name, double size) {
    final cs = Theme.of(context).colorScheme;
    final trimmed = name.trim();
    final letter =
        trimmed.isEmpty ? '?' : trimmed.characters.first.toUpperCase();
    final fallback = CircleAvatar(
      radius: size / 2,
      backgroundColor: cs.primaryContainer,
      child: Text(letter,
          style: TextStyle(
              fontSize: size * 0.42,
              fontWeight: FontWeight.w600,
              color: cs.onPrimaryContainer)),
    );
    final url = bind.mainResolveAvatarUrl(avatar: gFFI.userModel.avatar.value);
    return buildAvatarWidget(
            avatar: url, size: size, borderRadius: null, fallback: fallback) ??
        fallback;
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final user = gFFI.userModel;
      // 未登录时登录入口在页面里（「我的设备」的登录卡片、设置里的账号），这里不重复放。
      if (user.userName.value.isEmpty) return const SizedBox.shrink();
      return IconButton(
        tooltip: '账号',
        icon: _avatar(context, user.displayNameOrUserName, 30),
        onPressed: () => _showSheet(context),
      );
    });
  }
}

/// NewDesk：首页顶部「有新版本」提示（见 models/nd_update_model.dart）。
class _NdMobileUpdateBanner extends StatelessWidget {
  const _NdMobileUpdateBanner();

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (NdUpdate.latestBuild.value <= 0) return const SizedBox.shrink();
      final cs = Theme.of(context).colorScheme;
      final failed = NdUpdate.phase.value == NdUpdatePhase.failed;
      final busy = NdUpdate.phase.value == NdUpdatePhase.preparing;
      return Card(
        margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        color: cs.primaryContainer,
        elevation: 0,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          child: Row(children: [
            Icon(Icons.system_update_rounded, color: cs.onPrimaryContainer),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('有新版本 ${NdUpdate.latestLabel}',
                      style: Theme.of(context)
                          .textTheme
                          .titleSmall
                          ?.copyWith(color: cs.onPrimaryContainer)),
                  const SizedBox(height: 2),
                  Text(
                      failed
                          ? NdUpdate.error.value
                          : NdUpdate.status.value.isNotEmpty
                              ? NdUpdate.status.value
                              : '登录后优先下载增量补丁，安装时需系统确认。',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: failed ? cs.error : cs.onPrimaryContainer)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: busy ? null : () => NdUpdate.apply(),
              child: Text(busy ? '更新中' : failed ? '重试' : '更新'),
            ),
          ]),
        ),
      );
    });
  }
}
