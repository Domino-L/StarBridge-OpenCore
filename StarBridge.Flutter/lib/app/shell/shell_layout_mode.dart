import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/tokens/geometry_tokens.dart';
import 'navigation_sidebar_preference.dart';

enum ShellLayoutMode {
  wide,
  compact,
  iconOnly;

  double navigationWidth(DensityTokens density) => switch (this) {
    ShellLayoutMode.wide => density.navigationWide,
    // Open is 224 px at every window width; compact changes the brand only.
    ShellLayoutMode.compact => density.navigationWide,
    ShellLayoutMode.iconOnly => density.navigationIconOnly,
  };
}

abstract final class ShellLayoutResolver {
  static const double wideMinimumWidth = 1260;
  static const double compactMinimumWidth = 1040;

  /// [collapsed] is the user's own choice; a narrow window collapses anyway.
  static ShellLayoutMode resolve(double width, {bool collapsed = false}) {
    if (collapsed || width < compactMinimumWidth) {
      return ShellLayoutMode.iconOnly;
    }
    if (width >= wideMinimumWidth) {
      return ShellLayoutMode.wide;
    }
    return ShellLayoutMode.compact;
  }
}

/// What the sidebar's bottom controls show and do.
@immutable
final class NavigationCollapseState {
  const NavigationCollapseState({
    required this.collapsed,
    required this.narrow,
    required this.onToggle,
    this.hoverPeek = false,
    this.hoverExpanded = false,
    this.openMode = ShellLayoutMode.wide,
    this.onTopBarPointerInside,
    this.onPointerInside,
    this.onFocusInside,
  });

  /// Effective rail state, including a narrow window. Remains true in a peek.
  final bool collapsed;

  /// A narrow window forces the rail without changing the saved preference.
  final bool narrow;

  final bool hoverPeek;

  /// Open for now because the pointer is on the collapsed sidebar.
  final bool hoverExpanded;

  /// How the sidebar looks when open at this window width.
  final ShellLayoutMode openMode;
  final VoidCallback onToggle;

  /// Brand area occupancy holds an existing peek, but never starts one.
  final ValueChanged<bool>? onTopBarPointerInside;
  final ValueChanged<bool>? onPointerInside;

  final ValueChanged<bool>? onFocusInside;
}

class NavigationCollapseScope extends InheritedWidget {
  const NavigationCollapseScope({
    required this.state,
    required super.child,
    super.key,
  });

  final NavigationCollapseState state;

  static NavigationCollapseState? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<NavigationCollapseScope>()
      ?.state;

  @override
  bool updateShouldNotify(NavigationCollapseScope oldWidget) =>
      state.collapsed != oldWidget.state.collapsed ||
      state.narrow != oldWidget.state.narrow ||
      state.hoverPeek != oldWidget.state.hoverPeek ||
      state.hoverExpanded != oldWidget.state.hoverExpanded ||
      state.openMode != oldWidget.state.openMode;
}

/// Resolves the shell's layout from the window width and the user's collapse
/// choice, and hands the sidebar controls their state. The builder's mode is
/// the room the page leaves for the sidebar; a hover-opened sidebar floats
/// over the page instead of taking more.
class ShellNavigationLayout extends StatefulWidget {
  const ShellNavigationLayout({required this.builder, super.key});

  final Widget Function(BuildContext context, ShellLayoutMode mode) builder;

  @override
  State<ShellNavigationLayout> createState() => _ShellNavigationLayoutState();
}

class _ShellNavigationLayoutState extends State<ShellNavigationLayout> {
  NavigationSidebarPreference? _preference;
  var _collapsed = false;
  var _hoverPeek = false;
  var _narrow = false;
  // The last width the window really had; see build.
  double? _width;
  var _topBarPointerInside = false;
  var _hover = false;
  // After a manual collapse the pointer has to leave before hover opens it.
  var _hold = false;
  var _focusInside = false;
  var _keyboardFocusInside = false;
  var _pendingPointerExit = false;
  var _panePointerInside = false;
  Timer? _pointerExitTimer;
  Timer? _hoverOpenTimer;

  /// The pointer rests this long before the collapsed sidebar opens, so
  /// passing the window edge does not flick it open.
  static const hoverRest = Duration(milliseconds: 200);
  ShellLayoutMode? _pageMode;
  Builder? _pageBuilder;

  @override
  void initState() {
    super.initState();
    KeyboardModality.retain();
    KeyboardModality.listenable.addListener(_onKeyboardModalityChanged);
    FocusManager.instance.addListener(_onPrimaryFocusChanged);
  }

  @override
  void dispose() {
    _pointerExitTimer?.cancel();
    _hoverOpenTimer?.cancel();
    _preference?.hoverPeek.removeListener(_onHoverPeekChanged);
    FocusManager.instance.removeListener(_onPrimaryFocusChanged);
    KeyboardModality.listenable.removeListener(_onKeyboardModalityChanged);
    KeyboardModality.release();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_preference != null) return;

