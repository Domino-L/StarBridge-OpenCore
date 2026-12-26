import 'swift_leaderboard.dart';

Never _invalid() => throw const FormatException('Invalid squad leaderboard');

// Match the Host's disallow-unmapped-members policy at every level.
Map _fields(Object? raw, Set<String> allowed) {
  if (raw is! Map || !raw.keys.every(allowed.contains)) _invalid();
  return raw;
}

class SquadMember {
  const SquadMember._(
    this.role,
    this.state,
    this.handle,
    this.avatar,
    this.left,
  );
  final String role, state;
  final String? handle, avatar;
  final bool left;

  factory SquadMember._parse(Object? raw, int index) {
    final m = _fields(raw, {'role', 'state', 'handle', 'avatar', 'left'});
    final role = index == 0 ? 'leader' : 'member';
    final state = m['state'], handle = m['handle'], avatar = m['avatar'];
    if (m['role'] != role ||
        !const ['public', 'anonymous', 'unclaimed'].contains(state) ||
        m.containsKey('left') && m['left'] is! bool) {
      _invalid();
    }
    if (state == 'public') {
      if (handle is! String ||
          !validSwiftHandle(handle) ||
          avatar != null && (avatar is! String || avatar.length > 4096)) {
        _invalid();
      }
    } else if (handle != null || avatar != null) {
      _invalid();
    }
    return SquadMember._(
      role,
      state as String,
      handle as String?,
      avatar as String?,
      m['left'] == true,
    );
  }
}

class SquadEntry {
  const SquadEntry._(
    this.rank,
    this.bestMs,
    this.achievedOn,
    this.memberCount,
    this.members,
    this.moreMembers,
    this.hasUnclaimed,
  );
  final int rank, bestMs, memberCount, moreMembers;
  final String achievedOn;
  final List<SquadMember> members;
  final bool hasUnclaimed;

  factory SquadEntry._parse(
    Object? raw,
    SwiftTrack track,
    SquadEntry? previous,
  ) {
    final e = _fields(raw, {
      'rank',
      'bestMs',
      'achievedOn',
      'memberCount',
      'members',
      'moreMembers',
      'hasUnclaimed',
    });
    final rank = e['rank'], time = e['bestMs'], day = e['achievedOn'];
    final count = e['memberCount'],
        more = e['moreMembers'],
        list = e['members'];
    final unclaimed = e['hasUnclaimed'];
    if (rank is! int ||
        rank != (previous?.rank ?? 0) + 1 ||
        time is! int ||
        !track.valid(time) ||
        day is! String ||
        !validSwiftDay(day) ||
        count is! int ||
        count < 2 ||
        count > 0x7fffffff ||
        list is! List ||
        list.isEmpty ||
        list.length > 4 ||
        more is! int ||
        more < 0 ||
        more > count - list.length ||
        unclaimed is! bool) {
      _invalid();
    }
    if (previous != null &&
        (previous.bestMs > time ||
            previous.bestMs == time &&
                previous.achievedOn.compareTo(day) > 0)) {
      _invalid();
    }
    final members = List<SquadMember>.unmodifiable([
      for (var i = 0; i < list.length; i++) SquadMember._parse(list[i], i),
    ]);
    final visible = members.any((m) => m.state == 'unclaimed');
    // A hidden member alone may account for the warning.
    if (visible != unclaimed && (visible || more == 0)) _invalid();
    return SquadEntry._(rank, time, day, count, members, more, unclaimed);
  }
}

class SquadBoard {
  const SquadBoard._(this.entries, this.rank, this.bestMs, this.optedIn);
  final List<SquadEntry> entries;
  final int? rank, bestMs;
  final bool optedIn;

  factory SquadBoard.parse(
    Map<String, Object?> json, [
    SwiftTrack track = SwiftTrack.tsg,
  ]) {
    _fields(json, {'schemaVersion', 'computedAt', 'entries', 'me'});
    final list = json['entries'], at = json['computedAt'];
    final me = _fields(json['me'], {'rank', 'bestMs', 'optedIn'});
    final rank = me['rank'], time = me['bestMs'], joined = me['optedIn'];
    if (json['schemaVersion'] is! int ||
        json['schemaVersion'] != 1 ||
        at is! String ||
        !RegExp(
          r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d{1,16})?)?(Z|[+-]00:00)$',
        ).hasMatch(at) ||
        !validSwiftDate(at) ||
        DateTime.parse(at).toIso8601String().substring(0, 16) !=
            at.substring(0, 16) ||
        list is! List ||
        list.length > 100 ||
        me.length != 3 ||
        joined is! bool ||
        rank != null &&
            (rank is! int ||
                rank < 1 ||
                rank > 0x7fffffff ||
                !joined ||
                time == null) ||
        time != null && !track.valid(time)) {
      _invalid();
    }
    final entries = <SquadEntry>[];
    for (final raw in list) {
      entries.add(SquadEntry._parse(raw, track, entries.lastOrNull));
    }
    return SquadBoard._(
      List.unmodifiable(entries),
      rank as int?,
      time as int?,
      joined,
    );
  }

  static Future<SquadBoard?> read(SwiftLeaderboardController controller) async {
    final result = await controller.port.call('squad.read');
    if (result['supported'] == false) return null;
    final value = result['squad'];
    if (value is! Map<String, Object?>) _invalid();
    return SquadBoard.parse(value, controller.track);
  }
}
