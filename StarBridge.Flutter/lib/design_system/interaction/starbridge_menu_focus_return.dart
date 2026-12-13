import 'package:flutter/widgets.dart';

/// Keyboard focus a right-click menu gives back when it closes. Such a menu
/// takes focus on its own node as it opens and keeps it there as it closes;
/// in a row whose own button had focus that node is invisible (it skips
/// traversal), so the focus ring vanished. The menu remembers the focus it
/// opened from and, once closed, gives it back if focus is still on its own
/// node (an entry that moved focus elsewhere keeps it there). Only
/// main-window right-click menus use this (contextMenu and
/// closeOnWindowDeactivate): ordinary menus' anchor is the button itself, and
/// the in-game overlay's popups keep their own handling (D112).
class StarBridgeMenuFocusReturn {
  FocusNode? _target;

  /// Before the menu takes focus: remember where it was, unless nothing
  /// specific (a scope) or the menu's own [anchor] had it.
  void remember(FocusNode anchor) {
    final focus = FocusManager.instance.primaryFocus;
    _target = focus == null || focus is FocusScopeNode || focus == anchor
        ? null
        : focus;
  }

  /// After the menu has closed: back to the remembered node, after the frame
  /// and only while focus is still on [anchor] and the node can take it.
  void giveBack(FocusNode anchor) {
    final target = _target;
    _target = null;
    if (target == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Apply focus changes still pending first: an entry chosen with Enter
      // that opened a dialog has asked to focus the dialog, and that request
      // must win over giving focus back behind it (R1 P1-1).
      FocusManager.instance.applyFocusChangesIfNeeded();
      if (anchor.hasPrimaryFocus &&
          target.context != null &&
          target.canRequestFocus) {
        target.requestFocus();
      }
    });
  }
}
