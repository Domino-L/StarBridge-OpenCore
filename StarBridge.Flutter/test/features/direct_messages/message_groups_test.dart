// C7 (user 11-29 "群聊放到聊天那里", D433): SCM Core ordinary groups live in
// the messages page: one list with 全部 / 好友 / 群 / 交易 filters and unread
// counts, group rows tagged 群聊 with their newest line, group invitations at
// the top, "new group" under the 群 filter, and a group's chat (with its
// management actions) in the history pane.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_page.dart';
import 'package:starbridge_flutter/features/direct_messages/example_direct_messages.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';
import 'package:starbridge_flutter/features/direct_messages/message_groups_view.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';
import 'package:starbridge_flutter/features/social_spaces/bridge_social_spaces.dart';
import 'package:starbridge_flutter/features/social_spaces/message_groups.dart';
import 'package:starbridge_flutter/features/social_spaces/group_unread_ledger.dart';
import 'package:starbridge_flutter/app/composition/messages_unread.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_connection.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

import '../friends/social_layout_test.dart' show app, size;
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

const _owner = BridgeAccountContext(
  environment: 'test',
  authority: 'scm',
  subject: 'groups',
);

Map<String, Object?> _group(String key, String name) => {
  'kind': 'GROUP',
  'spaceKey': key,
  'isOwner': true,
  'name': name,
  'description': '',
  'joinMode': 'INVITE_ONLY',
  'capacity': 20,
};

final class _Host {
  _Host() {
    final pair = InMemoryBridgeConnection.createPair();
    host = pair.host;
    session = BridgeClientSession(connection: pair.client, sessionGeneration: 2)
      ..acceptHostCapabilities([BridgeSocialSpaces.capability]);
    _requests = host.incoming.listen(_answer);
  }
  late final BridgeConnection host;
  late final BridgeClientSession session;
  late final StreamSubscription<BridgeEnvelope> _requests;
  final reads = <String>[];

  void _answer(BridgeEnvelope request) {
    if (request.name == 'bridge.cancel') return;
    if (request.name == 'account.getCurrent') {
      _reply(request, {'schemaVersion': 1, 'state': 'signedIn'});
      return;
    }
    final op = request.payload['operation'];
    final key = request.payload['spaceKey'];
    reads.add(
      '$op${request.payload['passive'] == true ? ':passive' : ''}${key == null ? '' : ':$key'}',
    );
    final Object data = switch (op) {
      'list' => {
        'items': [
          if (request.payload['kind'] == 'GROUP') ...[
            _group('g1', '北辰联合舰队'),
            _group('g2', '赏金频道'),
          ],
        ],
        'nextAfter': null,
      },
      'invitations' => {
        'items': [
          {
            'kind': 'GROUP',
            'spaceKey': 'g9',
            'spaceName': '新手互助群',
            'request': {'id': 5, 'state': 'PENDING'},
          },
          {
            'kind': 'PARTY',
            'spaceKey': 'p9',
            'spaceName': '今晚货运',
            'request': {'id': 6, 'state': 'PENDING'},
          },
        ],
        'nextAfter': null,
      },
      'history' => {
        'generation': request.sessionGeneration,
        'latestSequence': key == 'g1' ? 4 : 1,
        'lastReadSequence': key == 'g1' ? 1 : 1,
        'messages': [
          {
            'id': 1,
            'sequence': key == 'g1' ? 4 : 1,
            'isSelf': false,
            'senderRef': 'peer-vega',
            'senderName': 'Vega',
            'body': key == 'g1' ? '今晚八点集合' : '欢迎',
            'createdAt': key == 'g1'
                ? DateTime.now().toUtc().toIso8601String()
                : '2026-11-20T10:00:00Z',
          },
        ],
      },
      'members' => [
        {
          'isSelf': true,
          'membershipVersion': 'v1',
          'name': '我',
          'isOwner': true,
        },
        {'memberRef': 'peer-vega', 'membershipVersion': 'v1', 'name': 'Vega'},
      ],
      'markRead' => 4,
      final other => throw StateError('Unexpected $other'),
    };
    _reply(request, {'schemaVersion': 1, 'data': data});
  }

