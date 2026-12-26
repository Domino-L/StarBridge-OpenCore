import 'package:flutter/material.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../interaction/starbridge_interaction_theme.dart';
import '../style_registry.dart';
import '../theme/theme_builder.dart';
import '../tokens/color_tokens.dart';
import '../tokens/starbridge_tokens.dart';
import 'appearance_scope.dart';

/// A page that always paints a dark ground, whatever appearance the user
/// picked: everything in it takes the dark colours, so its words stay
/// readable. In the dark appearance nothing changes. The same layers are
/// always there, so switching the appearance keeps the page's state.
///
/// Dialogs opened from inside follow: Flutter's own through
/// [InheritedTheme.capture], the client's through [carry].
class DarkSurface extends StatefulWidget {
  const DarkSurface({required this.child, super.key});

  final Widget child;

  /// Gives a route opened from [opener] the dark colours of the page around
  /// it. Elsewhere the builder is returned as it is.
  static WidgetBuilder carry(BuildContext opener, WidgetBuilder builder) {
    final data = opener
        .getInheritedWidgetOfExactType<_DarkSurfaceScope>()
        ?.data;
    if (data == null) return builder;
    return (_) => _DarkSurfaceLayers(
      data: data,
      child: Builder(builder: builder),
    );
  }

  @override
  State<DarkSurface> createState() => _DarkSurfaceState();
}

class _DarkSurfaceState extends State<DarkSurface> {
  /// Null in the dark appearance: the colours around are right already.
  ThemeData? _dark;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tokens = context.tokens;
    if (tokens.isDark) {
      _dark = null;
      return;
    }
    final interaction = resolveStarBridgeInteraction(context);
    final own = Theme.of(context).extension<StarBridgeInteractionTheme>();
    // What this user would see in the dark appearance, festivals included.
    final dark = buildStarBridgeTheme(
      AppearanceScope.of(context)
          .tokensFor(
            StyleRegistry().resolve(tokens.styleId, AppearanceMode.dark).tokens,
          )
          .withReducedMotion(interaction.reduceMotion),
      Localizations.localeOf(context),
      interactionSuite: interaction.suite,
    );
    _dark = own == null
        ? dark
        : dark.copyWith(
            extensions: [
              ...dark.extensions.values.where(
                (extension) => extension is! StarBridgeInteractionTheme,
              ),
              own,
            ],
          );
  }

  @override
  Widget build(BuildContext context) =>
      _DarkSurfaceLayers(data: _dark, child: widget.child);
}

class _DarkSurfaceLayers extends StatelessWidget {
  const _DarkSurfaceLayers({required this.data, required this.child});

  final ThemeData? data;
  final Widget child;

  @override
  Widget build(BuildContext context) => Theme(
    data: data ?? Theme.of(context),
    child: _DarkSurfaceScope(
      data: data,
      child: Builder(
        builder: (context) => InteractionScope(
          data: data == null
              ? InteractionScope.maybeOf(context) ??
                    resolveStarBridgeInteraction(context)
              : resolveStarBridgeInteraction(context),
          // Words without a colour of their own take it from the nearest
          // Material, which lies outside and is light.
          child: DefaultTextStyle.merge(
            style: data?.textTheme.bodyMedium,
            child: child,
          ),
        ),
      ),
    ),
  );
}

class _DarkSurfaceScope extends InheritedTheme {
  const _DarkSurfaceScope({required this.data, required super.child});

  final ThemeData? data;

  @override
  Widget wrap(BuildContext context, Widget child) =>
      _DarkSurfaceScope(data: data, child: child);

  @override
  bool updateShouldNotify(_DarkSurfaceScope oldWidget) =>
      oldWidget.data != data;
}
