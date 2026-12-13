import '../../app/feature_registry.dart';

import 'package:flutter/widgets.dart';
import 'package:flutter/foundation.dart';

import 'friends_module.dart';

final friendsFeature = createFriendsFeature();

FeatureDescriptor createFriendsFeature({
  bool messagesOnly = false,
  FriendsModule? module,
  ValueListenable<int>? attentionCount,
  void Function(String section)? openSection,
}) => FeatureDescriptor(
  id: messagesOnly ? 'messages' : 'friends',
  route: messagesOnly ? '/messages' : '/friends',
  labelKey: messagesOnly ? 'navigation.messages' : 'navigation.friends',
  descriptionKey: messagesOnly
      ? 'navigation.messages.description'
      : 'navigation.friends.description',
  icon: messagesOnly
      ? StarBridgeIconSemantic.messages
      : StarBridgeIconSemantic.friends,
  navigationRegion: NavigationRegion.topBar,
  order: messagesOnly ? 9 : 10,
  attentionCount: attentionCount,
  prefetch: module?.prefetch,
  openSection: openSection,
  // 只开独立窗口：shell 拦截入口，这个主窗口空占位永远不会显示。
  buildDestination: (_) => const SizedBox.shrink(),
);
