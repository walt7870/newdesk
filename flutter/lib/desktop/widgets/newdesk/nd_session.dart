// NewDesk 远程会话里的小部件：首帧后按远端屏幕比例调整窗口、对方锁屏时的解锁提示。

import 'dart:math' as math;

import 'package:desktop_multi_window/desktop_multi_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/shared_state.dart';
import 'package:flutter_hbb/common/widgets/dialog.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:get/get.dart';
import 'package:window_size/window_size.dart' as window_size;

/// 本机选项：关掉「连接后按对方屏幕比例调整窗口」（默认开）。
const kNdOptionAutoFitWindow = 'nd-auto-fit-window';

/// 平台附加信息里被控端是否停在锁屏 / 登录界面（见 server/connection.rs）。
const kNdPlatformAdditionsLocked = 'nd_locked';

final Set<String> _ndFittedSessions = {};

/// 首帧画面出来后，把会话窗口调成对方屏幕的比例，并尽量占满本机屏幕（留一点边），
/// 这样「适应窗口」时两侧不留黑边。只调整本机窗口，不改对方分辨率。
///
/// 只在 macOS、单标签、非全屏、非最大化、「适应窗口」时做，每个会话只做一次，
/// 之后用户手动拖的大小不会被重连覆盖。
Future<void> ndFitWindowToRemote(FFI ffi) async {
  if (!isMacOS) return;
  if (bind.mainGetLocalOption(key: kNdOptionAutoFitWindow) == 'N') return;
  final key = ffi.sessionId.toString();
  if (_ndFittedSessions.contains(key)) return;
  _ndFittedSessions.add(key);
  if (stateGlobal.fullscreen.isTrue) return;
  if (RemoteCountState.find().value != 1) return;
  final viewStyle =
      await bind.sessionGetViewStyle(sessionId: ffi.sessionId) ?? '';
  if (viewStyle != kRemoteViewStyleAdaptive) return;
  final rw = ffi.canvasModel.getDisplayWidth().toDouble();
  final rh = ffi.canvasModel.getDisplayHeight().toDouble();
  if (rw <= 0 || rh <= 0) return;

  final views = WidgetsBinding.instance.platformDispatcher.views;
  if (views.isEmpty) return;
  final media = MediaQueryData.fromView(views.first).size;
  final wc = WindowController.fromWindowId(stateGlobal.windowId);
  final window_size.Screen? screen;
  final Rect frame;
  try {
    if (await wc.isMaximized()) return;
    frame = await wc.getFrame();
    screen = (await window_size.getWindowInfo()).screen;
  } catch (_) {
    return;
  }
  if (screen == null) return;

  final hEdge = CanvasModel.leftToEdge +
      CanvasModel.rightToEdge +
      math.max(0.0, frame.width - media.width);
  final vEdge = CanvasModel.topToEdge +
      CanvasModel.bottomToEdge +
      math.max(0.0, frame.height - media.height);
  final vis = screen.visibleFrame;
  final maxW = vis.width * 0.94 - hEdge;
  final maxH = vis.height * 0.94 - vEdge;
  if (maxW < 300 || maxH < 200) return;
  // 远端比本机屏幕小时按原始大小，不放大。
  final s = math.min(1.0, math.min(maxW / rw, maxH / rh));
  final width = (rw * s + hEdge).roundToDouble();
  final height = (rh * s + vEdge).roundToDouble();
  if (width < 300 || height < 300) return;
  // 已经很接近目标比例（黑边不到 8 像素）就不动，免得窗口跳一下。
  final curW = media.width - CanvasModel.leftToEdge - CanvasModel.rightToEdge;
  final curH = media.height - CanvasModel.topToEdge - CanvasModel.bottomToEdge;
  final fit = math.min(curW / rw, curH / rh);
  if ((curW - rw * fit).abs() < 8 && (curH - rh * fit).abs() < 8) return;

  // 以当前窗口中心为基准，再夹到可见区域内。和「调整窗口」一样只用 getFrame / visibleFrame 的
  // 同一套坐标，不自己假设原点在左上还是左下（macOS 的屏幕坐标原点在左下）。
  var left = frame.left + (frame.width - width) / 2;
  var top = frame.top + (frame.height - height) / 2;
  if (left < vis.left) left = vis.left;
  if (top < vis.top) top = vis.top;
  if (left + width > vis.right) left = vis.right - width;
  if (top + height > vis.bottom) top = vis.bottom - height;
  try {
    await wc.setFrame(Rect.fromLTWH(left, top, width, height));
  } catch (_) {
    return;
  }
  stateGlobal.setMaximized(false);
}

