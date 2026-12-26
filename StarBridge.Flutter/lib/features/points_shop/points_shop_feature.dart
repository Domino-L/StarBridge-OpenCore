import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../app/feature_registry.dart';
import 'points_balance.dart';
import 'points_intro_store.dart';
import 'points_scope.dart';
import 'points_shop_controller.dart';
import 'points_shop_mine.dart';
import 'points_shop_page.dart';

FeatureDescriptor createPointsShopFeature(
  PointsShopController controller, {
  required PointsBalanceSource balance,
  required PointsShopFocus focus,
  required ValueListenable<bool> enabled,
  required PointsIntroStore intro,
  required PointsItemAction onUse,
  PointsItemAction? onWearNow,
  PointsVisorSwitch? visors,
  required VoidCallback onDispose,
}) {
  final slots = _ControllerSlotTotals(controller);
  return FeatureDescriptor(
    id: 'points-shop',
    route: pointsShopRoute,
    labelKey: 'navigation.pointsShop',
    descriptionKey: 'navigation.pointsShop.description',
    icon: StarBridgeIconSemantic.points,
    navigationRegion: NavigationRegion.shortcut,
    order: 90,
    buildDestination: (_) => PointsShopPage(
      controller: controller,
      onUse: onUse,
      onWearNow: onWearNow,
      visors: visors,
    ),
    appScopeBuilder: (child) => ValueListenableBuilder<bool>(
      valueListenable: enabled,
      child: child,
      builder: (_, available, child) => PointsScope(
        balance: balance,
        focus: focus,
        intro: intro,
        slots: slots,
        readMilestone: controller.readMilestone,
        readCatalog: controller.readCatalog,
        enabled: available,
        child: child!,
      ),
    ),
    onDispose: onDispose,
  );
}

final class _ControllerSlotTotals implements PointsSlotTotals {
  const _ControllerSlotTotals(this.controller);

  final PointsShopController controller;

  @override
  Listenable get changes => controller;

  @override
  int? totalOf(String itemId) => controller.slotTotal(itemId);

  @override
  void refresh() =>
      unawaited(controller.refreshOwned(includeSlotCatalog: true));
}