  void _reply(BridgeEnvelope request, Map<String, Object?> payload) =>
      unawaited(
        host.send(
          BridgeEnvelope(
            protocolVersion: 1,
            messageType: 'response',
            name: request.name,
            correlationId: request.correlationId,
            sessionGeneration: request.sessionGeneration,
            accountContext: _owner,
            status: 'ok',
            payload: payload,
          ),
        ),
      );

  Future<void> close() async {
    await _requests.cancel();
    await session.close();
    await host.close();
  }
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  for (final suite in InteractionSuite.values) {
    testWidgets('260px filters stay on one row with counts ($suite)', (
      tester,
    ) async {
      final fixture = _Host();
      final groups = MessageGroups(fixture.session);
      final module = DirectMessagesModule(ExampleDirectMessages())
        ..rows = [
          Conversation('f', '好友', '', DateTime(2026), 12, 'friend'),
          Conversation('t', '交易', '', DateTime(2026), 9, 'trade'),
        ];
      await tester.pumpWidget(
        scopedApp(
          Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 260,
              child: MessageGroupsFilterBar(
                groups: groups,
                module: module,
                leaveDraft: () async => true,
              ),
            ),
          ),
          suite,
        ),
      );
      await _settle(tester);
      final chips = [
        for (final filter in MessagesFilter.values)
          find.byKey(Key('messages-filter-${filter.name}')),
      ];
      final firstTop = tester.getTopLeft(chips.first).dy;
      for (final chip in chips) {
        expect(chip, findsOneWidget);
        expect(tester.getTopLeft(chip).dy, closeTo(firstTop, .01));
        await tester.ensureVisible(chip);
        await tester.pumpAndSettle();
        final rect = tester.getRect(chip);
        expect(rect.left, greaterThanOrEqualTo(8 - .01));
        expect(rect.right, lessThanOrEqualTo(252 + .01));
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      module.dispose();
      groups.dispose();
      await tester.runAsync(fixture.close);
    });
  }
  testWidgets('groups join the one list: filters with counts, 群聊 rows with '
      'their newest line, invitations at the top, a group chat in the pane', (
    tester,
  ) async {
    size(tester, const Size(1100, 760));
    final fixture = _Host();
    final groups = MessageGroups(fixture.session);
    await tester.pumpWidget(
      app(
        MessageGroupsScope(
          groups: groups,
          child: DirectMessagesPage(
            createPort: ExampleDirectMessages.new,
            onBack: () {},
          ),
        ),
        AppearanceMode.dark,
      ),
    );
    await _settle(tester);

    expect(find.byKey(const Key('messages-filter-all')), findsOneWidget);
    expect(find.text('北辰联合舰队'), findsOneWidget);
    expect(find.text('今晚八点集合'), findsOneWidget, reason: 'The newest line');
    expect(find.text('群 3'), findsOneWidget, reason: 'g1 has three unread');
    expect(
      find.text('1 个群邀请 · 查看'),
      findsOneWidget,
      reason: 'Only group invitations count here',
    );
    expect(fixture.reads, contains('history:passive:g1'));

    await tester.tap(find.byKey(const Key('messages-filter-friends')));
    await _settle(tester);
    expect(find.text('北辰联合舰队'), findsNothing, reason: 'Friends hide groups');

    await tester.tap(find.byKey(const Key('messages-filter-groups')));
    await _settle(tester);
    expect(find.text('北辰联合舰队'), findsOneWidget);
    expect(find.byKey(const Key('messages-group-create')), findsOneWidget);

    await tester.tap(find.text('北辰联合舰队'));
    await _settle(tester);
    expect(groups.selected?.ref.key, 'g1');
    expect(fixture.reads, contains('history:g1'), reason: 'The full chat read');
    expect(find.text('群 3'), findsNothing, reason: 'Opening reads it');

    await tester.pumpWidget(const SizedBox());
    // Closing the bridge needs real async, outside the test clock.
    await tester.runAsync(() async {
      groups.dispose();
      await fixture.close();
    });
  });

  test(
    'the title bar count includes groups; a shown group counts nothing',
    () async {
      final fixture = _Host();
      final ledger = GroupUnreadLedger.of(fixture.session);
      final direct = ValueNotifier(2);
      final total = composeMessagesUnread(direct, null, groups: ledger)!;
      var changes = 0;
      total.addListener(() => changes++);
      SocialSpaceHistory history(int latest, int read) =>
          SocialSpaceHistory.fromJson({
            'generation': 4,
            'latestSequence': latest,
            'lastReadSequence': read,
            'messages': const [],
          });
      const g1 = (kind: SocialSpaceKind.group, key: 'g1');
      const p1 = (kind: SocialSpaceKind.party, key: 'p1');
      ledger.record(g1, history(5, 2));
      ledger.record(p1, history(9, 0));
      expect(
        total.value,
        5,
        reason: '2 private + 3 in the group; rooms never count',
      );
      expect(changes, greaterThan(0));
      ledger.showing(g1);
      expect(total.value, 2);
      ledger.record(g1, history(6, 2));
      expect(total.value, 2, reason: 'While shown it stays read');
      ledger.showing(null);
      ledger.retain(const []);
      expect(total.value, 2);
      await fixture.close();
    },
  );

  test(
    'a reminder opens its group once listed; an unknown one shows 群',
    () async {
      final fixture = _Host();
      final groups = MessageGroups(fixture.session);
      groups.openKey('g2');
      groups.setVisible(true);
      for (var i = 0; i < 40 && groups.selected == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(groups.selected?.ref.key, 'g2');
      groups.close();
      groups.openKey(null);
      expect(groups.filter, MessagesFilter.groups);
      groups.setVisible(false);
      groups.dispose();
      await fixture.close();
    },
  );

  testWidgets('R1 P1-1/P1-2: a narrow layout keeps the open group usable; '
      'hiding the page stops counting it as read', (tester) async {
    size(tester, const Size(600, 760));
    final fixture = _Host();
    final groups = MessageGroups(fixture.session);
    await tester.pumpWidget(
      app(
        MessageGroupsScope(
          groups: groups,
          child: DirectMessagesPage(
            createPort: ExampleDirectMessages.new,
            onBack: () {},
          ),
        ),
        AppearanceMode.dark,
      ),
    );
    await _settle(tester);
    await tester.tap(find.text('北辰联合舰队'));
    await _settle(tester);
    expect(groups.selected?.ref.key, 'g1');
    expect(
      groups.chat.usable,
      isTrue,
      reason: 'The chat holds the groups shown',
    );
    expect(fixture.reads, contains('history:g1'));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(groups.chat.usable, isFalse, reason: 'Hidden: nothing reads');
    groups.ledger.record(
      groups.selected!.ref,
      SocialSpaceHistory.fromJson({
        'generation': 4,
        'latestSequence': 9,
        'lastReadSequence': 4,
        'messages': const [],
      }),
    );
    expect(groups.unread, 5, reason: 'A hidden group counts its new messages');
    await tester.runAsync(() async {
      groups.dispose();
      await fixture.close();
    });
  });

  testWidgets('R3 P1: holds made during build notify after it (narrow '
      'cover, leave and return)', (tester) async {
    size(tester, const Size(600, 760));
    final fixture = _Host();
    final groups = MessageGroups(fixture.session);
    final navigator = GlobalKey<NavigatorState>();
    Widget page() => MaterialApp(
      navigatorKey: navigator,
      locale: const Locale('zh', 'CN'),
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [
        AppStringsDelegate(),
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: buildStarBridgeTheme(
        FutureRestraintStyle.resolve(AppearanceMode.dark),
        const Locale('zh', 'CN'),
      ),
      home: Scaffold(
        body: MessageGroupsScope(
          groups: groups,
          child: DirectMessagesPage(
            createPort: ExampleDirectMessages.new,
            onBack: () {},
          ),
        ),
      ),
    );
    await tester.pumpWidget(page());
    await _settle(tester);
    await tester.tap(find.text('北辰联合舰队'));
    await _settle(tester);
    expect(groups.chat.active, isTrue);
    unawaited(
      navigator.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const Scaffold()),
      ),
    );
    await _settle(tester);
    expect(tester.takeException(), isNull, reason: 'Covering the chat');
    navigator.currentState!.pop();
    await _settle(tester);
    expect(tester.takeException(), isNull, reason: 'Uncovering the chat');
    await tester.pumpWidget(const SizedBox());
    await _settle(tester);
    expect(groups.chat.active, isFalse);
    await tester.pumpWidget(page());
    await _settle(tester);
    expect(tester.takeException(), isNull, reason: 'Returning to Messages');
    expect(groups.chat.active, isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      groups.dispose();
      await fixture.close();
    });
  });

  testWidgets('R2 P1: a minimised window does not keep the open group read', (
    tester,
  ) async {
    size(tester, const Size(1100, 760));
    final fixture = _Host();
    final groups = MessageGroups(fixture.session);
    await tester.pumpWidget(
      app(
        MessageGroupsScope(
          groups: groups,
          child: DirectMessagesPage(
            createPort: ExampleDirectMessages.new,
            onBack: () {},
          ),
        ),
        AppearanceMode.dark,
      ),
    );
    await _settle(tester);
    await tester.tap(find.text('北辰联合舰队'));
    await _settle(tester);
    expect(groups.chat.active, isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    expect(groups.chat.active, isFalse, reason: 'Hidden: nothing reads');
    groups.ledger.record(
      groups.selected!.ref,
      SocialSpaceHistory.fromJson({
        'generation': 4,
        'latestSequence': 8,
        'lastReadSequence': 4,
        'messages': const [],
      }),
    );
    expect(groups.unread, 4, reason: 'New messages count while minimised');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(groups.chat.active, isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      groups.dispose();
      await fixture.close();
    });
  });

  test(
    'R1 P1-3: a reminder for a cached group waits until the page shows',
    () async {
      final fixture = _Host();
      final groups = MessageGroups(fixture.session);
      groups.setVisible(true);
      for (var i = 0; i < 40 && groups.groups.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      groups.setVisible(false);
      groups.openKey('g2');
      expect(groups.selected, isNull, reason: 'Not opened while hidden');
      const g2 = (kind: SocialSpaceKind.group, key: 'g2');
      groups.ledger.record(
        g2,
        SocialSpaceHistory.fromJson({
          'generation': 4,
          'latestSequence': 3,
          'lastReadSequence': 1,
          'messages': const [],
        }),
      );
      expect(groups.ledger.line(g2)?.unread, 2, reason: 'Not pinned at 0');
      groups.setVisible(true);
      for (var i = 0; i < 40 && groups.selected == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(groups.selected?.ref.key, 'g2', reason: 'Opened once shown');
      groups.setVisible(false);
      groups.dispose();
      await fixture.close();
    },
  );

  test('nothing is read while the page is hidden; the filter rules', () async {
    final fixture = _Host();
    final groups = MessageGroups(fixture.session);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(fixture.reads, isEmpty);
    expect(groups.includes('friend'), isTrue);
    groups.setFilter(MessagesFilter.trade);
    expect(groups.includes('friend'), isFalse);
    expect(groups.includes('trade'), isTrue);
    expect(groups.showsGroups, isFalse);
    groups.setFilter(MessagesFilter.groups);
    expect(groups.includes('trade'), isFalse);
    expect(groups.showsGroups, isTrue);
    groups.dispose();
    await fixture.close();
  });
}
