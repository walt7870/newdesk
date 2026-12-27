import 'package:flutter/widgets.dart';

class MobileSessionViewport extends StatelessWidget {
  final Widget canvas;
  final Widget lockBanner;

  const MobileSessionViewport({
    super.key,
    required this.canvas,
    required this.lockBanner,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      // The inner Stack has only a positioned frame when controls are hidden.
      children: [
        Positioned.fill(child: canvas),
        lockBanner,
      ],
    );
  }
}
