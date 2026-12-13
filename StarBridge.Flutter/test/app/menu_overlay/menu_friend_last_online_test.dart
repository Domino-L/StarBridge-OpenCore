import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_session_rows.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_view.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/friends/friends_module.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

// User 11-27: "唯一问题是好友没有显示离线时间". The friends panel beside the
// organization members page shows how long an offline friend has been away,
// like the member table ("离线 · 3 天前").
void main() {
  test('only a shared offline friend carries its last online days', () {
    Map<String, Object?> wire(Object? presence, {bool kept = false}) =>
        menuFriendRowWire(
          FriendRow(
            'Fixture',
            'Fixture',
            'friend',
            DateTime.utc(2026, 11, 27),
            shared: {'presence': presence, 'lastOnlineDays': 3},
          ),
          key: 'f1',
          avatar: null,
          kept: kept,
        );
    expect(wire('Offline')['lastOnlineDays'], 3);
    expect(wire('AppOnline').containsKey('lastOnlineDays'), isFalse);
    expect(wire(null).containsKey('lastOnlineDays'), isFalse);
    expect(wire('Offline', kept: true).containsKey('lastOnlineDays'), isFalse);
  });

  testWidgets('the offline friend row shows how long ago', (t) async {
    final view = MenuFriendsView(
      'ready',
      rows: const [
        (key: 'f1', name: 'Away Friend', avatar: null, presence: 'offline'),
        (key: 'f2', name: 'Never Shared', avatar: null, presence: 'offline'),
      ],
      lastOnlineDays: const {'f1': 3},
    );
    await t.pumpWidget(
      scopedApp(
        Center(
          child: SizedBox(
            width: 360,
            child: SingleChildScrollView(
              child: MenuFriendsPanel(
                embedded: true,
                onClose: () {},
                view: view,
              ),
            ),
          ),
        ),
        InteractionSuite.standard,
      ),
    );
    await t.pumpAndSettle();
    expect(find.textContaining(RegExp(r'· (3 天前|3 days ago)')), findsOneWidget);
  });
}
