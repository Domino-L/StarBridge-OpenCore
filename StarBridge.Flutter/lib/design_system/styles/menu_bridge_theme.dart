import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import 'menu_bridge_palette.dart';

/// D1056 甲: the in-game menu's one theme. The menu chrome and the lookup
/// window (工具线 LookupTheme derives from it) read every colour, radius and
/// the backing strength from here, so there is one set of values, not two.
///
/// [MenuBridgeTheme.clear] is the D1052 通透 look and the default when no
/// theme extension is installed. Light desktop previews keep following the
/// client tokens through [MenuBridgeColors].
@immutable
class MenuBridgeTheme extends ThemeExtension<MenuBridgeTheme> {
  const MenuBridgeTheme({
    required this.text,
    required this.muted,
    required this.blue,
    required this.green,
    required this.amber,
    required this.danger,
    required this.onAccent,
    required this.divider,
    required this.surface,
    required this.dockFill,
    required this.titleFill,
    required this.fieldFill,
    required this.raised,
    required this.hover,
    required this.selectedFill,
    required this.edge,
    required this.edgeActive,
    required this.radiusWindow,
    required this.radiusPlate,
    required this.radiusControl,
    required this.backdropOpacity,
    required this.kindMineral,
    required this.kindMission,
    required this.kindPlace,
    required this.kindOther,
  });

  /// D1052 通透.
  static const clear = MenuBridgeTheme(
    text: BridgeInk.text,
    muted: BridgeInk.muted,
    blue: BridgeInk.blue,
    green: BridgeInk.green,
    amber: BridgeInk.amber,
    danger: BridgeInk.danger,
    onAccent: BridgeInk.onAccent,
    divider: BridgeInk.divider,
    surface: BridgeInk.surface,
    dockFill: BridgeInk.dockFill,
    titleFill: BridgeInk.titleFill,
    fieldFill: BridgeInk.fieldFill,
    raised: BridgeInk.raised,
    hover: BridgeInk.hover,
    selectedFill: BridgeInk.selectedFill,
    edge: BridgeInk.edge,
    edgeActive: BridgeInk.edgeActive,
    radiusWindow: BridgeRadius.window,
    radiusPlate: BridgeRadius.plate,
    radiusControl: BridgeRadius.control,
    backdropOpacity: BridgeInk.backdropOpacity,
    kindMineral: BridgeInk.amber,
    kindMission: BridgeInk.green,
    kindPlace: BridgeInk.blue,
    kindOther: BridgeInk.muted,
  );

  static MenuBridgeTheme of(BuildContext context) =>
      Theme.of(context).extension<MenuBridgeTheme>() ?? clear;

  final Color text;
  final Color muted;
  final Color blue;
  final Color green;
  final Color amber;
  final Color danger;
  final Color onAccent;
  final Color divider;

  /// Window ground; see-through in 通透.
  final Color surface;
  final Color dockFill;
  final Color titleFill;
  final Color fieldFill;

  /// Tiles and cards.
  final Color raised;
  final Color hover;
  final Color selectedFill;
  final Color edge;
  final Color edgeActive;

  final double radiusWindow;
  final double radiusPlate;
  final double radiusControl;

  /// How far a window backs what lies beneath it (menu text, lower windows,
  /// lit HUD modules). Windows compute their patches from this.
  final double backdropOpacity;

  /// Lookup category marks (3×12 bar plus same-colour label).
  final Color kindMineral;
  final Color kindMission;
  final Color kindPlace;
  final Color kindOther;

  @override
  MenuBridgeTheme copyWith({
    Color? text,
    Color? muted,
    Color? blue,
    Color? green,
    Color? amber,
    Color? danger,
    Color? onAccent,
    Color? divider,
    Color? surface,
    Color? dockFill,
    Color? titleFill,
    Color? fieldFill,
    Color? raised,
    Color? hover,
    Color? selectedFill,
    Color? edge,
    Color? edgeActive,
    double? radiusWindow,
    double? radiusPlate,
    double? radiusControl,
    double? backdropOpacity,
    Color? kindMineral,
    Color? kindMission,
    Color? kindPlace,
    Color? kindOther,
  }) => MenuBridgeTheme(
    text: text ?? this.text,
    muted: muted ?? this.muted,
    blue: blue ?? this.blue,
    green: green ?? this.green,
    amber: amber ?? this.amber,
    danger: danger ?? this.danger,
    onAccent: onAccent ?? this.onAccent,
    divider: divider ?? this.divider,
    surface: surface ?? this.surface,
    dockFill: dockFill ?? this.dockFill,
    titleFill: titleFill ?? this.titleFill,
    fieldFill: fieldFill ?? this.fieldFill,
    raised: raised ?? this.raised,
    hover: hover ?? this.hover,
    selectedFill: selectedFill ?? this.selectedFill,
    edge: edge ?? this.edge,
    edgeActive: edgeActive ?? this.edgeActive,
    radiusWindow: radiusWindow ?? this.radiusWindow,
    radiusPlate: radiusPlate ?? this.radiusPlate,
    radiusControl: radiusControl ?? this.radiusControl,
    backdropOpacity: backdropOpacity ?? this.backdropOpacity,
    kindMineral: kindMineral ?? this.kindMineral,
    kindMission: kindMission ?? this.kindMission,
    kindPlace: kindPlace ?? this.kindPlace,
    kindOther: kindOther ?? this.kindOther,
  );

  @override
  MenuBridgeTheme lerp(MenuBridgeTheme? other, double t) {
    if (other == null) return this;
    Color c(Color a, Color b) => Color.lerp(a, b, t)!;
    double d(double a, double b) => lerpDouble(a, b, t)!;
    return MenuBridgeTheme(
      text: c(text, other.text),
      muted: c(muted, other.muted),
      blue: c(blue, other.blue),
      green: c(green, other.green),
      amber: c(amber, other.amber),
      danger: c(danger, other.danger),
      onAccent: c(onAccent, other.onAccent),
      divider: c(divider, other.divider),
      surface: c(surface, other.surface),
      dockFill: c(dockFill, other.dockFill),
      titleFill: c(titleFill, other.titleFill),
      fieldFill: c(fieldFill, other.fieldFill),
      raised: c(raised, other.raised),
      hover: c(hover, other.hover),
      selectedFill: c(selectedFill, other.selectedFill),
      edge: c(edge, other.edge),
      edgeActive: c(edgeActive, other.edgeActive),
      radiusWindow: d(radiusWindow, other.radiusWindow),
      radiusPlate: d(radiusPlate, other.radiusPlate),
      radiusControl: d(radiusControl, other.radiusControl),
      backdropOpacity: d(backdropOpacity, other.backdropOpacity),
      kindMineral: c(kindMineral, other.kindMineral),
      kindMission: c(kindMission, other.kindMission),
      kindPlace: c(kindPlace, other.kindPlace),
      kindOther: c(kindOther, other.kindOther),
    );
  }
}

/// Installs [MenuBridgeTheme.clear] for the in-game menu unless a menu theme
/// is already installed. Menu controls reused outside the menu (standalone
/// social windows) see no extension and keep their opaque grounds.
class MenuBridgeThemeScope extends StatelessWidget {
  const MenuBridgeThemeScope({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    if (base.extension<MenuBridgeTheme>() != null) return child;
    return Theme(
      data: base.copyWith(
        extensions: [...base.extensions.values, MenuBridgeTheme.clear],
      ),
      child: child,
    );
  }
}
