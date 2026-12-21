import 'package:flutter/widgets.dart';

/// 天色 (D957/D963) colors. The painter lives in
/// features/common/chat_bubble_sky.dart; every color it uses is here.
enum SkySegment { dawn, morning, noon, afternoon, dusk, evening, night }

abstract final class SkyPalette {
  static const white = Color(0xFFFFFFFF);
  static const black = Color(0xFF000000);
  static const clear = Color(0x00FFFFFF);
  static const starDark = Color(0xFFEDEBFF);
  static const starLight = Color(0xFF5E6890);
  static const sunLow = Color(0xFFFFAE6A);
  static const sunHigh = Color(0xFFFFD98E);
  static const sunBreath = Color(0xFFFFE2A8);
  static const moonDark = Color(0xFFEFEAD2);
  static const moonLight = Color(0xFF7E86AA);
  static const meteorLight = Color(0xFF4E5888);
}

@immutable
class SkyColors {
  const SkyColors(
    this.top,
    this.bottom, {
    this.glow,
    this.cloud,
    this.stars = 0,
  });
  final Color top, bottom;

  /// Light along the horizon (dawn, afternoon, dusk, evening).
  final Color? glow;
  final Color? cloud;

  /// Star density, 0 to 1.
  final double stars;
}

/// Body text on every sky keeps at least 4.5:1 (tested).
SkyColors skyColors(SkySegment segment, bool dark) => dark
    ? switch (segment) {
        SkySegment.dawn => const SkyColors(
          Color(0xFF262250),
          Color(0xFF55304F),
          glow: Color(0xFFFF9E7A),
          cloud: Color(0xFFE79A94),
          stars: .2,
        ),
        // Morning is a fresh teal blue, noon the deepest clear blue,
        // afternoon turns warm at the bottom: three different skies.
        SkySegment.morning => const SkyColors(
          Color(0xFF173C58),
          Color(0xFF1F5B6C),
          cloud: Color(0xFFBFDDE6),
        ),
        SkySegment.noon => const SkyColors(
          Color(0xFF1A4A86),
          Color(0xFF2560A0),
          cloud: Color(0xFFDCEBFA),
        ),
        SkySegment.afternoon => const SkyColors(
          Color(0xFF263F60),
          Color(0xFF5E4834),
          glow: Color(0xFFE8B260),
          cloud: Color(0xFFE6C38E),
        ),
        SkySegment.dusk => const SkyColors(
          Color(0xFF2C1D40),
          Color(0xFF5E2D28),
          glow: Color(0xFFFF8A4C),
          cloud: Color(0xFFF29C70),
        ),
        SkySegment.evening => const SkyColors(
          Color(0xFF191B42),
          Color(0xFF2E2550),
          glow: Color(0xFF8A6CC4),
          stars: .45,
        ),
        SkySegment.night => const SkyColors(
          Color(0xFF0A1229),
          Color(0xFF111B37),
          stars: 1,
        ),
      }
    : switch (segment) {
        SkySegment.dawn => const SkyColors(
          Color(0xFFEDE3F3),
          Color(0xFFFCE3D4),
          glow: Color(0xFFFFB38A),
          cloud: Color(0xFFF6B9A6),
          stars: .15,
        ),
        SkySegment.morning => const SkyColors(
          Color(0xFFE0F0F6),
          Color(0xFFF2FAFB),
          cloud: Color(0xFFFFFFFF),
        ),
        SkySegment.noon => const SkyColors(
          Color(0xFFD4E8FB),
          Color(0xFFEAF4FE),
          cloud: Color(0xFFFFFFFF),
        ),
        SkySegment.afternoon => const SkyColors(
          Color(0xFFE6EEF6),
          Color(0xFFFBEFD8),
          glow: Color(0xFFF3C77E),
          cloud: Color(0xFFF7DDB0),
        ),
        SkySegment.dusk => const SkyColors(
          Color(0xFFF5DCD2),
          Color(0xFFEBD3E4),
          glow: Color(0xFFFF9A62),
          cloud: Color(0xFFF5A98C),
        ),
        // Evening is a warm lilac with a violet horizon; night is cool slate.
        SkySegment.evening => const SkyColors(
          Color(0xFFE2D8F2),
          Color(0xFFF2DDEB),
          glow: Color(0xFFC6A2E4),
          stars: .25,
        ),
        SkySegment.night => const SkyColors(
          Color(0xFFCAD4EC),
          Color(0xFFDCE2F2),
          stars: .8,
        ),
      };
