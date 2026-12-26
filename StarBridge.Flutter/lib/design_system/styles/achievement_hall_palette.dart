import 'package:flutter/material.dart';

class AchievementHallPalette {
  const AchievementHallPalette({required this.light});

  final bool light;

  Color get sky => light ? const Color(0xffe1eaf3) : const Color(0xff101b2b);
  Color get horizon =>
      light ? const Color(0xfff0f4f8) : const Color(0xff182940);
  Color get chart => light ? const Color(0xff647d9d) : const Color(0xff8ba8cb);
  Color get stars => light ? const Color(0xff527397) : const Color(0xffd1e8ff);
  Color get nebula => light ? const Color(0xff819cc3) : const Color(0xff668ccb);
  Color get nebulaAccent =>
      light ? const Color(0xff9c98c0) : const Color(0xff8e82bf);
  Color get wall => const Color(0xff171f2e);
  Color get lamp => const Color(0xff9fbade);
  Color get wallText => const Color(0xffeef3fc);
  Color get wallCaption => const Color(0xffb6c6db);
  Color get lockedAccent => light ? steel.ink : steel.glint;
  Color get pointsArtBadgeFill => wall.withValues(alpha: .82);

  // D449: not earned keeps its tier colour, washed toward a cool grey and
  // dashed, so it reads as the tier but clearly unearned. The bright frame
  // colour, lifted toward its glint, is used on both backgrounds: the darker
  // ink turns gold into bronze.
  Color lockedQualityEdge(
    AchievementHallFinish finish, {
    required bool hover,
  }) => Color.lerp(
    Color.lerp(finish.frame, finish.glint, .3),
    light ? const Color(0xff8a95a3) : const Color(0xffa0aab5),
    .25,
  )!.withValues(alpha: hover ? 1 : .85);

  /// The points badge is dark on both backgrounds, so its ink is always the
  /// bright accent.
  Color pointsInk(Color accent) => light ? const Color(0xff4cb2f5) : accent;
  Color mutedPoints(Color accent) => accent.withValues(alpha: .72);
  Color get lockedDivider => chart.withValues(alpha: .38);

  LinearGradient get sceneCardScrim {
    const shadow = Color(0xff101722);
    return LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        shadow.withValues(alpha: .86),
        shadow.withValues(alpha: .72),
        shadow.withValues(alpha: .90),
      ],
      stops: const [0, .55, 1],
    );
  }

  static const lockedArt = ColorFilter.matrix([
    .16,
    .31,
    .06,
    0,
    0,
    .16,
    .31,
    .06,
    0,
    0,
    .16,
    .31,
    .06,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
  ]);

  /// A hidden card in the hall: darker, and its frame keeps the tier colour that
  /// tool/tint_concealed_achievement_art.py put into the picture. Also for the
  /// plain icon of a hidden SCM achievement in the detail.
  static const concealedArt = ColorFilter.matrix([
    .72,
    0,
    0,
    0,
    0,
    0,
    .72,
    0,
    0,
    0,
    0,
    0,
    .72,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
  ]);

  static const steel = AchievementHallFinish(
    frame: Color(0xff9aabbb),
    glint: Color(0xffe2ebf3),
    ink: Color(0xff4f6274),
  );
  static const teal = AchievementHallFinish(
    frame: Color(0xff22b8ad),
    glint: Color(0xffa6fff0),
    ink: Color(0xff0b7a72),
  );
  // The quantum tier draws a static red-to-violet gradient frame (quantumFrame);
  // this finish is the flat fallback (locked dashed edge) and keeps text-grade contrast.
  static const red = AchievementHallFinish(
    frame: Color(0xffff6b9a),
    glint: Color(0xffffb4c8),
    ink: Color(0xff9b1450),
  );
  static const quantumFrame = [
    Color(0xffff3b30),
    Color(0xffc2185b),
    Color(0xff7b2cbf),
  ];
  // Locked cards use the same red-to-violet sweep with dashes. Lifted on the
  // dark background and deepened on the light one so every stop keeps 4.5:1.
  static const quantumLockedFrame = [
    Color(0xffff7a6e),
    Color(0xfff0629a),
    Color(0xffa98bff),
  ];
  static const quantumLockedFrameOnLight = [
    Color(0xffc62a20),
    Color(0xffa3124a),
    Color(0xff6a2bb0),
  ];
  // Same hues, darker, so the frame keeps its contrast on a light background.
  static const quantumFrameOnLight = [
    Color(0xffd32a20),
    Color(0xffa3124a),
    Color(0xff5f1f99),
  ];
  static const gold = AchievementHallFinish(
    frame: Color(0xffe6ab35),
    glint: Color(0xffffe7a6),
    ink: Color(0xffa36a0c),
  );
}

class AchievementHallFinish {
  const AchievementHallFinish({
    required this.frame,
    required this.glint,
    required this.ink,
  });

  final Color frame;
  final Color glint;
  final Color ink;
}
