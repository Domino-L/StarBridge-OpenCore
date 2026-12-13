import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/friends/friends_module.dart';
import 'package:starbridge_flutter/features/friends/friends_snapshot_decoder.dart';

const _at = '2026-10-31T00:00:00Z';
final _ref = 'a' * 32;
Map<String, Object?> _row(
  String name,
  String relationship, {
  String handle = '',
  List<String> actions = const [],
  bool target = true,
}) => {
  'callsign': name,
  'gameId': handle,
  'relationship': relationship,
  'updatedAt': _at,
  if (target) 'targetRef': _ref,
  'actions': actions,
};

Map<String, Object?> _directory({
  String? query,
  List<Map<String, Object?>> friends = const [],
  List<Map<String, Object?>> incoming = const [],
  List<Map<String, Object?>> results = const [],
}) => {
  'schemaVersion': 1,
  'query': query,
  'friends': friends,
  'incoming': incoming,
  'outgoing': <Object?>[],
  'blocked': <Object?>[],
  'results': results,
};

void main() {
  test('a search may carry only the friends it also applies to', () {
    final carried = parseFriendsSnapshot(
      _directory(query: 'star', friends: [_row('星尘', 'friend')]),
    );
    expect(carried.groups[FriendsSection.friends], hasLength(1));
    expect(
      () => parseFriendsSnapshot(
        _directory(query: 'star', incoming: [_row('申请', 'incoming')]),
      ),
      throwsFormatException,
    );
  });

  test('only a target with no command is not addable here', () {
    FriendRow parsed(Map<String, Object?> row) =>
        parseFriendsSnapshot(_directory(query: 'x', results: [row]))
            .results
            .single;
    expect(parsed(_row('N', 'none')).notAddableHere, isTrue);
    expect(
      parsed(_row('N', 'none', actions: const ['send'])).notAddableHere,
      isFalse,
    );
    expect(
      parsed(_row('N', 'none', actions: const ['block'])).notAddableHere,
      isTrue,
    );
    expect(parsed(_row('N', 'none', target: false)).notAddableHere, isFalse);
    expect(parsed(_row('N', 'friend')).notAddableHere, isFalse);
  });
}
