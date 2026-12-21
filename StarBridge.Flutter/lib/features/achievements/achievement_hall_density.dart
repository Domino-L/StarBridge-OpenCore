import 'package:flutter/widgets.dart';

import 'achievement_hall_scene_card.dart';

/// Card sizes by page width: small windows show more achievements per screen,
/// wide windows keep the large cards.
final class AchievementHallDensity {
  const AchievementHallDensity._({
    required this.minItem,
    required this.maxItem,
    required this.gap,
    required this.rail,
    required this.name,
    required this.meta,
    required this.tilePadding,
    required this.oneLineMeta,
  });

  static const compact = AchievementHallDensity._(
    minItem: 132,
    maxItem: 172,
    gap: 10,
    rail: AchievementHallSceneCard.width - 60,
    name: 15,
    meta: 12,
    tilePadding: 5,
    oneLineMeta: true,
  );
  static const medium = AchievementHallDensity._(
    minItem: 150,
    maxItem: 208,
    gap: 14,
    rail: AchievementHallSceneCard.width - 36,
    name: 17,
    meta: 13,
    tilePadding: 7,
    oneLineMeta: false,
  );
  static const wide = AchievementHallDensity._(
    minItem: 168,
    maxItem: 248,
    gap: 16,
    rail: AchievementHallSceneCard.width,
    name: 19,
    meta: 14,
    tilePadding: 9,
    oneLineMeta: false,
  );

  /// [width] is the page's own width, without the app's navigation. Below 900
  /// (no category rail: the menu overlay, very narrow windows) nothing shrinks.
  static AchievementHallDensity forWidth(double width) => width < 900
      ? wide
      : width < 1400
      ? compact
      : width < 1700
      ? medium
      : wide;

  static AchievementHallDensity of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<AchievementHallDensityScope>()
          ?.density ??
      wide;

  final double minItem, maxItem, gap, rail, name, meta, tilePadding;

  /// Date and rarity share a line.
  final bool oneLineMeta;
}

class AchievementHallDensityScope extends InheritedWidget {
  const AchievementHallDensityScope({
    required this.density,
    required super.child,
    super.key,
  });

  final AchievementHallDensity density;

  @override
  bool updateShouldNotify(AchievementHallDensityScope oldWidget) =>
      oldWidget.density != density;
}
