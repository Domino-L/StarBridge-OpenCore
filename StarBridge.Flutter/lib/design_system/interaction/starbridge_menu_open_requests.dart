import 'package:flutter/widgets.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

/// Asks a menu owned further down the tree to open, e.g. a right-click on a
/// whole card opening the avatar menu inside it (D945). The menu opens as if
/// its own anchor had been used with [source].
final class StarBridgeMenuOpenRequests extends ChangeNotifier {
  InteractionSource _source = InteractionSource.pointer;

  InteractionSource get source => _source;

  void open(InteractionSource source) {
    _source = source;
    notifyListeners();
  }
}

/// Keeps a menu's state listening to its widget's [StarBridgeMenuOpenRequests]
/// and opens the menu through [menuToggle] when asked.
mixin StarBridgeMenuOpenRequestsHost<T extends StatefulWidget> on State<T> {
  StarBridgeMenuOpenRequests? openRequestsOf(T widget);

  /// Set by the menu's builder to its own toggle.
  void Function(InteractionSource source)? menuToggle;

  void _openRequested() => menuToggle?.call(
    openRequestsOf(widget)?.source ?? InteractionSource.pointer,
  );

  @override
  void initState() {
    super.initState();
    openRequestsOf(widget)?.addListener(_openRequested);
  }

  @override
  void didUpdateWidget(T oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = openRequestsOf(oldWidget), now = openRequestsOf(widget);
    if (!identical(old, now)) {
      old?.removeListener(_openRequested);
      now?.addListener(_openRequested);
    }
  }

  @override
  void dispose() {
    openRequestsOf(widget)?.removeListener(_openRequested);
    super.dispose();
  }
}
