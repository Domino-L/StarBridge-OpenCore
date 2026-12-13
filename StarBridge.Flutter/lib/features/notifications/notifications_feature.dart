import '../../app/feature_registry.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

final notificationsFeature = createNotificationsFeature();

FeatureDescriptor createNotificationsFeature({
  ValueListenable<int>? attentionCount,
}) => FeatureDescriptor(
  id: 'notifications',
  route: '/notifications',
  labelKey: 'navigation.notifications',
  descriptionKey: 'navigation.notifications.description',
  icon: StarBridgeIconSemantic.notifications,
  navigationRegion: NavigationRegion.topBar,
  order: 20,
  attentionCount: attentionCount,
  // 只开独立窗口：shell 拦截入口，这个主窗口空占位永远不会显示。
  buildDestination: (_) => const SizedBox.shrink(),
);
