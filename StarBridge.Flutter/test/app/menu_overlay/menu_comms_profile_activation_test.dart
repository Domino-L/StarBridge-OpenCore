import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_comms_directory.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_comms_history.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_comms_view.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_inline_avatar.dart';

import '../../features/friends/social_layout_test.dart' show app, size;

void main() {
  for (final history in [false, true]) {
    for (final enabled in [false, true]) {
      testWidgets(
        'conversation avatar opens only profile (history=$history, enabled=$enabled)',
        (t) async {
          size(t, const Size(1200, 900));
          final profiles = <String>[], actions = <String>[];
          final view = MenuCommsView(
            'ready',
            name: history ? 'Pilot' : null,
            profileKey: history ? 'peer' : null,
            messages: history
                ? [
                    (
                      incoming: true,
                      text: 'Incoming',
                      time: DateTime(2026),
                      attachment: false,
                    ),
                    (
                      incoming: false,
                      text: 'Outgoing',
                      time: DateTime(2026),
                      attachment: false,
                    ),
                  ]
                : const [],
            rows: [
              (
                key: 'peer',
                name: 'Pilot',
                time: DateTime(2026),
                unread: 0,
                request: false,
              ),
            ],
          );
          void action(String key, String value) => actions.add('$key/$value');
          await t.pumpWidget(
            app(
              history
                  ? MenuCommsHistory(
                      view: view,
                      active: true,
                      onAction: action,
                      onProfile: enabled ? profiles.add : null,
                    )
                  : MenuCommsDirectory(
                      view: view,
                      query: '',
                      group: 'all',
                      onQuery: (_) {},
                      onGroup: (_) {},
                      onAction: action,
                      onProfile: enabled ? profiles.add : null,
                    ),
            ),
          );
          await t.pumpAndSettle();
          final avatars = find.byType(MenuInlineAvatar);
          expect(avatars, findsNWidgets(history ? 3 : 1));
          // Header first, then the reverse list: outgoing self, incoming peer.
          for (var i = 0; i < avatars.evaluate().length; i++) {
            await t.tap(avatars.at(i));
            await t.pumpAndSettle();
          }
          expect(
            profiles,
            enabled ? (history ? ['peer', 'self', 'peer'] : ['peer']) : isEmpty,
          );
          expect(
            actions,
            isEmpty,
            reason: 'avatar does not select the conversation',
          );
          expect(find.text('查看个人页面'), findsNothing);
          if (!history) {
            await t.tap(find.text('Pilot'));
            await t.pumpAndSettle();
            expect(actions, ['select/peer']);
          }
          await t.pumpWidget(const SizedBox());
        },
      );
    }
  }
}
