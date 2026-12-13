import 'dart:ui';

abstract final class PointsRedeemSuccessPalette {
  static const scrim = Color(0xB3000000);
  static const impactWhite = Color(0xFFFFFCFD);

  // NightShadowVisorFrame.cs: NightPlate, NightRed, NightDeepRed,
  // NightGraphite and NightInk.
  static const nightBlack = Color(0xFF030304);
  static const nightRed = Color(0xFFFF2032);
  static const nightDeepRed = Color(0xFF8E0A16);
  static const nightGray = Color(0xFF78808A);
  static const nightWhite = Color(0xFFE8EDF2);

  // NightShadowVisorTransition.cs: NightTransGlow.
  static const nightTransitionGlow = Color(0xFFFF1A2A);

  // VerdictVisorFrame.cs: VerdictPlate.
  static const verdictPlate = Color(0xFF030304);

  // VerdictVisorGeometry.cs: VerdictWhite, VerdictGray, VerdictInner,
  // VerdictRed, VerdictChannel, VerdictCore, VerdictDark, VerdictCool,
  // and VerdictBevel.
  static const verdictWhite = Color(0xFFE5EAEE);
  static const verdictGray = Color(0xFF8997A2);
  static const verdictInner = Color(0xFF46505A);
  static const verdictRed = Color(0xFFF12D3F);
  static const verdictChannel = Color(0xFF762333);
  static const verdictCore = Color(0xFFFFAAB2);
  static const verdictDark = Color(0xFF0B1015);
  static const verdictCool = Color(0xFFC8E1FF);
  static const verdictBevel = Color(0xFF788490);

  // NightfallVisorFrame.cs: CyPlate, CyYellow, CyCyan, CyNeonCore; ink is the
  // members module's name white.
  static const nightfallBlack = Color(0xFF08090E);
  static const nightfallYellow = Color(0xFFFCEE0A);
  static const nightfallCyan = Color(0xFF1EE8FF);
  static const nightfallCore = Color(0xFFFFFAD6);
  static const nightfallWhite = Color(0xFFECF0F6);

  // chat_bubble_palette.dart signalSplitRed: the glitch's red channel.
  static const nightfallSplitRed = Color(0xFFFF3B55);
}
