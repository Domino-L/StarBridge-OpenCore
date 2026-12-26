import 'package:flutter/foundation.dart';

enum RelayService {
  friends,
  organizations,
  officialFleet,
  presence,
  notifications,
  shipImages,
  account;

  bool get blocked => relayServices.mode(this) != ServiceMode.normal;

  /// The server said this service moved to the new version.
  bool get migrated => relayServices.migrated(this);
}

enum ServiceMode { normal, paused, retired }

// Device-level state, one instance per Flutter engine. Only the primary
// engine consumes host snapshots. Auxiliary engines receive display data.
final relayServices = RelayServices();

class RelayServices extends ChangeNotifier {
  Map<RelayService, ServiceMode> _modes = const {};
  Set<RelayService> _migrated = const {};
  RelayService? _probing;
  bool migrated(RelayService service) => _migrated.contains(service);

  /// A moved service is gated exactly like a retired one, so timers and
  /// buttons everywhere stay quiet.
  ServiceMode mode(RelayService service) =>
      _migrated.contains(service) && _probing != service
      ? ServiceMode.retired
      : _modes[service] ?? ServiceMode.normal;

  /// Starts the one read of a manual retry past the gate. The Host lets a
  /// single request through and reports the service again once it answers.
  void probe(RelayService service, void Function() read) {
    _probing = service;
    try {
      read();
    } finally {
      _probing = null;
    }
  }

  /// Progress of 「去更新」: [noteChecking], [noteOpened] or the state of a
  /// finished check without an update; null before the first press.
  static const noteChecking = 'checking', noteOpened = 'opened';
  String? _updateNote;
  String? get updateNote => _updateNote;
  VoidCallback? _checkUpdate;

  /// Works without a known offer, unlike [update].
  VoidCallback? get checkUpdate => _checkUpdate;

  /// What an update button in another window asks the main window for.
  VoidCallback? get requested => _migrated.isEmpty ? _update : _checkUpdate;
  VoidCallback? _update;
  VoidCallback? get update => _update;
  Map<String, Object?> get packet => {
    'serviceModes': {for (final s in RelayService.values) s.name: mode(s).name},
    'offerUpdate': _update != null,
    if (_migrated.isNotEmpty) 'migratedServices': [
      for (final s in _migrated) s.name,
    ],
    if (_migrated.isNotEmpty && _updateNote != null) 'updateNote': _updateNote,
  };

  void apply(
    Object? raw,
    VoidCallback? update, {
    Object? moved,
    VoidCallback? checkUpdate,
    String? note,
  }) {
    if (raw is! Map || raw.length != RelayService.values.length) return;
    final modes = <RelayService, ServiceMode>{};
    for (final s in RelayService.values) {
      final value = ServiceMode.values
          .where((v) => v.name == raw[s.name])
          .firstOrNull;
      if (value == null) return;
      modes[s] = value;
    }
    if (modes.values.every((mode) => mode == ServiceMode.normal)) {
      update = null;
    }
    final migrated = {
      for (final s in RelayService.values)
        if (moved is List && moved.contains(s.name)) s,
    };
    if (migrated.isEmpty) note = null;
    final changed =
        RelayService.values.any(
          (s) =>
              (_modes[s] ?? ServiceMode.normal) != modes[s] ||
              _migrated.contains(s) != migrated.contains(s),
        ) ||
        _updateNote != note ||
        (_update == null) != (update == null);
    _modes = modes;
    _migrated = migrated;
    _updateNote = note;
    _checkUpdate = checkUpdate;
    _update = update;
    if (changed) notifyListeners();
  }

  void acceptWindow(Map data, VoidCallback open) => apply(
    data['serviceModes'],
    data['offerUpdate'] == true ? open : null,
    moved: data['migratedServices'],
    checkUpdate: open,
    note: data['updateNote'] is String ? data['updateNote'] as String : null,
  );

  void reset() {
    if (!RelayService.values.any(
      (service) => mode(service) != ServiceMode.normal,
    )) {
      return;
    }
    _modes = const {};
    _migrated = const {};
    _updateNote = null;
    _checkUpdate = null;
    _update = null;
    notifyListeners();
  }
}
