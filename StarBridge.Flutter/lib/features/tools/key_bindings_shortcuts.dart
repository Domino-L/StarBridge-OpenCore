import 'dart:async';

import 'package:flutter/widgets.dart';

/// StarBridge's own shortcuts for the key bindings page: read when the page opens
/// and again whenever [changed] fires (the rally keys are settings, D74), so a page
/// left open shows the keys the player just saved.
mixin KeyBindingsShortcuts<T extends StatefulWidget> on State<T> {
  Set<String> shortcuts = const {};
  Future<Set<String>> Function()? _read;
  Listenable? _changed;
  int _generation = 0;

  void watchShortcuts(
    Future<Set<String>> Function()? read,
    Listenable? changed,
  ) {
    _changed?.removeListener(_refresh);
    _read = read;
    _changed = changed?..addListener(_refresh);
    _refresh();
  }

  void _refresh() => unawaited(_readNow());

  Future<void> _readNow() async {
    final generation = ++_generation;
    try {
      final read = await _read?.call();
      if (mounted && read != null && generation == _generation) {
        setState(() => shortcuts = read);
      }
    } on Object {
      // The line is a convenience; the keys do not depend on it.
    }
  }

  @override
  void dispose() {
    _changed?.removeListener(_refresh);
    super.dispose();
  }
}
