import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_codec.dart';
import 'package:starbridge_flutter/features/direct_messages/bridge_direct_messages.dart';
import 'package:starbridge_flutter/features/social_spaces/bridge_social_spaces.dart';

import '../direct_messages/bridge_direct_messages_test.dart' show history;

void main() {
  const field = 'senderUtcOffsetMinutes';

  void check(Map<String, Object?> metadata, int? expected) {
    final page = history();
    final original = (page['messages'] as List).single as Map;
    page['messages'] = [
      {...original, ...metadata},
    ];
    final direct = parseDirectPage(page).messages.single;
    expect(direct.text, original['text']);
    expect(direct.senderUtcOffsetMinutes, expected);

    final encoded = encodeMessage(direct);
    expect(encoded.containsKey(field), expected != null);
    expect(decodeMessage(encoded).senderUtcOffsetMinutes, expected);
    expect(
      decodeMessage({...encoded, ...metadata}).senderUtcOffsetMinutes,
      expected,
    );

    final space = SocialSpaceMessage.fromJson({
      'id': 1,
      'sequence': 1,
      'body': '消息',
      'createdAt': '2026-09-06T12:00:00Z',
      ...metadata,
    });
    expect(space.body, '消息');
    expect(space.senderUtcOffsetMinutes, expected);
  }

  test(
    'direct, window and space rows preserve quarter hours including zero',
    () {
      for (final minutes in [-840, -225, 0, 345, 840]) {
        check({field: minutes}, minutes);
      }
    },
  );

  test('old and malformed rows keep the message without a sender offset', () {
    check({}, null);
    for (final value in [
      null,
      -855,
      855,
      -1,
      31,
      15.0,
      15.5,
      '15',
      true,
      <int>[],
      <String, int>{},
    ]) {
      check({field: value}, null);
    }
  });
}
