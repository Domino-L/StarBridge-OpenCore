import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Menu-local focus scope that consumes activation repeats before shortcuts.
/// A held opener must not activate the entry that receives the new focus.
class MenuKeyRepeatGuard extends StatefulWidget {
  const MenuKeyRepeatGuard({required this.child, super.key});

  final Widget child;

  @override
  State<MenuKeyRepeatGuard> createState() => _MenuKeyRepeatGuardState();
}

class _MenuKeyRepeatGuardState extends State<MenuKeyRepeatGuard> {
  final _scope = FocusScopeNode(debugLabel: 'StarBridge-menu-repeat-guard');
  late final _manager = FocusManager.instance;

  @override
  void initState() {
    super.initState();
    _manager.addEarlyKeyEventHandler(_handleKey);
  }

  KeyEventResult _handleKey(KeyEvent event) {
    // A bubbling Focus handler is too late for a child's CallbackShortcuts or
    // SuitePressable's ActivateIntent. Claim repeats before either can run,
    // only while focus belongs to this menu. Key down/up and other keys pass.
    if (mounted && _scope.hasFocus && event is KeyRepeatEvent) {
      final key = event.logicalKey;
      // Every key with a default ActivateIntent binding (Select and gamepad A
      // included), not only the keys the menu binds itself.
      if (key == LogicalKeyboardKey.enter ||
          key == LogicalKeyboardKey.space ||
          key == LogicalKeyboardKey.numpadEnter ||
          key == LogicalKeyboardKey.select ||
          key == LogicalKeyboardKey.gameButtonA) {
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _manager.removeEarlyKeyEventHandler(_handleKey);
    _scope.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FocusScope(node: _scope, child: widget.child);
}
