import 'package:flutter/widgets.dart';

typedef ChatBubbleColors = ({
  Color own,
  Color other,
  Color edge,
  Color accent,
  Color? inner,
  Color? gradientEnd,
});

abstract final class ChatBubblePalette {
  /// D392: another person's skin accents and movement at half strength.
  static const otherSideLayer = Color(0x80000000);
  // Plate shading toward the bottom edge, and the 夜幕信号 corner hatching.
  static const plateShade = Color(0xFF000000);
  static const signalHatch = Color(0xFF15161A);

  // Native visor source: NightShadowVisorFrame.cs:12–15.
  static const _nightPlate = Color(0xFF030304);
  static const _nightRed = Color(0xFFFF2032);
  static const _nightDeepRed = Color(0xFF8E0A16);
  static const _nightDarkRed = Color(0xFF5C040E);
  static const nightshadeRed = _nightRed;
  static const nightshadeBladeMid = Color(0xFFAD0C20);
  static const nightshadeBladeDark = Color(0xFF610514);
  static const nightshadeBladeGlint = Color(0xFFFFC2C8);
  static const nightshadeRivet = Color(0xFF420311);
  static final nightshadeFlow = Color.lerp(
    _nightRed,
    const Color(0xFFFFFFFF),
    .64,
  )!;
  static const nightshadeDark = (
    own: _nightPlate,
    other: _nightPlate,
    edge: _nightDarkRed,
    accent: _nightRed,
    inner: _nightDeepRed,
    gradientEnd: null,
  );
  static const nightshadeLight = (
    own: Color(0xFFFDF0F1),
    other: Color(0xFFFFF7F7),
    edge: _nightDarkRed,
    accent: _nightRed,
    inner: _nightDeepRed,
    gradientEnd: null,
  );

  // Native visor source: VerdictVisorGeometry.cs:9–12, 15.
  static const _verdictWhite = Color(0xFFE5EAEE);
  static const _verdictGray = Color(0xFF8997A2);
  static const _verdictInner = Color(0xFF46505A);
  static const _verdictRed = Color(0xFFF12D3F);
  static const verdictDark = (
    own: Color(0xFF0B1015),
    other: Color(0xFF0B1015),
    edge: _verdictGray,
    accent: _verdictRed,
    inner: _verdictInner,
    gradientEnd: null,
  );
  static const verdictLight = (
    own: _verdictWhite,
    other: Color(0xFFF5F7F9),
    edge: _verdictGray,
    accent: _verdictRed,
    inner: _verdictInner,
    gradientEnd: null,
  );
  static const verdictMetalHighlight = _verdictWhite;
  // D1370: hot core of the red seam inside the Verdict spine.
  static const verdictSeamGlint = Color(0xFFFFC2C8);

  // FlagshipVisorYellow / FlagshipVisorNeon, D275 reference (11-26).
  static const _signalCyan = Color(0xFF1EE8FF);
  static const signalYellow = Color(0xFFFCE812);
  static const signalGlow = Color(0xFFFFFAD6);
  // 夜幕之声 r4: the red half of the glitch's channel split.
  static const signalSplitRed = Color(0xFFFF3B55);
  static const signalMetal = Color(0xFF22242C);
  static const _signalBlack = Color(0xFF08080C);
  static const nightfallDark = (
    own: _signalBlack,
    other: _signalBlack,
    edge: signalYellow,
    accent: signalYellow,
    inner: _signalCyan,
    gradientEnd: null,
  );
  static const nightfallLight = (
    own: Color(0xFFE8E9ED),
    other: Color(0xFFF5F5F7),
    edge: _signalBlack,
    accent: signalYellow,
    inner: _signalCyan,
    gradientEnd: null,
  );

  // D399: 星云 replaces 星图, 极光 replaces 座舱.
  static const nebulaDark = (
    own: Color(0xFF1E1233),
    other: Color(0xFF180F29),
    edge: Color(0xFFB28CFF),
    accent: Color(0xFF7FE7FF),
    inner: Color(0xFFFF6FD8),
    gradientEnd: null,
  );
  static const nebulaLight = (
    own: Color(0xFFF3ECFF),
    other: Color(0xFFF8F4FF),
    edge: Color(0xFF7A55C9),
    accent: Color(0xFF1B9DBF),
    inner: Color(0xFFC0389E),
    gradientEnd: null,
  );
  static const auroraDark = (
    own: Color(0xFF0D2427),
    other: Color(0xFF0B1E21),
    edge: Color(0xFF4FD8B4),
    accent: Color(0xFF8BFFCF),
    inner: Color(0xFF4FA8FF),
    gradientEnd: null,
  );
  static const auroraLight = (
    own: Color(0xFFE6F8F3),
    other: Color(0xFFF1FBF8),
    edge: Color(0xFF1F9C7E),
    accent: Color(0xFF138A6A),
    inner: Color(0xFF2A78C8),
    gradientEnd: null,
  );

