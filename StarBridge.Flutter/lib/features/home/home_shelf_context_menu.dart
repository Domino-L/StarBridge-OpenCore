import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_context_region.dart';
import '../../design_system/interaction/starbridge_menu_anchor.dart';
import '../../platform/window/native_viewport_visibility.dart';
import 'home_shelf_section.dart' show HomeShelfAction;

class HomeShelfCardMenu extends StatelessWidget {
  const HomeShelfCardMenu({
    required this.id,
    required this.onLeft,
    required this.onRight,
    required this.child,
    super.key,
  });

  final String id;
  final VoidCallback? onLeft, onRight;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    StarBridgeMenuEntry entry(String direction, VoidCallback? move) {
      final label = strings.text('home.card.$direction');
      return StarBridgeMenuEntry(
        id: direction,
        label: label,
        controlKey: ValueKey('home-card-menu-$id-$direction'),
        group: 'move',
        child: Text(label),
        onActivate: move == null
            ? null
            : (source) => unawaited(
                runStarBridgeActivation<void>(source, () async => move()),
              ),
      );
    }

    // The shared anchor owns the context region's focus. Keep the card's
    // own buttons separate for keyboard and screen-reader navigation.
    return StarBridgeContextMenu(
      semanticLabel: strings.text('home.card.menu'),
      mergeSemantics: false,
      entries: [entry('left', onLeft), entry('right', onRight)],
      child: child,
    );
  }
}

/// Right-click on a home row's title line (context menu batch 3): the same
/// 上移一排 / 下移一排 / 隐藏这一排 as its "⋯", with the same availability
/// (unavailable ones greyed) and the same handler. 隐藏 is undoable, so it is
/// neither red nor confirmed (D113); the row list offers 撤销 afterwards.
class HomeShelfTitleMenu extends StatelessWidget {
  const HomeShelfTitleMenu({
    required this.id,
    required this.canMoveUp,
    required this.canMoveDown,
    required this.canHide,
    required this.onArrange,
    required this.child,
    super.key,
  });

  final String id;
  final bool canMoveUp, canMoveDown, canHide;
  final ValueChanged<HomeShelfAction> onArrange;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    StarBridgeMenuEntry entry(HomeShelfAction action, bool enabled) {
      final label = strings.text('home.shelf.${action.name}');
      return StarBridgeMenuEntry(
        id: action.name,
        label: label,
        controlKey: ValueKey('home-shelf-menu-$id-${action.name}'),
        group: action == HomeShelfAction.hide ? 'hide' : 'move',
        child: Text(label),
        onActivate: enabled
            ? (source) => unawaited(
                runStarBridgeActivation<void>(
                  source,
                  () async => onArrange(action),
                ),
              )
            : null,
      );
    }

    final entries = [
      entry(HomeShelfAction.up, canMoveUp),
      entry(HomeShelfAction.down, canMoveDown),
      entry(HomeShelfAction.hide, canHide),
    ];
    return NativeViewportMenu(
      builder: (leaseOpen, leaseClose) => StarBridgeMenuAnchor(
        contextMenu: true,
        closeOnWindowDeactivate: true,
        // The title line holds the "⋯" button: it stays its own reader node.
        mergeContextSemantics: false,
        semanticLabel: strings.text('home.shelf.menu'),
        onOpen: leaseOpen,
        onClose: leaseClose,
        entries: entries,
        builder: (context, controller, focus, toggle) =>
            StarBridgeContextRegion(
              focusNode: focus,
              toggle: toggle,
              childOwnsFocus: true,
              // The "⋯" always takes focus: no extra Tab stop for the line.
              child: Focus(focusNode: focus, skipTraversal: true, child: child),
            ),
      ),
    );
  }
}