    final preference =
        NavigationSidebarPreferenceScope.maybeOf(context) ??
        NavigationSidebarPreference(NavigationSidebarPreference.deviceFile());
    _preference = preference;
    final saved = preference.loadSync();
    _hoverPeek = preference.hoverPeek.value;
    preference.hoverPeek.addListener(_onHoverPeekChanged);
    if (saved == null) return;
    _collapsed = saved.collapsed;
  }

  @override
  void didUpdateWidget(covariant ShellNavigationLayout oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.builder != widget.builder) _pageBuilder = null;
  }

  void _save() {
    unawaited(
      _preference!.save(
        NavigationSidebarSaved(collapsed: _collapsed, hoverPeek: _hoverPeek),
      ),
    );
  }

  void _toggle() {
    if (_narrow) return;
    _hoverOpenTimer?.cancel();
    _hoverOpenTimer = null;
    _pointerExitTimer?.cancel();
    _pendingPointerExit = false;
    setState(() {
      _collapsed = _hover ? true : !_collapsed;
      _hover = false;
      _hold = _collapsed && _panePointerInside;
    });
    _save();
  }

  void _onHoverPeekChanged() {
    _hoverOpenTimer?.cancel();
    _hoverOpenTimer = null;
    setState(() {
      _hoverPeek = _preference!.hoverPeek.value;
      if (!_hoverPeek) _hover = false;
    });
    _pointer();
  }

  void _dismissPeek() {
    _hoverOpenTimer?.cancel();
    _hoverOpenTimer = null;
    _pointerExitTimer?.cancel();
    _pendingPointerExit = false;
    setState(() {
      _hover = false;
      _hold = true;
    });
  }

  void _pointer() {
    _pointerExitTimer?.cancel();
    final inside = _panePointerInside;
    if (inside || _topBarPointerInside) {
      _pendingPointerExit = false;
      final canOpen = (_collapsed || _narrow) && _hoverPeek && !_hold;
      if (!inside || !canOpen || _hover) {
        _hoverOpenTimer?.cancel();
        _hoverOpenTimer = null;
        return;
      }
      _hoverOpenTimer ??= Timer(hoverRest, () {
        _hoverOpenTimer = null;
        if (!mounted || !_panePointerInside) return;
        if ((_collapsed || _narrow) && _hoverPeek && !_hold) {
          setState(() => _hover = true);
        }
      });
      return;
    }
    _hoverOpenTimer?.cancel();
    _hoverOpenTimer = null;
    _hold = false;
    // One grace period for the pane and top bar brand area.
    _pointerExitTimer = Timer(
      const Duration(milliseconds: 300),
      _checkPointerExit,
    );
  }

  void _checkPointerExit() {
    if (_focusInside &&
        _keyboardFocusInside &&
        KeyboardModality.listenable.value) {
      _pendingPointerExit = true;
      return;
    }
    _finishPointerExit();
  }

  static final _navigationKeys = {
    LogicalKeyboardKey.tab,
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
  };

  /// Focus moved because Tab or an arrow key is down, not because of a
  /// click, a restore or a plain key press.
  static bool get _movedByKeyboard => HardwareKeyboard
      .instance
      .logicalKeysPressed
      .any(_navigationKeys.contains);

  void _focus(bool inside) {
    _focusInside = inside;
    _keyboardFocusInside = inside && _movedByKeyboard;
    if (!inside && _pendingPointerExit) _finishPointerExit();
  }

  void _onPrimaryFocusChanged() {
    if (_focusInside) _keyboardFocusInside = _movedByKeyboard;
  }

  void _onKeyboardModalityChanged() {
    if (KeyboardModality.listenable.value) return;
    // A pointer press ends keyboard navigation.
    _keyboardFocusInside = false;
    if (_pendingPointerExit) _finishPointerExit();
  }

  void _finishPointerExit() {
    _pointerExitTimer?.cancel();
    _pendingPointerExit = false;
    if (!_hover) return;
    setState(() => _hover = false);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      // A minimised window lays out at 0 px on Windows. Keep the width it
      // had, so restoring does not fold the sidebar and play it open again.
      if (constraints.maxWidth > 0 || _width == null) {
        _width = constraints.maxWidth;
      }
      final width = _width!;
      final resolved = ShellLayoutResolver.resolve(width);
      final narrow = resolved == ShellLayoutMode.iconOnly;
      if (_narrow != narrow) {
        _hover = false;
        _hoverOpenTimer?.cancel();
        _hoverOpenTimer = null;
        _pointerExitTimer?.cancel();
        _pendingPointerExit = false;
      }
      _narrow = narrow;
      final openMode = narrow ? ShellLayoutMode.compact : resolved;
      final pageMode = ShellLayoutResolver.resolve(
        width,
        collapsed: _collapsed,
      );
      if (_pageMode != pageMode) {
        _pageMode = pageMode;
        _pageBuilder = null;
      }
      return NavigationSidebarPreferenceScope(
        preference: _preference!,
        child: NavigationCollapseScope(
          state: NavigationCollapseState(
            collapsed: _collapsed || narrow,
            narrow: narrow,
            hoverPeek: _hoverPeek,
            hoverExpanded: _hover,
            openMode: openMode,
            onToggle: _toggle,
            onTopBarPointerInside: (inside) {
              _topBarPointerInside = inside;
              _pointer();
            },
            onPointerInside: (inside) {
              _panePointerInside = inside;
              _pointer();
            },
            onFocusInside: _focus,
          ),
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(
                LogicalKeyboardKey.backslash,
                control: true,
              ): _toggle,
            },
            child: Focus(
              canRequestFocus: false,
              skipTraversal: true,
              // Esc closes a peek wherever focus is, a text field included;
              // with no peek it goes on to whoever else wants it.
              onKeyEvent: (_, event) {
                if (event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.escape &&
                    _hover) {
                  _dismissPeek();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: _pageBuilder ??= Builder(
                builder: (context) => widget.builder(context, pageMode),
              ),
            ),
          ),
        ),
      );
    },
  );
}
