import 'organization_poll_fixture.dart';

final eventNow = DateTime.utc(2030, 1, 5, 12);
const eventId = 'synthetic-event';
const eventTitle = '联合训练';

Map<String, Object?> eventFixture({
  String id = eventId,
  String title = eventTitle,
  DateTime? starts,
  DateTime? closes,
  int? duration = 120,
  int? capacity = 12,
  int going = 8,
  int declined = 3,
  String? response,
  bool cancelled = false,
  bool shifted = false,
  List<String> names = const ['曙光', '流星', '星云', '远航'],
  String? nextGoing,
}) => {
  'eventId': id,
  'eventRevision': shifted ? 2 : 1,
  'title': title,
  'authorDisplayName': '曙光',
  'startsAt': (starts ?? eventNow.add(const Duration(hours: 2)))
      .toIso8601String(),
  'signupClosesAt': ?closes?.toIso8601String(),
  'durationMinutes': duration,
  'location': '新巴贝奇三号机库',
  'notes': '按小队集合',
  'capacity': capacity,
  'timeZone': 'Asia/Shanghai',
  'timeZoneOffsetMinutes': 480,
  'timeZoneSource': 'AUTHOR',
  'status': cancelled ? 'CANCELLED' : 'SCHEDULED',
  if (cancelled) ...{
    'cancelledAt': eventNow.toIso8601String(),
    'cancelledByDisplayName': '曙光',
    'goingCountAtCancellation': going,
  },
  if (shifted) ...{
    'previousStartsAt': eventNow
        .add(const Duration(hours: 1))
        .toIso8601String(),
    'previousDurationMinutes': 60,
  },
  'goingCount': going,
  'declinedCount': declined,
  'goingDisplayNames': names,
  'goingAccountsComplete': nextGoing == null,
  'nextGoingAfter': ?nextGoing,
  'viewerResponse': response,
  'signupRevision': response == null ? null : 4,
  'canSignup': !cancelled,
  'canEdit': !cancelled,
  'canCancel': !cancelled,
  'canDelete': true,
};

Map<String, Object?> eventOrganization({
  List<Map<String, Object?>>? events,
  List<Map<String, Object?>> polls = const [],
  Map<String, Object?>? cursor,
}) => {
  'scopeType': 'COMMUNITY',
  'scopeId': 'Example',
  'serverTime': eventNow.toIso8601String(),
  'timeZone': 'Asia/Shanghai',
  'timeZoneOffsetMinutes': 480,
  'viewerCapabilities': {'canCreatePoll': true, 'canCreateEvent': true},
  'events': events ?? [eventFixture()],
  'polls': polls,
  'nextEventHistory': ?cursor,
};

Map<String, Object?> eventPollFixture({
  bool schedule = true,
  bool names = true,
}) {
  final raw = pollFixture(count: 3, closesAt: eventNow, names: names);
  final options = raw['options'] as List<Map<String, Object?>>;
  for (final (index, option) in options.indexed) {
    option['startsAt'] = eventNow
        .add(Duration(days: index + 1))
        .toIso8601String();
    option['endsAt'] = eventNow
        .add(Duration(days: index + 1, hours: 2))
        .toIso8601String();
    option['voteCount'] = index < 2 ? 4 : 1;
  }
  return {...raw, 'status': 'ENDED', 'kind': schedule ? 'SCHEDULE' : 'POLL'};
}
