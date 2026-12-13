import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../platform/window/native_viewport_visibility.dart';
import 'starbridge_menu_anchor.dart';

// A right-click inside nested regions opens only the innermost menu: the
// deepest listener receives the down event first and claims it (R1 P2-3).
// Keyed by the untransformed event, so no mutable global state is kept.
final _claimedRightClicks = Expando<bool>('StarBridgeContextRegion');

/// The right-click face of a row, card or message. Put it in the builder of
/// a `StarBridgeMenuAnchor(contextMenu: true)` (or the overlay's
/// `MenuNativePopup(contextMenu: true)`) and pass the builder's focus node and
/// toggle.
///
/// * A secondary click opens the menu at the pointer, or moves an open one.
///   A listener, not a gesture, so selectable text inside cannot swallow it.
/// * The wrapped content can take keyboard focus (Tab), so the context-menu
///   key and Shift+F10 reach the anchor's existing shortcuts. When [child]
///   already takes focus itself (an action row, a button), set
///   [childOwnsFocus] and give it [focusNode]: one Tab stop, and focus comes
///   back to the row after the menu closes.
/// * Its own left click, hover and Enter stay with [child].
/// * In nested regions only the innermost opens its menu.
class StarBridgeContextRegion extends StatelessWidget {
  const StarBridgeContextRegion({
    required this.focusNode,
    required this.toggle,
    required this.child,
    this.childOwnsFocus = false,
    super.key,
  });

  final FocusNode focusNode;
  final ValueChanged<InteractionSource> toggle;
  final Widget child;

  /// True when [child] attaches [focusNode] to its own focusable control, so
  /// no extra (invisible) Tab stop is added around it. Plain containers keep
  /// the default and get their single Tab stop from this region.
  final bool childOwnsFocus;

  @override
  Widget build(BuildContext context) {
    final listener = Listener(
      // The whole rectangle answers, including padding and gaps in a card,
      // and counts as inside the menu's tap region: a second right-click on
      // an empty part of the row moves the menu instead of closing it.
      behavior: HitTestBehavior.opaque,
      onPointerDown: (event) {
        // The secondary button of a mouse or a pen (R1 P3-6); the chat menu
        // never checked the device kind either.
        if (event.buttons & kSecondaryButton == 0) return;
        final original = event.original ?? event;
        if (_claimedRightClicks[original] == true) return;
        _claimedRightClicks[original] = true;
        final scope = StarBridgeContextMenuScope.maybeOf(context);
        if (scope == null) {
          toggle(InteractionSource.pointer);
        } else {
          scope.openAt(event.position);
        }
      },
      child: child,
    );
    return childOwnsFocus
        ? listener
        : Focus(focusNode: focusNode, child: listener);
  }
}

/// A right-click on [child] runs [onSecondary] and is claimed as the innermost
/// listener, so a surrounding context-menu region does not also open (D565:
/// an avatar's own menu inside a member row or a visitor header).
class StarBridgeContextClaim extends StatelessWidget {
  const StarBridgeContextClaim({
    required this.onSecondary,
    required this.child,
    super.key,
  });

  final VoidCallback onSecondary;
  final Widget child;

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (event) {
      if (event.buttons & kSecondaryButton == 0) return;
      final original = event.original ?? event;
      if (_claimedRightClicks[original] == true) return;
      _claimedRightClicks[original] = true;
      onSecondary();
    },
    child: child,
  );
}

/// Keeps a right-click on [child] away from the context-menu regions around
/// it: selectable text inside a card shows its own text menu there, and the
/// card's menu opens only on the rest of the card. Claims the event as the
/// innermost listener and closes the surrounding context menu if it is open,
/// so only the text menu shows; nothing else about [child] changes.
class StarBridgeContextPassThrough extends StatelessWidget {
  const StarBridgeContextPassThrough({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (event) {
      if (event.buttons & kSecondaryButton == 0) return;
      _claimedRightClicks[event.original ?? event] = true;
      context.visitAncestorElements((element) {
        final widget = element.widget;
        if (widget is! StarBridgeMenuAnchor || !widget.contextMenu) return true;
        dismissStarBridgeMenus(element);
        return false;
      });
    },
    child: child,
  );
}

/// A right-click menu around [child] for the main window: opens at the
/// pointer, from the context-menu key or Shift+F10, and closes when the
/// window stops being the active one. While open it holds the native viewport
/// lease, so native child views (the built-in browser) step aside (R1 P2-4). Inside the overlay engine use
/// `MenuNativePopup(contextMenu: true)` with a [StarBridgeContextRegion]
/// instead, so the popup keeps its native-viewport lease.
class StarBridgeContextMenu extends StatelessWidget {
  const StarBridgeContextMenu({
    required this.entries,
    required this.semanticLabel,
    required this.child,
    this.enabled = true,
    this.header,
    this.onOpen,
    this.onClose,
    this.mergeSemantics = true,
    this.focusableChild = false,
    super.key,
  });

  final List<StarBridgeMenuEntry> entries;

  /// true: the child reads as one node carrying the menu action (a card of
  /// plain text). false: a container node, so buttons inside the child stay
  /// their own reader nodes (rows with their own buttons).
  final bool mergeSemantics;

  /// true when [child] always holds a focusable control: the menu adds no Tab
  /// stop from the first frame, without [StarBridgeContextFocus]'s check a
  /// frame later (that late rebuild delays the child's entrance by a frame).
  final bool focusableChild;

  /// The screen-reader action name, e.g. "更多操作".
  final String semanticLabel;
  final Widget child;
  final bool enabled;
  final Widget? header;
  final VoidCallback? onOpen, onClose;

  @override
  Widget build(BuildContext context) => entries.isEmpty
      ? child
      : NativeViewportMenu(
          builder: (leaseOpen, leaseClose) => StarBridgeMenuAnchor(
            contextMenu: true,
            closeOnWindowDeactivate: true,
            mergeContextSemantics: mergeSemantics,
            enabled: enabled && entries.isNotEmpty,
            semanticLabel: semanticLabel,
            header: header,
            onOpen: () {
              leaseOpen();
              onOpen?.call();
            },
            onClose: () {
              leaseClose();
              onClose?.call();
            },
            entries: entries,
            builder: (context, controller, focus, toggle) =>
                StarBridgeContextRegion(
                  focusNode: focus,
                  toggle: toggle,
                  childOwnsFocus: true,
                  child: focusableChild
                      ? Focus(
                          focusNode: focus,
                          skipTraversal: true,
                          child: child,
                        )
                      : StarBridgeContextFocus(focusNode: focus, child: child),
                ),
          ),
        );
}

/// The context menu's own Tab stop, only when nothing inside [child] can take
/// focus: a row with its own buttons adds no extra stop and the menu key
/// works from those buttons (the shortcut bubbles up to the menu). The node
/// stays focusable for the menu itself.
class StarBridgeContextFocus extends StatefulWidget {
  const StarBridgeContextFocus({
    required this.focusNode,
    required this.child,
    super.key,
  });
  final FocusNode focusNode;
  final Widget child;
  @override
  State<StarBridgeContextFocus> createState() => _StarBridgeContextFocusState();
}

class _StarBridgeContextFocusState extends State<StarBridgeContextFocus> {
  bool _skip = false;

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final skip = widget.focusNode.traversalDescendants.isNotEmpty;
      if (skip != _skip) setState(() => _skip = skip);
    });
    return Focus(
      focusNode: widget.focusNode,
      skipTraversal: _skip,
      child: widget.child,
    );
  }
}
