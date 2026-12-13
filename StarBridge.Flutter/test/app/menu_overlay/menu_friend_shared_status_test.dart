import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_comms_history.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_comms_view.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friend_details.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

// 11-27 (user: friends do not show the shared settings data; 调度 A): the
// overlay friend row shows same / other server, and the overlay conversation
// header shows the friend's status like the main direct messages page.
void main() {
  test('friend details carry same or other server', () {
    final strings = AppStrings.resolve(const Locale('zh', 'CN'));
    final same = MenuFriendDetails.parse({
      'serverId': 'pub_fixture',
      'sameServer': true,
    }, null)!;
    expect(same.localized(strings).first, '同一服务器');
    expect(same.values.containsKey('sameServer'), isFalse);
    final other = MenuFriendDetails.parse({'sameServer': false}, null)!;
    expect(other.localized(strings), ['不同服务器']);
    expect(
      () => MenuFriendDetails.parse({'sameServer': 'yes'}, null),
      throwsFormatException,
    );
  });

  String wire(Map<String, Object?> extra) => jsonEncode({
    'state': 'ready',
    'name': 'Fixture',
    'messages': const [],
    'conversationState': 'friend',
    'request': false,
    'hasOlder': false,
    'olderPage': false,
    ...extra,
  });

  test('the conversation view reads a friend status', () {
    final view = MenuCommsView.parse(
      wire({'presence': 'offline', 'lastOnlineDays': 3}),
    );
    expect(view.presence, 'offline');
    expect(view.lastOnlineDays, 3);
    expect(
      MenuCommsView.parse(wire({'presence': 'hidden'})).state,
      isNot('ready'),
    );
  });

  for (final (extra, expected) in [
    (<String, Object?>{'presence': 'inGame'}, RegExp(r'· (游戏中|In game)')),
    (
      <String, Object?>{'presence': 'offline', 'lastOnlineDays': 3},
      RegExp(r'· (离线|Offline) · (3 天前|3 days ago)'),
    ),
  ]) {
    testWidgets('the conversation header shows $extra', (t) async {
      await t.pumpWidget(
        scopedApp(
          SizedBox(
            width: 480,
            height: 600,
            child: MenuCommsHistory(
              view: MenuCommsView.parse(wire(extra)),
              active: true,
              onAction: (_, _) {},
            ),
          ),
          InteractionSuite.standard,
        ),
      );
      await t.pump();
      expect(find.textContaining(expected), findsOneWidget);
    });
  }
}
