import 'dart:ui' show Brightness, Color;

/// Telemetry panel console (D1666 丁 仪表台): the shading that makes cut
/// grooves, recessed wells and lit lips. Black for a recess, white for a lit
/// edge; the light theme uses softer recesses and brighter lips so the
/// console reads as pressed metal, not grey.
final class TelemetryConsolePalette {
  const TelemetryConsolePalette._({
    required this.wellTop,
    required this.wellBottom,
    required this.wellShadow,
    required this.wellLip,
    required this.insetFill,
    required this.insetShadow,
    required this.insetLip,
    required this.groove,
    required this.grooveLip,
    required this.surfaceEdge,
    required this.grain,
    required this.slotTrack,
    required this.slotTick,
    required this.lampCell,
    required this.lampShadow,
  });

  static const clear = Color(0x00000000);

  static const dark = TelemetryConsolePalette._(
    wellTop: Color(0x40000000),
    wellBottom: Color(0x1A000000),
    wellShadow: Color(0x8C000000),
    wellLip: Color(0x14FFFFFF),
    insetFill: Color(0x2E000000),
    insetShadow: Color(0x66000000),
    insetLip: Color(0x12FFFFFF),
    groove: Color(0x99000000),
    grooveLip: Color(0x12FFFFFF),
    surfaceEdge: Color(0x1AFFFFFF),
    grain: Color(0x05FFFFFF),
    slotTrack: Color(0x59000000),
    slotTick: Color(0x33FFFFFF),
    lampCell: Color(0x52000000),
    lampShadow: Color(0x80000000),
  );

  static const light = TelemetryConsolePalette._(
    wellTop: Color(0x0F000000),
    wellBottom: Color(0x05000000),
    wellShadow: Color(0x2E000000),
    wellLip: Color(0xB3FFFFFF),
    insetFill: Color(0x08000000),
    insetShadow: Color(0x24000000),
    insetLip: Color(0xB3FFFFFF),
    groove: Color(0x24000000),
    grooveLip: Color(0xCCFFFFFF),
    surfaceEdge: Color(0x1F000000),
    grain: Color(0x04000000),
    slotTrack: Color(0x14000000),
    slotTick: Color(0x2E000000),
    lampCell: Color(0x0D000000),
    lampShadow: Color(0x29000000),
  );

  static TelemetryConsolePalette of(Brightness brightness) => brightness == Brightness.light ? light : dark;

  final Color wellTop, wellBottom, wellShadow, wellLip;
  final Color insetFill, insetShadow, insetLip;
  final Color groove, grooveLip, surfaceEdge, grain;
  final Color slotTrack, slotTick, lampCell, lampShadow;
}
