import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_view.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_native_popup.dart';

import '../tray_quick_panel_test.dart' show app;

void main() {
  testWidgets('friends presence menu offers only online and invisible', (
    tester,
  ) async {
    final view = MenuFriendsView.parse(
      jsonEncode({
        'state': 'ready',
        'rows': [],
        'incoming': 0,
        'interactive': true,
        'section': 'friends',
        'query': '',
        'feedback': '',
        'busy': false,
        'requiresRefresh': false,
        'actions': {},
        'canEnterOffline': true,
        'canRestoreOnline': true,
        'self': {
          'key': 'self1',
          'status': 'presence.away',
          'change': true,
          'busy': false,
          'failed': false,
        },
      }),
    );
    final actions = <(String, String, String)>[];
    await tester.pumpWidget(
      app(
        SizedBox(
          width: 320,
          child: MenuFriendsPanel(
            view: view,
            embedded: true,
            onClose: () {},
            onAction: (action, key, value) => actions.add((action, key, value)),
          ),
        ),
      ),
    );
    final presence = find.byWidgetPredicate(
      (widget) =>
          widget is MenuNativePopup &&
          widget.identity == (view.scope, 'self1', 'presence'),
    );
    final popup = tester.widget<MenuNativePopup>(presence);
    expect(popup.entries.map((entry) => entry.id), [
      'friends-presence-online',
      'friends-presence-invisible',
    ]);
    // Away (and in game) is the online mode: keyboard opening lands there.
    expect(popup.entries.map((entry) => entry.selected), [true, false]);
    await tester.tap(find.descendant(of: presence, matching: find.text('暂离')));
    await tester.pumpAndSettle();
    expect(find.text('离线'), findsNothing);
    expect(find.text('恢复在线'), findsNothing);
    await tester.tap(find.text('隐身'));
    await tester.pumpAndSettle();
    expect(actions, [('presence', 'self1', 'invisible')]);
  });

  testWidgets(
    'removing or blocking asks in a centred red dialog with focus on Cancel',
    (tester) async {
      final actions = <({String action, String key, String value})>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 320,
              child: SingleChildScrollView(
                child: MenuFriendsPanel(
                  onClose: () {},
                  onAction: (action, key, value) =>
                      actions.add((action: action, key: key, value: value)),
                  embedded: true,
                  view: MenuFriendsView(
                    'ready',
                    interactive: true,
                    actions: const {
                      'f20': ['remove', 'block'],
                    },
                    gameIds: const {'f20': 'fixture-20'},
                    rows: [
                      for (var i = 0; i < 25; i++)
                        (
                          name: 'Fixture $i',
                          key: 'f$i',
                          avatar: null,
                          presence: 'online',
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      Future<void> openBlock() async {
        final name = find.byKey(const ValueKey('friend-open-f20'));
        await tester.ensureVisible(name);
        await tester.tap(name);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('friend-block-f20')));
        await tester.pumpAndSettle();
      }

      await openBlock();
      final dialog = find.byKey(const ValueKey('starbridge-danger-confirm'));
      expect(dialog, findsOneWidget);
      final rect = tester.getRect(dialog);
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.bottom, lessThanOrEqualTo(600));
      // The dialog names the person as "呼号 @游戏ID".
      expect(
        find.descendant(
          of: dialog,
          matching: find.textContaining('fixture-20'),
        ),
        findsOneWidget,
      );
      final cancel = find.byKey(
        const ValueKey('starbridge-danger-confirm-cancel'),
      );
      expect(
        Focus.of(
          tester.element(
            find.descendant(of: cancel, matching: find.byType(Text)),
          ),
        ).hasFocus,
        isTrue,
      );
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      expect(actions, isEmpty);

      await openBlock();
      await tester.tap(
        find.byKey(const ValueKey('starbridge-danger-confirm-action')),
      );
      await tester.pumpAndSettle();
      expect(actions.single, (action: 'confirm', key: 'f20', value: 'block'));
      expect(tester.takeException(), null);
      await tester.pumpWidget(const SizedBox());
    },
  );
  for (final scale in [1.0, 2.0]) {
    testWidgets(
      'requests and search run at once and fit narrow windows at scale $scale',
      (tester) async {
        final actions = <({String action, String key, String value})>[];
        Future<void> subject({bool busy = false}) => tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MediaQuery(
                data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                child: SizedBox(
                  width: 320,
                  child: SingleChildScrollView(
                    child: MenuFriendsPanel(
                      embedded: true,
                      onClose: () {},
                      onProfile: (_) {},
                      onAction: (action, key, value) =>
                          actions.add((action: action, key: key, value: value)),
                      view: MenuFriendsView(
                        'ready',
                        interactive: true,
                        section: 'incoming',
                        busy: busy,
                        actions: const {
                          'f1': ['accept', 'reject'],
                        },
                        relations: const {'f1': 'incoming'},
                        rows: const [
                          (
                            key: 'f1',
                            name: 'Fixture',
                            avatar: null,
                            presence: 'offline',
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await subject();
        expect(
          find.text('Fixture'),
          findsOneWidget,
        ); // offline requests are not collapsed
        await tester.enterText(
          find.byKey(const ValueKey('friends-account-search')),
          'fixture',
        );
        expect(actions, isEmpty);
        await tester.ensureVisible(
          find.byKey(const ValueKey('friends-search')),
        );
        await tester.tap(find.byKey(const ValueKey('friends-search')));
        expect(actions.last, (action: 'search', key: '', value: 'fixture'));
        // Accepting runs at once from the row (D118 甲): no dialog.
        await tester.ensureVisible(
          find.byKey(const ValueKey('friend-inline-accept-f1')),
        );
        await tester.tap(find.byKey(const ValueKey('friend-inline-accept-f1')));
        await tester.pumpAndSettle();
        expect(actions.last, (action: 'run', key: 'f1', value: 'accept'));
        expect(
          find.byKey(const ValueKey('starbridge-danger-confirm')),
          findsNothing,
        );
        // The avatar menu offers the same command.
        await tester.ensureVisible(find.byKey(const ValueKey('f1')));
        await tester.tap(
          find.byKey(const ValueKey('f1')),
          buttons: kSecondaryButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('friend-reject-f1')));
        await tester.pumpAndSettle();
        expect(actions.last, (action: 'run', key: 'f1', value: 'reject'));
        final count = actions.length;
        await subject(busy: true);
        expect(
          find.byKey(const ValueKey('friend-inline-accept-f1')),
          findsNothing,
        );
        expect(actions.length, count);
        expect(tester.takeException(), null);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  test('malformed action projection fails closed', () {
    final valid = <String, Object?>{
      'state': 'ready',
      'rows': [],
      'incoming': 0,
      'interactive': true,
      'busy': false,
      'requiresRefresh': false,
      'section': 'friends',
      'query': '',
      'feedback': '',
      'actions': {},
    };
    for (final bad in <Map<String, Object?>>[
      {
        'actions': {
          'f1': ['delete-account'],
        },
      },
      {'query': 'x' * 129},
      {'busy': 'false'},
      {
        'rows': [
          {'name': 'P', 'presence': 'online', 'key': 'f1', 'relation': 'admin'},
        ],
      },
      {
        'rows': [
          {
            'name': 'P',
            'presence': 'online',
            'key': 'f1',
            'result': {'action': 'remove', 'error': 'server said no'},
          },
        ],
      },
      {
        'rows': [
          {
            'name': 'P',
            'presence': 'online',
            'key': 'f1',
            'result': {'action': 'remove', 'extra': 'x'},
          },
        ],
      },
      {
        'rows': [
          {'name': 'P', 'presence': 'online', 'key': 'f1', 'kept': 'yes'},
        ],
      },
      {'section': 'admin'},
      {'feedback': 'arbitrary server error'},
    ]) {
      final view = MenuFriendsView.parse(jsonEncode({...valid, ...bad}));
      expect(view.state, 'unavailable');
      expect(view.actions, isEmpty);
      expect(view.results, isEmpty);
    }
  });
}