/// 对方电脑停在锁屏界面时，画面顶部的提示条：「对方电脑已锁屏 · 解锁」。
/// 记住过开机密码并开了自动解锁时，被控端会自己输入，这里就不提示。
class NdLockedBanner extends StatefulWidget {
  final FFI ffi;
  final double top;
  const NdLockedBanner({Key? key, required this.ffi, this.top = 52})
      : super(key: key);

  @override
  State<NdLockedBanner> createState() => _NdLockedBannerState();
}

class _NdLockedBannerState extends State<NdLockedBanner> {
  bool _dismissed = false;

  FFI get ffi => widget.ffi;

  Future<bool> _autoUnlocks() async {
    final p =
        await bind.sessionGetOption(sessionId: ffi.sessionId, arg: 'os-password') ??
            '';
    final a =
        await bind.sessionGetOption(sessionId: ffi.sessionId, arg: 'auto-login') ??
            '';
    return p.isNotEmpty && a.isNotEmpty;
  }

  Future<void> _unlock() async {
    final saved =
        await bind.sessionGetOption(sessionId: ffi.sessionId, arg: 'os-password') ??
            '';
    if (saved.isNotEmpty) {
      bind.sessionInputOsPassword(sessionId: ffi.sessionId, value: saved);
      setState(() => _dismissed = true);
      return;
    }
    _showUnlockDialog();
  }

  void _showUnlockDialog() {
    final controller = TextEditingController();
    var remember = true;
    final name = ffi.ffiModel.pi.hostname;
    ffi.dialogManager.show((setState, close, context) {
      submit() {
        final text = controller.text;
        if (text.isEmpty) return;
        if (remember) {
          bind.sessionPeerOption(
              sessionId: ffi.sessionId, name: 'os-password', value: text);
          bind.sessionPeerOption(
              sessionId: ffi.sessionId, name: 'auto-login', value: 'Y');
        }
        bind.sessionInputOsPassword(sessionId: ffi.sessionId, value: text);
        close();
        if (mounted) this.setState(() => _dismissed = true);
      }

      return CustomAlertDialog(
        title: Text(name.isEmpty ? '解锁对方电脑' : '解锁 $name'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('输入对方电脑的开机密码，NewDesk 会替你在锁屏界面输入。',
                style: TextStyle(
                    fontSize: 13,
                    color: Theme.of(context).textTheme.bodySmall?.color)),
            const SizedBox(height: 12),
            PasswordWidget(controller: controller, autoFocus: true),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('记住密码，下次锁屏时自动解锁'),
              subtitle: const Text('密码加密保存在本机，只用于这台设备'),
              value: remember,
              onChanged: (v) => setState(() => remember = v ?? false),
            ),
          ],
        ),
        actions: [
          dialogButton('取消', onPressed: close, isOutline: true),
          dialogButton('解锁', onPressed: submit),
        ],
        onSubmit: submit,
        onCancel: close,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (_dismissed || ffi.ffiModel.waitForFirstImage.isTrue) {
        return const Offstage();
      }
      final locked =
          ffi.ffiModel.pi.platformAdditions[kNdPlatformAdditionsLocked] == true;
      if (!locked) return const Offstage();
      return FutureBuilder<bool>(
        future: _autoUnlocks(),
        builder: (context, snap) {
          if (snap.data != false) return const Offstage();
          return Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: EdgeInsets.only(top: widget.top),
              child: Material(
                color: const Color(0xE6202124),
                borderRadius: BorderRadius.circular(20),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.lock_outline_rounded,
                          size: 16, color: Colors.white),
                      const SizedBox(width: 8),
                      const Text('对方电脑已锁屏',
                          style: TextStyle(color: Colors.white, fontSize: 13)),
                      const SizedBox(width: 10),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 28),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          textStyle: const TextStyle(fontSize: 13),
                        ),
                        onPressed: _unlock,
                        child: const Text('解锁'),
                      ),
                      IconButton(
                        tooltip: '关闭提示',
                        iconSize: 16,
                        visualDensity: VisualDensity.compact,
                        color: Colors.white70,
                        onPressed: () => setState(() => _dismissed = true),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );
    });
  }
}
