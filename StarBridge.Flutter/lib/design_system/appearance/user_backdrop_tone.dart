import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

/// 一张图里最亮和最暗的部分（各去掉 0.5% 的极端像素），用来决定要压多暗。
final class UserBackdropTone {
  const UserBackdropTone({required this.darkest, required this.brightest});

  final Color darkest;
  final Color brightest;

  /// [rgba] 是缩略图的原始像素。
  factory UserBackdropTone.fromRgba(ByteData rgba) {
    final count = rgba.lengthInBytes ~/ 4;
    assert(count > 0);
    final pixels = List<Color>.generate(count, (i) {
      final o = i * 4;
      return Color.fromARGB(
        255,
        rgba.getUint8(o),
        rgba.getUint8(o + 1),
        rgba.getUint8(o + 2),
      );
    });
    final luminance = [for (final c in pixels) c.computeLuminance()];
    final order = List<int>.generate(count, (i) => i)
      ..sort((a, b) => luminance[a].compareTo(luminance[b]));
    final cut = (count * .005).floor();
    return UserBackdropTone(
      darkest: pixels[order[cut]],
      brightest: pixels[order[count - 1 - cut]],
    );
  }
}

double textContrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (math.max(x, y) + .05) / (math.min(x, y) + .05);
}

/// 盖一层多浓的 [under]，才能让主文字达到 7:1、次要文字达到 [secondaryTarget]。
/// [extreme] 是图里对文字最不利的颜色。结果不低于 [floor]，最高 .98。
double requiredBackdropDim({
  required Color under,
  required Color extreme,
  required Color primary,
  required Color secondary,
  required double secondaryTarget,
  required double floor,
}) {
  for (var step = (floor * 100).round(); step < 98; step++) {
    final mixed = Color.alphaBlend(
      under.withValues(alpha: step / 100),
      extreme,
    );
    if (textContrast(primary, mixed) >= 7 &&
        textContrast(secondary, mixed) >= secondaryTarget) {
      return step / 100;
    }
  }
  return .98;
}
