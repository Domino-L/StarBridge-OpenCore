import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_context_region.dart';
import '../../design_system/interaction/starbridge_menu_anchor.dart';
import '../../platform/window/native_viewport_visibility.dart';
import 'personal_profile_models.dart';
import 'personal_profile_visitor_actions.dart'
    show personalProfileCopyMenuEntries;

/// Which right-click entries a profile header offers (context menu batch 2,
/// profile). The page's host provides it: the client visitor page with the
/// same entries as its "⋯", the own page with the two copies. Without a
/// scope (the in-game menu overlay, plan 3.5) the header has no right-click.
class PersonalProfileHeaderMenu extends InheritedWidget {
  const PersonalProfileHeaderMenu({
    required this.entries,
    required super.child,
    this.changes,
    super.key,
  });

  /// Fires when the menu appears or goes (the visitor buttons mount or
  /// unmount). The entries themselves are taken again as the menu opens, so
  /// greyed and relation-dependent items show the state of that moment.
  final Listenable? changes;

  final List<StarBridgeMenuEntry> Function(
    BuildContext context,
    PersonalProfileProjection projection,
  )
  entries;

  static PersonalProfileHeaderMenu? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<PersonalProfileHeaderMenu>();

  @override
  bool updateShouldNotify(PersonalProfileHeaderMenu oldWidget) =>
      entries != oldWidget.entries || changes != oldWidget.changes;
}

/// The header's avatar and name block with the scope's right-click menu;
/// [child] unchanged without a scope or entries. The block holds the avatar
/// menu button: it stays its own reader node.
Widget personalProfileHeaderMenu(
  BuildContext context,
  PersonalProfileProjection projection,
  Widget child,
) {
  final scope = PersonalProfileHeaderMenu.maybeOf(context);
  if (scope == null) return child;
  Widget menu(BuildContext context) =>
      _HeaderMenu(scope: scope, projection: projection, child: child);
  final changes = scope.changes;
  return changes == null
      ? menu(context)
      : ListenableBuilder(
          listenable: changes,
          builder: (context, _) => menu(context),
        );
}

/// The own page's entries: 复制呼号 / 复制 @handle, the visitor "⋯" menu's
/// own copy entries (profile line), nothing else applies to oneself.
List<StarBridgeMenuEntry> personalProfileCopyEntries(
  BuildContext context,
  PersonalProfileProjection projection,
) => personalProfileCopyMenuEntries(
  context,
  callsign: projection.callSign,
  gameHandle: projection.gameHandle,
);

/// Takes the entries when built (whether there is a menu at all) and again
/// as the menu opens (what it offers right now).
class _HeaderMenu extends StatefulWidget {
  const _HeaderMenu({
    required this.scope,
    required this.projection,
    required this.child,
  });

  final PersonalProfileHeaderMenu scope;
  final PersonalProfileProjection projection;
  final Widget child;

  @override
  State<_HeaderMenu> createState() => _HeaderMenuState();
}

class _HeaderMenuState extends State<_HeaderMenu> {
  // Never taken during a build: the visitor actions may be mid-remount (a
  // header changing layout) and their old state already deactivated. Taken
  // after the frame, and again as the menu opens.
  List<StarBridgeMenuEntry> _entries = const [];

  // Keyboard focus before the menu opened, given back
  // when it closes so the focus ring does not vanish (R1 P2-1).
  FocusNode? _anchor, _returnTo;

  void _remember() {
    final focus = FocusManager.instance.primaryFocus;
    _returnTo = focus == null || focus is FocusScopeNode || focus == _anchor
        ? null
        : focus;
  }

  void _giveBack() {
    final back = _returnTo;
    _returnTo = null;
    if (back == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Pending focus changes first: an entry chosen with Enter that opened a
      // dialog has asked to focus it, and that must win (focus R1 P1-1).
      FocusManager.instance.applyFocusChangesIfNeeded();
      // Only when focus is still on the menu's own (invisible) node.
      if (mounted &&
          (_anchor?.hasPrimaryFocus ?? false) &&
          back.context != null &&
          back.canRequestFocus) {
        back.requestFocus();
      }
    });
  }

  List<StarBridgeMenuEntry> _take() =>
      widget.scope.entries(context, widget.projection);

  void _takeAfterFrame() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    final next = _take();
    if (next.isEmpty != _entries.isEmpty || next.isNotEmpty) {
      setState(() => _entries = next);
    }
  });

  @override
  void initState() {
    super.initState();
    _takeAfterFrame();
  }

  @override
  void didUpdateWidget(_HeaderMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    _takeAfterFrame();
  }

  // Built on the anchor and a region directly, so it compiles on any base of
  // the shared menu. The tree is the same with or without entries (no menu
  // only disables it), so the avatar block is never remounted. The block's
  // header owns the context-menu stop; its portrait is display-only.
  @override
  Widget build(BuildContext context) => NativeViewportMenu(
    key: const Key('profile-header-menu'),
    builder: (leaseOpen, leaseClose) => StarBridgeMenuAnchor(
      contextMenu: true,
      closeOnWindowDeactivate: true,
      enabled: _entries.isNotEmpty,
      // Keep the header's other actions as separate reader nodes.
      mergeContextSemantics: false,
      semanticLabel: AppStrings.of(context)
          .text('profile.visitor.actions.more'),
      entries: _entries,
      onOpen: () {
        leaseOpen();
        _remember();
        if (mounted) setState(() => _entries = _take());
      },
      onClose: () {
        leaseClose();
        _giveBack();
      },
      builder: (context, controller, focus, toggle) {
        _anchor = focus;
        return StarBridgeContextRegion(
          focusNode: focus,
          toggle: toggle,
          childOwnsFocus: true,
          child: Focus(
            focusNode: focus,
            skipTraversal: _entries.isEmpty,
            child: widget.child,
          ),
        );
      },
    ),
  );
}
