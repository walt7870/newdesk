import 'package:flutter/widgets.dart';
import 'package:flutter_hbb/mobile/widgets/session_viewport.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'remote frame fills the phone and accepts taps with controls hidden',
    (tester) async {
      const frame = Key('frame');
      var taps = 0;
      addTearDown(() => tester.binding.setSurfaceSize(null));
      for (final size in [const Size(390, 760), const Size(760, 390)]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: MobileSessionViewport(
              canvas: Stack(
                children: [
                  Positioned.fill(
                    child: GestureDetector(
                      onTap: () => taps++,
                      child: const ColoredBox(
                        key: frame,
                        color: Color(0xFF3399FF),
                      ),
                    ),
                  ),
                  const Offstage(),
                ],
              ),
              lockBanner: const Offstage(),
            ),
          ),
        );
        expect(tester.getSize(find.byKey(frame)), size);
        await tester.tapAt(size.center(Offset.zero));
      }
      expect(taps, 2);
    },
  );
}
