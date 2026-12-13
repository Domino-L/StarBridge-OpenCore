import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart'
    show InteractionSource;

import '../../design_system/interaction/starbridge_activation_origin.dart';

import '../feature_registry.dart';

enum NavigationInteraction { pointer, keyboard }

NavigationInteraction get currentNavigationInteraction =>
    currentStarBridgeActivationSource == InteractionSource.keyboard
    ? NavigationInteraction.keyboard
    : NavigationInteraction.pointer;

final class ShellNavigationController extends ChangeNotifier {
  ShellNavigationController({required FeatureDescriptor initial})
    : _selected = initial;

  FeatureDescriptor _selected;
  NavigationInteraction _lastInteraction = NavigationInteraction.keyboard;

  int _revision = 0;
  int get revision => _revision;
  FeatureDescriptor get selected => _selected;
  NavigationInteraction get lastInteraction => _lastInteraction;

  /// Presentation metadata for an interaction within the current destination.
  /// The shell rebuilds its own controls; this does not select/enter a page.
  void recordInteraction(NavigationInteraction interaction) {
    _lastInteraction = interaction;
  }

  VoidCallback? prepareExplicitOpen(
    FeatureDescriptor destination,
    bool Function() mounted,
  ) {
    final open = destination.prepareExplicitOpen?.call();
    if (open == null) return null;
    return () {
      final selectedRevision = _revision;
      unawaited(open(() => mounted() && _revision == selectedRevision));
    };
  }

  void select(
    FeatureDescriptor descriptor, {
    NavigationInteraction interaction = NavigationInteraction.pointer,
  }) {
    if (_selected == descriptor) {
      return;
    }
    _selected = descriptor;
    _revision++;
    _lastInteraction = interaction;
    notifyListeners();
  }
}
