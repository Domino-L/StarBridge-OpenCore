import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_context_region.dart';
import '../../design_system/interaction/starbridge_menu_anchor.dart';
import '../../platform/window/native_viewport_visibility.dart';

/// Right-click menu of a notification card (context menu batch 3): the
/// card's own actions, then 复制内容. An action the card does not offer now
/// (a lapsed item, no related page) is left out; nothing is destructive.
List<StarBridgeMenuEntry> notificationCardMenu({
  required String Function(String cn, String tw, String en) t,
  required String title,
  required String body,
  VoidCallback? openDestination,
  VoidCallback? openSafety,
  String? destinationDisabledReason,
}) {
  final content = [
    title.trim(),
    body.trim(),
  ].where((part) => part.isNotEmpty).join('\n');
  return [
    if (destinationDisabledReason != null)
      StarBridgeMenuEntry(
        id: 'destination',
        label: t('前往相关页面', '前往相關頁面', 'Open related page'),
        controlKey: const ValueKey('notification-menu-destination'),
        disabledReason: destinationDisabledReason,
        child: Text(t('前往相关页面', '前往相關頁面', 'Open related page')),
      )
    else if (openDestination != null)
      _entry(
        'destination',
        t('前往相关页面', '前往相關頁面', 'Open related page'),
        openDestination,
      ),
    if (openSafety != null)
      _entry(
        'safety',
        t('查看账号状态', '查看帳號狀態', 'View account status'),
        openSafety,
      ),
    if (content.isNotEmpty)
      _entry(
        'copy',
        t('复制内容', '複製內容', 'Copy text'),
        () => unawaited(Clipboard.setData(ClipboardData(text: content))),
        group: 'copy',
      ),
  ];
}

StarBridgeMenuEntry _entry(
  String id,
  String label,
  VoidCallback run, {
  Object? group,
}) => StarBridgeMenuEntry(
  id: id,
  label: label,
  controlKey: ValueKey('notification-menu-$id'),
  group: group,
  child: Text(label),
  onActivate: (source) =>
      unawaited(runStarBridgeActivation<void>(source, () async => run())),
);

/// A notification card with its right-click menu. The card's buttons stay
/// their own reader nodes; the card adds a Tab stop only when it has no
/// button, so the menu key always has somewhere to start (known up front: no
/// late rebuild). Selectable text inside keeps its own text menu
/// ([StarBridgeContextPassThrough]).
class NotificationCardMenu extends StatelessWidget {
  const NotificationCardMenu({
    required this.entries,
    required this.semanticLabel,
    required this.hasButtons,
    required this.child,
    super.key,
  });

  final List<StarBridgeMenuEntry> entries;
  final String semanticLabel;
  final bool hasButtons;
  final Widget child;

  @override
  Widget build(BuildContext context) => entries.isEmpty
      ? child
      : NativeViewportMenu(
          builder: (leaseOpen, leaseClose) => StarBridgeMenuAnchor(
            contextMenu: true,
            closeOnWindowDeactivate: true,
            mergeContextSemantics: false,
            semanticLabel: semanticLabel,
            onOpen: leaseOpen,
            onClose: leaseClose,
            entries: entries,
            builder: (context, controller, focus, toggle) =>
                StarBridgeContextRegion(
                  focusNode: focus,
                  toggle: toggle,
                  childOwnsFocus: true,
                  child: Focus(
                    focusNode: focus,
                    skipTraversal: hasButtons,
                    child: child,
                  ),
                ),
          ),
        );
}
