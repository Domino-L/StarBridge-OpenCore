import 'dart:ui';

Rect initialRelayPageBounds(Size viewport) {
  final width = (viewport.width - 48).clamp(900.0, 1180.0);
  final height = (viewport.height - 120).clamp(600.0, 760.0);
  // Initial placement only: never clamp a restored or manually moved window.
  return Rect.fromLTWH(
    (viewport.width - width) / 2,
    (viewport.height - height) / 2,
    width,
    height,
  );
}
