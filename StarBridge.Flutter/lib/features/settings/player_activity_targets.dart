import 'package:flutter/foundation.dart';

enum ActivityTargetKind {
  allFriends,
  allOrganizations,
  officialFleet,
  currentRoom,
  organization,
  person;

  bool get removable =>
      this == currentRoom || this == organization || this == person;
  bool get named => this == organization || this == person;
}

enum ActivityEvent { online, offline, startedGame, stoppedGame }

@immutable
class ActivityTargetRule {
  const ActivityTargetRule(
    this.kind, {
    this.id,
    required this.enabled,
    required this.events,
  });

  final ActivityTargetKind kind;
  final String? id;
  final bool enabled;
  final Set<ActivityEvent> events;
  (ActivityTargetKind, String?) get identity => (kind, id);

  ActivityTargetRule copyWith({bool? enabled, Set<ActivityEvent>? events}) =>
      ActivityTargetRule(
        kind,
        id: id,
        enabled: enabled ?? this.enabled,
        events: events == null ? this.events : Set.unmodifiable(events),
      );

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    if (id != null) 'id': id,
    'enabled': enabled,
    for (final event in ActivityEvent.values)
      event.name: events.contains(event),
  };

  factory ActivityTargetRule.fromJson(Object? value) {
    if (value is! Map ||
        value['enabled'] is! bool ||
        ActivityEvent.values.any((e) => value[e.name] is! bool)) {
      throw const FormatException('Invalid activity rule');
    }
    final kind = ActivityTargetKind.values
        .where((k) => k.name == value['kind'])
        .firstOrNull;
    final id = value['id'];
    if (kind == null ||
        (kind.named ? id is! String || id.isEmpty : id != null)) {
      throw const FormatException('Invalid activity target');
    }
    return ActivityTargetRule(
      kind,
      id: id as String?,
      enabled: value['enabled'] as bool,
      events: Set.unmodifiable(
        ActivityEvent.values.where((e) => value[e.name] == true),
      ),
    );
  }

  static List<ActivityTargetRule> parse(Object? value, {required bool fleet}) {
    if (value is! List) throw const FormatException('Invalid activity targets');
    final rows = value.map(ActivityTargetRule.fromJson).toList();
    final ids = rows.map((r) => r.identity).toSet();
    if (ids.length != rows.length ||
        !ids.contains((ActivityTargetKind.allFriends, null)) ||
        !ids.contains((ActivityTargetKind.allOrganizations, null)) ||
        ids.contains((ActivityTargetKind.officialFleet, null)) != fleet) {
      throw const FormatException('Invalid activity audiences');
    }
    return List.unmodifiable(rows);
  }
}

@immutable
class ActivityChoice {
  const ActivityChoice(this.id, this.name, {this.code, this.memberCount});
  final String id;
  final String name;
  final String? code;
  final int? memberCount;

  factory ActivityChoice.fromJson(Object? row) {
    if (row is! Map ||
        row['id'] is! String ||
        row['name'] is! String ||
        row['code'] is! String? ||
        row['memberCount'] is! int?) {
      throw const FormatException('Invalid activity choice');
    }
    return ActivityChoice(
      row['id'] as String,
      row['name'] as String,
      code: row['code'] as String?,
      memberCount: row['memberCount'] as int?,
    );
  }
}

@immutable
class ActivityDirectory {
  const ActivityDirectory({this.organizations, this.friends});
  // Null is a roster the Host has not observed, distinct from an empty roster.
  final Map<String, ActivityChoice>? organizations;
  final Map<String, ActivityChoice>? friends;
  factory ActivityDirectory.parse(Object? value) {
    if (value is! Map) {
      throw const FormatException('Invalid activity directory');
    }
    Map<String, ActivityChoice>? choices(String key) {
      final rows = value[key];
      if (rows == null) return null;
      if (rows is! List) {
        throw const FormatException('Invalid activity choices');
      }
      return Map.unmodifiable({
        for (final choice in rows.map(ActivityChoice.fromJson))
          choice.id: choice,
      });
    }

    return ActivityDirectory(
      organizations: choices('organizations'),
      friends: choices('friends'),
    );
  }
}
