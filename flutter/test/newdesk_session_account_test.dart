import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/desktop/widgets/tabbar_widget.dart';
import 'package:flutter_hbb/common/shared_state.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/input_model.dart';
import 'package:flutter_hbb/desktop/pages/desktop_setting_page.dart';
import 'package:flutter_hbb/desktop/widgets/newdesk/nd_session_toolbar.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/user_model.dart';
import 'package:flutter_test/flutter_test.dart';

class _Session extends Fake implements FFI {
  @override
  late final qualityMonitorModel = QualityMonitorModel(WeakReference(this));
}

void main() {
  testWidgets('opening the web device link reuses the existing desktop tab',
      (tester) async {
    const id = '123456789';
    final tabs = DesktopTabController(tabType: DesktopTabType.remoteScreen);
    TabInfo tab(String key) =>
        TabInfo(key: key, label: key, page: const SizedBox());
    tabs.add(tab(id));
    final args = urlLinkToCmdArgs(Uri.parse('newdesk://connection/new/$id'));
    expect(args, ['--connect', id]);
    tabs.add(tab(args![1]));
    expect(tabs.length, 1);
    await tester.pump(const Duration(milliseconds: 100));
  });

  test('adaptive desktop fills the viewport and maps both edges to the peer',
      () {
    for (final size in [
      const Size(1300, 711),
      const Size(1470, 894),
      const Size(1470, 956),
      const Size(1130, 750)
    ]) {
      final view = ViewStyle(
          style: kRemoteViewStyleAdaptive,
          width: size.width,
          height: size.height,
          displayWidth: 3024,
          displayHeight: 1964);
      final stretch = view.adaptiveStretch;
      final width = view.displayWidth * view.scale;
      final height = view.displayHeight * view.scale;
      expect(width * stretch.dx, closeTo(size.width, 0.001));
      expect(height * stretch.dy, closeTo(size.height, 0.001));
      final canvas = CanvasCoords()
        ..size = size
        ..stretch = stretch;
      final restored = CanvasCoords.fromJson(canvas.toJson());
      for (final fraction in [0.0, 0.5, 1.0]) {
        final p = restored.unscaleDesktop(
            size.width * fraction, size.height * fraction);
        expect(
            p.dx, closeTo((size.width - width) / 2 + width * fraction, 0.001));
        expect(p.dy,
            closeTo((size.height - height) / 2 + height * fraction, 0.001));
      }
    }
  });

  testWidgets(
      'connection status never fills the remote desktop across the dock',
      (tester) async {
    const id = 'test';
    ConnectionTypeState.init(id);
    addTearDown(() => ConnectionTypeState.delete(id));
    ConnectionTypeState.find(id)
      ..setSecure(true)
      ..setDirect(true)
      ..setStreamType('TCP');
    final session = _Session();
    for (final axis in Axis.values) {
      final vertical = axis == Axis.vertical;
      await tester.pumpWidget(MaterialApp(
        home: Material(
          child: Align(
            alignment: Alignment.topLeft,
            child: SingleChildScrollView(
              scrollDirection: axis,
              child: NdConnStatusChip(id: id, ffi: session, vertical: vertical),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final size = tester.getSize(find.byType(NdConnStatusChip));
      expect(vertical ? size.width : size.height, inInclusiveRange(30, 50));
    }
  });

  testWidgets('account settings show login and react to profile changes',
      (tester) async {
    final user = UserModel(WeakReference(_Session()));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: SizedBox(width: 320, child: NdAccountSettings(user: user))),
    ));
    expect(find.text('登录'), findsOneWidget);
    user.userName.value = 'tester';
    await tester.pumpAndSettle();
    expect(find.text('tester'), findsOneWidget);
    user.displayName.value = '测试用户';
    await tester.pumpAndSettle();
    expect(find.text('测试用户'), findsOneWidget);
    expect(find.byTooltip('退出登录'), findsOneWidget);
    user.userName.value = '';
    await tester.pumpAndSettle();
    expect(find.text('登录'), findsOneWidget);
  });
}
