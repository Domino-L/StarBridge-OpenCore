import 'package:flutter/material.dart';

import '../../design_system/styles/future_restraint_style.dart';
import '../../design_system/styles/menu_bridge_theme.dart';
import '../../design_system/theme/theme_builder.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';

/// Use the client's dark theme directly. Menu layout and window opacity are
/// separate concerns, not reasons to introduce another color system.
ThemeData buildMenuOverlayTheme(
  Locale locale, {
  bool reduceMotion = false,
  InteractionSuite interactionSuite = InteractionSuite.standard,
}) => buildStarBridgeTheme(
  () {
    final tokens = FutureRestraintStyle.resolve(AppearanceMode.dark);
    // QualityPass ⑧: the in-game menu keeps its previous fonts.
    return tokens
        .copyWith(typography: tokens.typography.withClassicFamilies())
        .withReducedMotion(reduceMotion);
  }(),
  locale,
  interactionSuite: interactionSuite,
);

/// Stills application effects, not the tickers used by interaction/visible read
/// receipts. Freezing an entire surface would leave switches visually stale.
class MenuPresentation extends StatelessWidget {
  const MenuPresentation({
    super.key,
    required this.safeMode,
    this.textScalePercent = 100,
    this.reduceMotion = false,
    this.highContrast = false,
    this.tooltipDelayMilliseconds = 500,
    required this.child,
  });
  final bool safeMode;
  final int textScalePercent;
  final bool reduceMotion;
  final bool highContrast;
  final int tooltipDelayMilliseconds;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final interaction = resolveStarBridgeInteraction(context);
    final reduced = safeMode || reduceMotion || interaction.reduceMotion;
    final theme = buildMenuOverlayTheme(
      Localizations.localeOf(context),
      reduceMotion: reduced,
      interactionSuite: interaction.suite,
    );
    // D1056 甲: the new ThemeData must keep the menu theme installed above,
    // or everything below falls back to opaque grounds and a later theme
    // swap never arrives.
    final menuTheme = Theme.of(context).extension<MenuBridgeTheme>();
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(
        highContrast: highContrast || MediaQuery.highContrastOf(context),
        disableAnimations: reduced,
        textScaler: _MenuTextScaler(
          MediaQuery.textScalerOf(context),
          textScalePercent / 100,
        ),
      ),
      child: Theme(
        data: theme.copyWith(
          tooltipTheme: theme.tooltipTheme.copyWith(
            waitDuration: Duration(milliseconds: tooltipDelayMilliseconds),
          ),
          extensions: [...theme.extensions.values, ?menuTheme],
        ),
        child: StarBridgeInteractionRegion(child: child),
      ),
    );
  }
}

/// Compose with the platform scaler, including nonlinear accessibility scaling.
/// This changes Flutter text only, not panel geometry or native web content.
class _MenuTextScaler extends TextScaler {
  const _MenuTextScaler(this.platform, this.factor);
  final TextScaler platform;
  final double factor;
  @override
  double scale(double fontSize) => platform.scale(fontSize) * factor;
  @override
  double get textScaleFactor => scale(14) / 14;
  @override
  bool operator ==(Object other) =>
      other is _MenuTextScaler &&
      other.platform == platform &&
      other.factor == factor;
  @override
  int get hashCode => Object.hash(platform, factor);
}
