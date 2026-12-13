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

  bool isPositive(String lane) => switch (lane) {
    'scope' => (scopeFields ?? 0) != 0,
    'events' => (events?.effectiveTypes ?? 0) != 0,
    'hangar' => hangar == true,
    _ => false,
  };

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

  PendingJoinChoices read(String owner, {bool removeDifferentOwner = true}) {
    try {
      if (!file.existsSync()) return {};
      if (file.lengthSync() > _maxBytes) throw const FormatException();
      final data = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      if (data['account'] != _account(owner)) {
        if (removeDifferentOwner) replace(owner, {});
        return {};
      }
      final result = <(String, String), PendingJoinChoice>{};
      for (final row in data['choices'] as List<dynamic>) {
        final code = row['code'] as String;
        final joinedAt = row['joinedAt'] as String;
        final events = row['events'] as Map<String, dynamic>?;
        final hangar = row['hangar'] as bool?;
        final scopeFields = row['scopeFields'] as int?;
        if (code.isEmpty ||
            DateTime.tryParse(joinedAt) == null ||
            (scopeFields != null && (scopeFields < 0 || scopeFields > 15)) ||
            (scopeFields == null && events == null && hangar == null) ||
            result.containsKey((code, joinedAt))) {
          throw const FormatException();
        }
        result[(code, joinedAt)] = PendingJoinChoice(
          scopeFields: scopeFields,
          events: events == null ? null : EventSharingChoice.fromJson(events),
          hangar: hangar,
          eventRevision: row['eventRevision'] as int?,
          hangarVersion: row['hangarVersion'] as String?,
          automatic: row['automatic'] as bool? ?? false,
          explicitEvents: row['explicitEvents'] as bool? ?? false,
          explicitHangar: row['explicitHangar'] as bool? ?? false,
        );
      }
      return result;
    } on FileSystemException {
      return {};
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
