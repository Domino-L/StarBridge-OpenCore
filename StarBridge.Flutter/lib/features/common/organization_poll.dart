import 'dart:math' as math;

import 'dart:ui' show Locale;

import 'optional_user_reference.dart';
import 'organization_activity_source.dart';
import 'organization_activity_strings.dart';

String? parseActivityDisplayName(Object? name) =>
    name is String &&
        name.trim().isNotEmpty &&
        name != activityWireMemberPlaceholder
    ? name
    : null;

String pollDisplayName(Object? name, [Locale? locale]) =>
    parseActivityDisplayName(name) ??
    activityString(locale, 'activity.common.member');

DateTime? _date(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;

final class PollPage {
  const PollPage({this.polls = const [], this.cursor, this.serverTime})
    : receivedAt = null;

  PollPage.fromWire(Map row, {String? profileSourceRef, Object? activitySource})
    : polls = [
        for (final poll in (row['polls'] as List? ?? const []).whereType<Map>())
          if (poll['options'] is List)
            OrganizationPoll.fromWire(
              poll,
              profileSourceRef: profileSourceRef,
              activitySource: activitySource,
            ),
      ],
      cursor = (row['nextPollHistory'] as Map?)?.cast<String, Object?>(),
      serverTime = _date(row['serverTime']),
      receivedAt = DateTime.now();

  final List<OrganizationPoll> polls;
  final Map<String, Object?>? cursor;
  final DateTime? serverTime, receivedAt;

  DateTime get now {
    final local = DateTime.now();
    final server = serverTime;
    return server == null
        ? local
        : server.add(local.difference(receivedAt ?? local));
  }

  Iterable<OrganizationPoll> get active =>
      polls.where((poll) => !poll.closed(now));
}

final class OrganizationPoll {
  OrganizationPoll.fromWire(
    Map row, {
    this.profileSourceRef,
    Object? activitySource,
  }) : activitySource = OrganizationActivitySource.fromWire(activitySource),
       id = row['pollId'] as String,
       revision = row['pollRevision'] as int,
       title = row['title'] as String,
       authorName = parseActivityDisplayName(row['authorDisplayName']),
       authorRef = optionalOfficialFleetReference(row['authorRef']),
       convertedEventId = row['convertedEventId'] as String?,
       _hasEndedBy = row['endedByDisplayName'] is String,
       endedByName = parseActivityDisplayName(row['endedByDisplayName']),
       closesAt = _date(row['closesAt'])!,
       endedAt = _date(row['endedAt']),
       status = row['status'] as String,
       schedule = row['kind'] == 'SCHEDULE',
       multiple = row['selectionMode'] == 'MULTIPLE',
       names = row['visibility'] == 'NAMES',
       hasVoted = row['viewerHasVoted'] == true,
       canVote = row['canVote'] == true,
       canEnd = row['canEnd'] == true,
       canDelete = row['canDelete'] == true,
       ballotRevision = row['ballotRevision'] as int?,
       reportedVoterCount = row['voterCount'] as int?,
       selected = row['viewerHasVoted'] == true
           ? (row['viewerOptionIds'] as List? ?? const [])
                 .whereType<String>()
                 .toSet()
           : const {},
       options = (row['options'] as List)
           .whereType<Map>()
           .map(PollOption.fromWire)
           .toList();

  final String id, title, status;
  final String? authorName, authorRef, profileSourceRef;
  // The host contract supplies an end time but no profile ref for the closer.
  final String? cancelledByRef = null;
  final OrganizationActivitySource activitySource;
  String get author => localizedAuthor();
  String localizedAuthor([Locale? locale]) =>
      pollDisplayName(authorName, locale);
  final bool _hasEndedBy;
  final String? endedByName, convertedEventId;
  String? get endedBy => localizedEndedBy();
  String? localizedEndedBy([Locale? locale]) =>
      _hasEndedBy ? pollDisplayName(endedByName, locale) : null;
  final int revision;
  final int? reportedVoterCount;
  int get voterCount => reportedVoterCount ?? 0;
  final int? ballotRevision;
  final bool schedule, multiple, names, hasVoted, canVote, canEnd, canDelete;
  final DateTime closesAt;
  final DateTime? endedAt;
  final Set<String> selected;
  final List<PollOption> options;

  bool closed(DateTime now) => status != 'OPEN' || !now.isBefore(closesAt);
  int get mostVotes =>
      options.fold(0, (top, option) => math.max(top, option.count));
  Iterable<PollOption> get leaders =>
      options.where((option) => mostVotes > 0 && option.count == mostVotes);

  Map<String, Object?> ballot(Set<String> choices) => {
    'pollId': id,
    'expectedBallotRevision': hasVoted ? ballotRevision : null,
    'optionIds': choices.toList(),
  };

  Map<String, Object?> get revisionCommand => {
    'pollId': id,
    'expectedPollRevision': revision,
  };
}

final class PollOption {
  PollOption.fromWire(Map row)
    : id = row['optionId'] as String,
      label = row['label'] as String? ?? '',
      count = row['voteCount'] as int? ?? 0,
      startsAt = _date(row['startsAt']),
      endsAt = _date(row['endsAt']),
      timeZone = row['timeZone'] as String?,
      namesComplete = row['voterAccountsComplete'] != false,
      _names = [
        for (final name in row['voterDisplayNames'] as List? ?? const [])
          parseActivityDisplayName(name),
      ];

  final String id, label;
  final String? timeZone;
  final int count;
  final DateTime? startsAt, endsAt;
  final bool namesComplete;
  final List<String?> _names;
  List<String> get names => displayNames().toList();
  Iterable<String> displayNames([Locale? locale]) =>
      _names.map((name) => pollDisplayName(name, locale));
}
