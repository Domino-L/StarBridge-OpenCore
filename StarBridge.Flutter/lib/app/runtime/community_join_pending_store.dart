import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../../platform/storage/starbridge_data_root.dart';

import '../../features/settings/event_scope_editor.dart';

final class PendingJoinChoice {
  const PendingJoinChoice({
    this.scopeFields,
    this.events,
    this.hangar,
    this.eventRevision,
    this.hangarVersion,
    this.automatic = false,
    this.explicitEvents = false,
    this.explicitHangar = false,
  });

  final EventSharingChoice? events;
  final int? scopeFields;
  final bool? hangar;
  final int? eventRevision;
  final String? hangarVersion;
  final bool automatic;
  final bool explicitEvents, explicitHangar;

  bool automaticFor(String lane) =>
      automatic && !(lane == 'events' ? explicitEvents : explicitHangar);

  bool get isEmpty => scopeFields == null && events == null && hangar == null;

  Object? of(String lane) => switch (lane) {
    'scope' => scopeFields,
    'events' => events,
    'hangar' => hangar,
    _ => null,
  };

  bool isPositive(String lane) => switch (lane) {
    'scope' => (scopeFields ?? 0) != 0,
    'events' => (events?.effectiveTypes ?? 0) != 0,
    'hangar' => hangar == true,
    _ => false,
  };

  PendingJoinChoice copyWith({
    int? scopeFields,
    EventSharingChoice? events,
    int? eventRevision,
    bool? hangar,
    String? hangarVersion,
  }) => PendingJoinChoice(
    scopeFields: scopeFields ?? this.scopeFields,
    events: events ?? this.events,
    hangar: hangar ?? this.hangar,
    // What was read for an earlier choice says nothing about a new one.
    eventRevision: eventRevision ?? (events == null ? this.eventRevision : null),
    hangarVersion: hangarVersion ?? (hangar == null ? this.hangarVersion : null),
    automatic: automatic,
    explicitEvents: explicitEvents,
    explicitHangar: explicitHangar,
  );

  /// With an explicit choice for one lane that could not be saved.
  PendingJoinChoice notSaved({
    EventSharingChoice? events,
    int? eventRevision,
    bool? hangar,
    String? hangarVersion,
  }) => PendingJoinChoice(
    scopeFields: scopeFields,
    events: events ?? this.events,
    eventRevision: events?.effectiveTypes == 0
        ? eventRevision
        : this.eventRevision,
    hangar: hangar ?? this.hangar,
    hangarVersion: hangar == false ? hangarVersion : this.hangarVersion,
    automatic: automatic,
    explicitEvents: events != null || explicitEvents,
    explicitHangar: hangar != null || explicitHangar,
  );

  bool get shares => ['scope', 'events', 'hangar'].any(isPositive);

  /// This, and of [older] what this says nothing about.
  PendingJoinChoice over(PendingJoinChoice older) => PendingJoinChoice(
    scopeFields: scopeFields ?? older.scopeFields,
    events: events ?? older.events,
    hangar: hangar ?? older.hangar,
    eventRevision: events == null ? older.eventRevision : eventRevision,
    hangarVersion: hangar == null ? older.hangarVersion : hangarVersion,
    explicitEvents: events == null ? older.explicitEvents : explicitEvents,
    explicitHangar: hangar == null ? older.explicitHangar : explicitHangar,
  );

  PendingJoinChoice without(String lane) => PendingJoinChoice(
    scopeFields: lane == 'scope' ? null : scopeFields,
    events: lane == 'events' ? null : events,
    hangar: lane == 'hangar' ? null : hangar,
    eventRevision: lane == 'events' ? null : eventRevision,
    hangarVersion: lane == 'hangar' ? null : hangarVersion,
    automatic: automatic,
    explicitEvents: lane != 'events' && explicitEvents,
    explicitHangar: lane != 'hangar' && explicitHangar,
  );
}

typedef PendingJoinChoices = Map<(String, String), PendingJoinChoice>;

/// [stored] without what an earlier version meant to switch on by itself.
/// Nobody was asked about that, so it is no choice of his; refusals stay.
PendingJoinChoices answeredJoinChoices(PendingJoinChoices stored) {
  final answered = <(String, String), PendingJoinChoice>{};
  for (final MapEntry(:key, value: choice) in stored.entries) {
    var kept = choice;
    if (choice.automatic) {
      if (choice.isPositive('scope')) kept = kept.without('scope');
      for (final lane in ['events', 'hangar']) {
        if (choice.isPositive(lane) && choice.automaticFor(lane)) {
          kept = kept.without(lane);
        }
      }
    }
    if (!kept.isEmpty) answered[key] = kept;
  }
  return answered;
}

/// A bounded, device-local journal for the active account's unfinished joins.
final class CommunityJoinPendingStore {
  CommunityJoinPendingStore(File file, {StarBridgeDataRoot? dataRoot})
    : _source = file,
      _dataRoot = dataRoot ?? StarBridgeDataRoot.device;

