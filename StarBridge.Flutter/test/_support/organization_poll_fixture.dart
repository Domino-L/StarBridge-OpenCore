import 'package:starbridge_flutter/features/common/organization_poll.dart';

const pollId = 'aaaaaaaa-1111-4111-8111-aaaaaaaaaaaa';

Map<String, Object?> pollFixture({
  int count = 2,
  bool names = false,
  bool voted = false,
  bool tie = false,
  bool zero = false,
  bool closed = false,
  bool multiple = false,
  bool schedule = false,
  DateTime? closesAt,
}) => {
  'pollId': pollId,
  'pollRevision': 2,
  'title': '周末打哪个？',
  'authorDisplayName': '曙光',
  'kind': schedule ? 'SCHEDULE' : 'STANDARD',
  'selectionMode': multiple ? 'MULTIPLE' : 'SINGLE',
  'visibility': names ? 'NAMES' : 'COUNTS_ONLY',
  'status': closed ? 'CLOSED' : 'OPEN',
  'closesAt': (closesAt ?? DateTime.now().add(const Duration(hours: 2)))
      .toUtc()
      .toIso8601String(),
  'voterCount': zero ? 0 : 9,
  'canVote': !closed,
  'canEnd': !closed,
  'canDelete': true,
  'viewerHasVoted': voted,
  'ballotRevision': voted ? 1 : null,
  'viewerOptionIds': [if (voted) 'option-1'],
  'options': [
    for (var index = 0; index < count; index++)
      {
        'optionId': 'option-$index',
        'label': ['战术打击群', '派罗货运', '都行，听安排', '矿区巡逻', '赏金小队', '新人带飞'][index],
        'voteCount': zero
            ? 0
            : index == 0 || (index == 1 && tie)
            ? 5
            : 1,
        if (schedule) ...{
          'startsAt': '2030-01-05T12:00:00Z',
          'endsAt': '2030-01-05T14:00:00Z',
          'timeZone': '+08:00',
        },
        'voterAccountsComplete': true,
        'voterDisplayNames': ['曙光', '北辰', '银翼', '白帆'],
      },
  ],
};

OrganizationPoll samplePoll({
  int count = 2,
  bool voted = false,
  bool tie = false,
  bool zero = false,
  bool names = false,
  bool closed = false,
}) => OrganizationPoll.fromWire(
  pollFixture(
    count: count,
    voted: voted,
    tie: tie,
    zero: zero,
    names: names,
    closed: closed,
  ),
);

Map<String, Object?> pollOrganization(
  String type,
  String id,
  List<Map<String, Object?>> polls,
) => {
  'scopeType': type,
  'scopeId': id,
  'viewerCapabilities': {'canCreatePoll': true, 'canCreateEvent': false},
  'serverTime': DateTime.now().toUtc().toIso8601String(),
  'polls': polls,
};