  // D401 static candidates replacing 星图 / 座舱 (charting and material).
  static const blueprintDark = (
    own: Color(0xFF0F2A4A),
    other: Color(0xFF0D2440),
    edge: Color(0xFF8EC5FF),
    accent: Color(0xFFE6F2FF),
    inner: Color(0xFF3E7BC2),
    gradientEnd: null,
  );
  static const blueprintLight = (
    own: Color(0xFFE8F1FC),
    other: Color(0xFFF1F6FD),
    edge: Color(0xFF3B73B5),
    accent: Color(0xFF1C4E8A),
    inner: Color(0xFF9DBEE6),
    gradientEnd: null,
  );
  static const contourDark = (
    own: Color(0xFF15130F),
    other: Color(0xFF12110D),
    edge: Color(0xFFD4AF37),
    accent: Color(0xFFF5DE8C),
    inner: Color(0xFF6E5A1E),
    gradientEnd: null,
  );
  static const contourLight = (
    own: Color(0xFFF7F2E3),
    other: Color(0xFFFBF8EF),
    edge: Color(0xFF9C7A1C),
    accent: Color(0xFF6E5410),
    inner: Color(0xFFD9C27A),
    gradientEnd: null,
  );
  static const ceramicDark = (
    own: Color(0xFF2C3036),
    other: Color(0xFF262A2F),
    edge: Color(0xFFD8DCE0),
    accent: Color(0xFFFF7A1A),
    inner: Color(0xFF8A9096),
    gradientEnd: null,
  );
  static const ceramicLight = (
    own: Color(0xFFF4F5F6),
    other: Color(0xFFF8F9FA),
    edge: Color(0xFF8F959B),
    accent: Color(0xFFE5600A),
    inner: Color(0xFFC6CBD0),
    gradientEnd: null,
  );
  // D419: pure black carbon (no red); the weave is painted with carbonTow.
  static const carbonDark = (
    own: Color(0xFF0E0F11),
    other: Color(0xFF0C0D0F),
    edge: Color(0xFF6E747C),
    accent: Color(0xFFB8BEC6),
    inner: Color(0xFF050506),
    gradientEnd: null,
  );
  static const carbonLight = (
    own: Color(0xFFE4E6E8),
    other: Color(0xFFECEEEF),
    edge: Color(0xFF55595F),
    accent: Color(0xFF3A3D42),
    inner: Color(0xFF3A3D42),
    gradientEnd: null,
  );
  static const carbonTow = Color(0xFFE8EEF6);

  // D414 color candidates for 等高线 beside black and gold.
  static const contourJadeDark = (
    own: Color(0xFF0F1412),
    other: Color(0xFF0D110F),
    edge: Color(0xFF3FB98A),
    accent: Color(0xFFA6EBCB),
    inner: Color(0xFF1E5A43),
    gradientEnd: null,
  );
  static const contourJadeLight = (
    own: Color(0xFFEAF6F0),
    other: Color(0xFFF2FAF6),
    edge: Color(0xFF237A59),
    accent: Color(0xFF14513A),
    inner: Color(0xFFA9D9C2),
    gradientEnd: null,
  );
  static const contourTitaniumDark = (
    own: Color(0xFF111316),
    other: Color(0xFF0E1013),
    edge: Color(0xFF8FB4D6),
    accent: Color(0xFFDDEBF7),
    inner: Color(0xFF3A5068),
    gradientEnd: null,
  );
  static const contourTitaniumLight = (
    own: Color(0xFFEDF2F7),
    other: Color(0xFFF4F7FA),
    edge: Color(0xFF4C6F91),
    accent: Color(0xFF2B4762),
    inner: Color(0xFFB3C7DA),
    gradientEnd: null,
  );
}