  final File _source;
  final StarBridgeDataRoot _dataRoot;
  File get file => _dataRoot.resolveFile(_source);
  static const _maxBytes = 64 * 1024;

  static CommunityJoinPendingStore? forDevice() {
    final root = StarBridgeDataRoot.device.bootstrap;
    if (!Platform.isWindows ||
        root == null ||
        root.isEmpty ||
        Platform.environment.containsKey('FLUTTER_TEST')) {
      return null;
    }
    return CommunityJoinPendingStore(
      File('$root/ui-community-join-pending-v1.json'),
    );
  }

  String _account(String owner) =>
      sha256.convert(utf8.encode(owner)).toString();

  void clearOwner(String owner) {
    try {
      if (!file.existsSync() || file.lengthSync() > _maxBytes) return;
      final data = jsonDecode(file.readAsStringSync());
      if (data is Map && data['account'] == _account(owner)) {
        file.deleteSync();
      }
    } on FileSystemException {
      // The journal is best effort.
    } on FormatException {
      // Recovery owns malformed journals.
    }
  }

  /// Throws a [FileSystemException] while the file is there and cannot be read;
  /// that is not the same as no choices. Of a file with something broken in it
  /// every line that can be understood counts.
  PendingJoinChoices read(String owner, {bool removeDifferentOwner = true}) {
    try {
      if (!file.existsSync()) return {};
      if (file.lengthSync() > _maxBytes) throw const FormatException();
      final data =
          jsonDecode(utf8.decode(file.readAsBytesSync()))
              as Map<String, dynamic>;
      if (data['account'] != _account(owner)) {
        if (removeDifferentOwner) replace(owner, {});
        return {};
      }
      final result = <(String, String), PendingJoinChoice>{};
      for (final row in data['choices'] as List<dynamic>) {
        if (_line(row) case (final key, final choice)?) {
          result.putIfAbsent(key, () => choice);
        }
      }
      return result;
    } on FormatException {
      replace(owner, {});
      return {};
    } on TypeError {
      replace(owner, {});
      return {};
    } on NoSuchMethodError {
      replace(owner, {});
      return {};
    }
  }

  /// Null for a line without an organization, or without any choice. What else
  /// is broken in it leaves the other choices in it as they are.
  ((String, String), PendingJoinChoice)? _line(Object? row) {
    if (row is! Map) return null;
    T? value<T>(String name) => row[name] is T ? row[name] as T : null;
    final code = value<String>('code'), joinedAt = value<String>('joinedAt');
    if (code == null ||
        code.isEmpty ||
        joinedAt == null ||
        DateTime.tryParse(joinedAt) == null) {
      return null;
    }
    EventSharingChoice? events;
    try {
      final stored = value<Map<String, dynamic>>('events');
      events = stored == null ? null : EventSharingChoice.fromJson(stored);
    } on Object {
      // Not a choice.
    }
    final fields = value<int>('scopeFields');
    final choice = PendingJoinChoice(
      scopeFields: fields != null && fields >= 0 && fields <= 15
          ? fields
          : null,
      events: events,
      hangar: value<bool>('hangar'),
      eventRevision: value<int>('eventRevision'),
      hangarVersion: value<String>('hangarVersion'),
      automatic: value<bool>('automatic') ?? false,
      explicitEvents: value<bool>('explicitEvents') ?? false,
      explicitHangar: value<bool>('explicitHangar') ?? false,
    );
    return choice.isEmpty ? null : ((code, joinedAt), choice);
  }

  bool replace(String owner, PendingJoinChoices choices) {
    final pending = File('${file.path}.$pid-${identityHashCode(this)}.tmp');
    try {
      if (choices.isEmpty) {
        if (file.existsSync()) file.deleteSync();
        return true;
      }
      final data = utf8.encode(
        jsonEncode({
          'account': _account(owner),
          'choices': [
            for (final entry in choices.entries)
              {
                'code': entry.key.$1,
                'joinedAt': entry.key.$2,
                'scopeFields': ?entry.value.scopeFields,
                'events': entry.value.events?.toJson(),
                'hangar': entry.value.hangar,
                'eventRevision': entry.value.eventRevision,
                'hangarVersion': entry.value.hangarVersion,
                'automatic': entry.value.automatic,
                if (entry.value.explicitEvents) 'explicitEvents': true,
                if (entry.value.explicitHangar) 'explicitHangar': true,
              },
          ],
        }),
      );
      if (data.length > _maxBytes) return false;
      file.parent.createSync(recursive: true);
      pending.writeAsBytesSync(data, flush: true);
      pending.renameSync(file.path);
      return true;
    } on FileSystemException {
      try {
        if (pending.existsSync()) pending.deleteSync();
      } on FileSystemException {
        // A failed local write must not block the current sharing flow.
      }
      return false;
    }
  }
}
