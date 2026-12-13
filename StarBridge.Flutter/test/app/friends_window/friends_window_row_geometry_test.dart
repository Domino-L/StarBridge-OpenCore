// Friends window rows at 300 (12-07 user report "为什么这里空出来了"): the name
// and @ID use the row, the status sits at the row end, no reserved blank.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/friends_window/friends_window_app.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friend_row.dart';

import '../../features/friends/social_layout_test.dart' show loadFonts;

const _rowPadding = 6.0; // the open button's own 4 px plus rounding

Map<String, Object?> rowGeometrySnapshot({required bool chat}) => {
  'opening': 1,
  'revision': 1,
  'view': jsonEncode({
    'state': 'ready',
    'scope': 'friends7',
    'interactive': true,
    'section': 'friends',
    'query': '',
    'feedback': '',
    'busy': false,
    'requiresRefresh': false,
    'incoming': 0,
    'identity': {'name': 'Fixture', 'handle': 'fixture'},
    'requests': <Object>[],
    'chatKeys': chat ? ['g1', 'g2', 'g3'] : <String>[],

    'rows': [
      {
        'name': 'Pilot',
        'presence': 'away',
        'key': 'g1',
        'gameId': 'pilot-alpha',
      },
      {
        'name': '千禧',
        'presence': 'offline',
        'key': 'g2',
        'gameId': 'raven-2956',
      },
      {
        'name': '长夜',
        'presence': 'online',
        'key': 'g3',
        'gameId': 'long-name-pilot-0217',
      },
    ],
    'actions': {},
  }),
};

Future<void> _pump(WidgetTester tester, {required bool chat}) async {
  const channel = MethodChannel('starbridge/friends-surface');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'ready' ? rowGeometrySnapshot(chat: chat) : true,
      );
  addTearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );
  tester.view.physicalSize = const Size(300, 560);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const FriendsWindowApp());
  await tester.pumpAndSettle();
}

bool _cut(WidgetTester tester, Finder area) {
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(of: area, matching: find.byType(RichText)).first,
  );
  return paragraph.didExceedMaxLines;
}

void main() {
  setUpAll(loadFonts);
  for (final chat in [false, true]) {
    testWidgets('300 rows leave no blank beside the status (chat=$chat)', (
      tester,
    ) async {
      await _pump(tester, chat: chat);
      for (final key in ['g1', 'g2', 'g3']) {
        final row = tester.getRect(
          find.byKey(ValueKey('friend-shared-details-$key')),
        );
        final identity = tester.getRect(
          find.byKey(ValueKey('friend-identity-$key')),
        );
        final status = tester.getRect(
          find.byKey(ValueKey('friend-status-$key')),
        );
        final rowBox = tester.getRect(find.byKey(ValueKey('friend-row-$key')));
        // The status ends at the row end: no reserved space after it.
        expect(
          rowBox.right - status.right,
          lessThanOrEqualTo(_rowPadding),
          reason: '$key trailing blank',
        );
        // The name area takes everything the status leaves.
        expect(identity.right, closeTo(status.left - 8, 0.5), reason: key);
        expect(identity.left, row.left);
        expect(status.width, lessThanOrEqualTo(menuFriendStatusMaxWidth));
      }
      // Common-length IDs are not cut at 300.
      expect(
        _cut(tester, find.byKey(const ValueKey('friend-identity-g1'))),
        isFalse,
      );
      expect(
        _cut(tester, find.byKey(const ValueKey('friend-identity-g2'))),
        isFalse,
      );
      expect(tester.takeException(), isNull);
    });
  }
}
