import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../app/preferences/device_preference_file.dart';
import 'personal_profile_module.dart';

/// One device preference shared by the editor and privacy settings.
final class ProfileAutoZone extends ChangeNotifier {
  ProfileAutoZone({
    required this.localZone,
    required this.synchronize,
    this.store,
  });

  final DevicePreferenceFile? store;
  final Future<String> Function() localZone;
  // True for inherited, false for current/confirmed, null for unavailable.
  final Future<bool?> Function(int, String, bool Function()) synchronize;
  bool _enabled = true, _inherited = false, _editing = false;
  bool _ready = false, _closed = false, _saving = false;
  bool _pending = false;
  int? _generation;
  int _epoch = 0;
  String? _confirmedZone;

  bool get enabled => _enabled;
  bool get inherited => _inherited;
  ValueChanged<bool>? get onChanged =>
      !_ready || _saving || inherited ? null : setEnabled;

  Future<void> initialize() async {
    try {
      final value = await store?.read();
      if (_closed) return;
      _enabled = value == null || value == 'true';
    } on Object {
      // An unreadable preference must not override a previous opt-out.
      if (_closed) return;
      _enabled = false;
    }
    _ready = true;
    notifyListeners();
    await refresh();
  }

  void accountChanged(int? generation) {
    if (_generation == generation) return;
    _generation = generation;
    _epoch++;
    _pending = false;
    _confirmedZone = null;
    _setInherited(false);
    unawaited(refresh());
  }

  void scheduleChanged(ProfileScheduleState state) {
    final closedEditor = _editing && !state.editing;
    if (_editing != state.editing) _epoch++;
    _editing = state.editing;
    final wasInherited = inherited;
    if (state.inherited case final value?) _setInherited(value);
    if ((wasInherited && !inherited) || (closedEditor && _pending)) {
      unawaited(refresh());
    }
  }

  void _setInherited(bool value) {
    if (_inherited == value) return;
    _inherited = value;
    _epoch++;
    _confirmedZone = null;
    _pending = false;
    notifyListeners();
  }

  Future<void> setEnabled(bool value) async {
    if (_closed || onChanged == null || enabled == value) return;
    _epoch++;
    _confirmedZone = null;
    _pending = false;
    _saving = true;
    _enabled = value;
    notifyListeners();
    try {
      await store?.write(value.toString());
    } on Object {
      _enabled = !value;
    }
    if (_closed) return;
    _saving = false;
    notifyListeners();
    if (_enabled && value) await refresh();
  }

  /// Sign-in, resume, enabling and releasing the editor are the only triggers.
  /// A failed attempt leaves the next foreground entry free to retry.
  Future<void> refresh() async {
    final generation = _generation;
    if (_closed ||
        !_ready ||
        generation == null ||
        !enabled ||
        inherited ||
        _saving) {
      return;
    }
    // Closing an unrelated editor must not start another profile read. Only
    // resume a trigger that arrived or was interrupted during the draft.
    _pending = true;
    if (_editing) return;
    final epoch = ++_epoch;
    bool current() => !_closed && _epoch == epoch;
    try {
      final zone = await localZone();
      if (!current() || zone.isEmpty || zone == _confirmedZone) return;
      _confirmedZone = null;
      final result = await synchronize(generation, zone, current);
      if (!current() || result == null) return;
      if (result) {
        _setInherited(true);
      } else {
        _confirmedZone = zone;
      }
    } on Object {
      // No background retries or error UI.
    } finally {
      if (current()) _pending = false;
    }
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}

class ProfileAutoZoneScope extends InheritedNotifier<ProfileAutoZone> {
  const ProfileAutoZoneScope({
    required super.notifier,
    required super.child,
    super.key,
  });

  static ProfileAutoZone? of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ProfileAutoZoneScope>()
      ?.notifier;
}
