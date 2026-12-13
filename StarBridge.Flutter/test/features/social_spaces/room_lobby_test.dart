import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_core_rooms_page.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_select_form_field.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';
import 'package:starbridge_flutter/features/common/user_avatar_menu.dart';
import 'package:starbridge_flutter/features/common/user_interaction.dart';
import 'package:starbridge_flutter/features/common/user_profile_page.dart';
import 'package:starbridge_flutter/features/social_spaces/lobby/space_avatar.dart';
import 'package:starbridge_flutter/features/social_spaces/bridge_social_spaces.dart';
import 'package:starbridge_flutter/features/social_spaces/lobby/bridge_room_lobby.dart';
import 'package:starbridge_flutter/features/social_spaces/lobby/lobby_room_card.dart';
import 'package:starbridge_flutter/features/social_spaces/social_spaces_page.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_connection.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';
import 'package:starbridge_flutter/platform/window/menu_bridge_relay_names.dart';
import 'package:starbridge_flutter/platform/window/native_viewport_visibility.dart';

import '../../_support/official_fleet_motion_helpers.dart';
import '../../design_system/interaction/interaction_batch3ap_flows_test.dart'
    show Avatar;
import '../friends/user_interaction_test.dart' show MenuPort;

const _mine = '0000000000000000000000000000000a';
const _direct = '0000000000000000000000000000000b';
const _approval = '0000000000000000000000000000000c';
const _forever = '0000000000000000000000000000000d';
const _version = 'a1b2c3d4e5f60718293a4b5c6d7e8f90';
const _owner = BridgeAccountContext(
  environment: 'test',
  authority: 'scm',
  subject: 'lobby-fixture',
);

Map<String, Object?> lobbyRoom(
  String key,
  String name, {
  String admission = 'direct',
  String? expiresAt = '2026-12-30T12:00:00Z',
  List<String> gameplay = const ['combat'],
  int members = 2,
}) => {
  'spaceKey': key,
  'name': name,
  'ownerDisplayName': name == '隐身房' ? '' : '舰长$name',
  'ownerAvatar': null,
  'memberCount': members,
  'capacity': 8,
  'admission': admission,
  'eligibility': 'everyone',
  'gameplayTagIds': gameplay,
  'contextTagIds': const <String>[],
  'tagCatalogVersion': 1,
  'language': 'zh-CN',
  'voice': 'optional',
  'recruitmentClosesAt': null,
  'expiresAt': expiresAt,
  'updatedAt': '2026-11-29T10:00:00Z',
};

Map<String, Object?> coreSpace(String key, String name, {bool mine = true}) => {
  'kind': 'PARTY',
  'spaceKey': key,
  'isOwner': mine,
  'name': name,
  'description': '',
  'joinMode': 'INVITE_ONLY',
  'capacity': 8,
  'expiresAt': '2026-12-30T12:00:00Z',
  'createdAt': '2026-11-26T12:00:00Z',
};

typedef Reply = ({Object? data, String? error, int? retryAfter});

/// A Host that answers lobby and Core requests from [handlers].
final class LobbyFixture {
  LobbyFixture({bool lobby = true, this.includeBlockedMember = false}) {
    final pair = InMemoryBridgeConnection.createPair();
    host = pair.host;
    session = BridgeClientSession(
      connection: pair.client,
      sessionGeneration: 4,
    );
    session.acceptHostCapabilities([
      BridgeSocialSpaces.capability,
      if (lobby) BridgeRoomLobby.capability,
    ]);
    _requests = host.incoming.listen((request) {
      requests.add(request);
      if (request.name == 'account.getCurrent') {
        final gate = accountGate;
        accountGate = null;
        if (gate != null) {
          unawaited(gate.future.then((_) => _replyAccount(request)));
        } else {
          _replyAccount(request);
        }
        return;
      }
      final operation = request.payload['operation'] as String?;
      final handler =
          handlers[request.name] ?? handlers['${request.name}:$operation'];
      if (handler != null) {
        _send(request, handler(request));
        return;
      }
      _send(request, (data: _core(request), error: null, retryAfter: null));
    });
  }

  Completer<void>? accountGate;
  final bool includeBlockedMember;

  void _replyAccount(BridgeEnvelope request) {
    _send(request, (data: null, error: null, retryAfter: null), account: true);
  }

  late final BridgeConnection host;
  late final BridgeClientSession session;
  late final StreamSubscription<BridgeEnvelope> _requests;
  final requests = <BridgeEnvelope>[];
  final handlers = <String, Reply Function(BridgeEnvelope)>{};
  final joinedKeys = <String>{};

  List<BridgeEnvelope> named(String name) =>
      requests.where((request) => request.name == name).toList();

  Object? _core(BridgeEnvelope request) {
    final fields = request.payload;
    return switch (fields['operation']) {
      'list' => {
        'items': [
          coreSpace(_mine, '我的训练房'),
          for (final key in joinedKeys) coreSpace(key, '加入的房间', mine: false),
        ],
        'nextAfter': null,
      },
      'get' => coreSpace(fields['spaceKey'] as String, '加入的房间', mine: false),
      'history' => {
        'generation': request.sessionGeneration,
        'conversationId': 12,
        'messages': const [],
        'latestSequence': 0,
        'lastReadSequence': 0,
      },
      'members' => [
        {
          'isSelf': true,
          'membershipVersion': '0000000000000000000000000000000b',
          'isOwner': true,
          'onlineInRoom': true,
        },
        {
          'isSelf': false,
          'memberRef': 'peer-ref',
          'profileRef': 'cccccccccccccccccccccccccccccccc',
          'membershipVersion': '0000000000000000000000000000001c',
          'isOwner': false,
          'name': '远航者',
          'avatar': 'https://images.example.test/a.png',
        },
        if (includeBlockedMember)
          {
            'isSelf': false,
            'membershipVersion': '0000000000000000000000000000002d',
            'name': '静音飞行员',
          },
      ],
      'apply' => {
        'id': 99,
        'kind': 'APPLY',
        'state': 'PENDING',
        'createdAt': '2026-11-29T12:00:00Z',
        'expiresAt': '2026-11-30T12:00:00Z',
      },
      'deactivate' => true,
      'create' => coreSpace(_direct, fields['name'] as String),
      'update' => coreSpace(_mine, fields['name'] as String),
      _ => throw StateError(
        'Unexpected frame ${request.name} ${fields['operation']}',
      ),
    };
  }

  void _send(BridgeEnvelope request, Reply reply, {bool account = false}) {
    final error = reply.error;
    unawaited(
      host.send(
        BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'response',
          name: request.name,
          correlationId: request.correlationId,
          sessionGeneration: request.sessionGeneration,
          accountContext: _owner,
          status: error == null ? 'ok' : 'error',
          error: error == null
              ? null
              : BridgeErrorBody(
                  code: error,
                  message: 'Fixture',
                  retryable: false,
                ),
          payload: {
            'schemaVersion': 1,
            if (account) 'state': 'signedIn',
            if (!account && error == null) 'data': reply.data,
            if (reply.retryAfter != null) 'retryAfterSeconds': reply.retryAfter,
          },
        ),
      ),
    );
  }

  Future<void> close() async {
    await _requests.cancel();
    await session.close();
    await host.close();
  }
}

Reply ok(Object? data) => (data: data, error: null, retryAfter: null);
Reply fail(String code, {int? retryAfter}) =>
    (data: null, error: 'roomLobby.$code', retryAfter: retryAfter);

Reply rooms(List<Map<String, Object?>> items) =>
    ok({'items': items, 'nextCursor': null});

Future<void> open(
  WidgetTester tester,
  LobbyFixture fixture, {
  Size view = const Size(1280, 880),
  UserPageNavigation? navigation,
}) async {
  size(tester, view);
  final page = scopedApp(
    NativeViewportScope(
      active: true,
      child: SocialSpacesPage(session: fixture.session),
    ),
    InteractionSuite.standard,
  );
  await tester.pumpWidget(
    navigation == null
        ? page
        : UserInteractionScope(
            navigation: navigation,
            port: Avatar(),
            child: page,
          ),
  );
  await tester.pumpAndSettle();
}

Future<void> toLobby(WidgetTester tester) async {
  await tester.tap(find.text('大厅'));
  await tester.pumpAndSettle();
}

Future<void> finish(WidgetTester tester, LobbyFixture fixture) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pumpAndSettle();
  await tester.runAsync(fixture.close);
}

void main() {
  final ownerRef = 'b' * 32;

  test('lobby rooms parse only usable owner refs', () {
    final row = lobbyRoom(_direct, '已在房');
    expect(LobbyRoom.fromJson(row).ownerRef, isNull);
    for (final invalid in [
      null,
      12,
      '',
      '   ',
      'b' * 33,
      'abc',
      'B' * 32,
      'g' * 32,
    ]) {
      row['ownerRef'] = invalid;
      expect(LobbyRoom.fromJson(row).ownerRef, isNull);
    }
    row['ownerRef'] = ownerRef;
    expect(LobbyRoom.fromJson(row).ownerRef, ownerRef);
  });

  testWidgets(
    'linked lobby owner opens only the profile inside a tappable card',
    (tester) async {
      final port = MenuPort();
      addTearDown(port.close);
      final opened = <Map<String, Object?>>[];
      final navigation = UserPageNavigation()
        ..open = (context, builder, _) async {
          final page = builder(context) as UserProfilePage;
          opened.add(page.target.payload);
        };
      var roomOpens = 0;
      void openRoom() => roomOpens++;
      Widget card({String? reference}) {
        final row = lobbyRoom(_direct, '已在房');
        if (reference != null) row['ownerRef'] = reference;
        return scopedApp(
          UserInteractionScope(
            port: port,
            navigation: navigation,
            child: InkWell(
              onTap: openRoom,
              child: LobbyRoomCard(
                room: LobbyRoom.fromJson(row),
                joined: true,
                joining: false,
                onJoin: null,
                onOpen: openRoom,
              ),
            ),
          ),
          InteractionSuite.standard,
        );
      }

      final anchor = find.byKey(const Key('user-avatar-menu-anchor'));
      await tester.pumpWidget(card(reference: ownerRef));
      await tester.pumpAndSettle();
      expect(anchor, findsOneWidget);
      await tester.tap(find.text('舰长已在房'));
      await tester.pumpAndSettle();
      expect(opened, [
        {'source': 'market', 'reference': ownerRef, 'query': ''},
      ]);
      expect(roomOpens, 0);

      await tester.tap(find.text('已在房').first);
      await tester.pumpAndSettle();
      expect(roomOpens, 1);

      await tester.pumpWidget(card());
      await tester.pumpAndSettle();
      expect(anchor, findsNothing);
      final plainName = find.text('房主 · 舰长已在房');
      expect(plainName, findsOneWidget);
      await tester.tap(plainName);
      await tester.pumpAndSettle();
      expect(opened, hasLength(1));
      expect(roomOpens, 2);
      await tester.pumpWidget(const SizedBox());
    },
  );

  group('bridge', () {
    test(
      'a room that never expires parses; join keeps the string version',
      () async {
        final fixture = LobbyFixture();
        addTearDown(fixture.close);
        fixture.handlers['roomLobby.discover'] = (_) =>
            rooms([lobbyRoom(_forever, '永久房', expiresAt: null)]);
        fixture.handlers['roomLobby.join'] = (_) =>
            ok({'spaceKey': _forever, 'membershipVersion': _version});
        final lobby = BridgeRoomLobby(fixture.session);

        final page = await lobby.discover();
        expect(page.rooms.single.expiresAt, isNull);
        expect(page.rooms.single.key, _forever);
        expect(await lobby.join(_forever), _version);
        expect(fixture.named('roomLobby.join').single.payload, {
          'schemaVersion': 1,
          'spaceKey': _forever,
        });
      },
    );

    test('errors lose their prefix and keep Retry-After', () async {
      final fixture = LobbyFixture();
      addTearDown(fixture.close);
      fixture.handlers['roomLobby.discover'] = (_) =>
          fail('rate_limited', retryAfter: 9);
      fixture.handlers['roomLobby.listingRead'] = (_) =>
          fail('listing_not_found');
      final lobby = BridgeRoomLobby(fixture.session);

      await expectLater(
        lobby.discover(),
        throwsA(
          isA<LobbyFailure>()
              .having((failure) => failure.code, 'code', 'rate_limited')
              .having(
                (failure) => failure.retryAfter,
                'retryAfter',
                const Duration(seconds: 9),
              ),
        ),
      );
      expect(
        await lobby.readListing(_mine),
        isNull,
        reason: 'Never listed: defaults',
      );
    });

    test('a Host without the lobby sends nothing', () async {
      final fixture = LobbyFixture(lobby: false);
      addTearDown(fixture.close);
      await expectLater(
        BridgeRoomLobby(fixture.session).discover(),
        throwsA(
          isA<LobbyFailure>().having((f) => f.code, 'code', 'unavailable'),
        ),
      );
      expect(fixture.requests, isEmpty);
    });
  });

  testWidgets(
    'the lobby tab lists rooms; a never-expiring room shows no expiry',
    (tester) async {
      final fixture = LobbyFixture();
      fixture.joinedKeys.add(_direct);
      fixture.handlers['roomLobby.discover'] = (_) => rooms([
        lobbyRoom(_forever, '永久房', expiresAt: null),
        lobbyRoom(_direct, '已在房'),
        lobbyRoom(_approval, '审批房', admission: 'approval'),
        lobbyRoom('0000000000000000000000000000000e', '隐身房'),
      ]);
      await open(tester, fixture);
      expect(
        fixture.named('roomLobby.discover'),
        isEmpty,
        reason: 'Hidden lobby never reads',
      );

      await toLobby(tester);
      expect(fixture.named('roomLobby.discover'), hasLength(1));
      expect(
        find.byKey(const ValueKey('lobby-room-$_forever')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('lobby-open-$_direct')),
        findsOneWidget,
        reason: 'Joined',
      );
      expect(find.text('申请'), findsOneWidget);
      expect(find.text('房主 · 房主资料未公开'), findsOneWidget);
      expect(find.textContaining('到期'), findsNothing);
      await finish(tester, fixture);
    },
  );

  testWidgets(
    'a 503 lobby says unavailable, never empty; an empty one says empty',
    (tester) async {
      final fixture = LobbyFixture();
      fixture.handlers['roomLobby.discover'] = (_) =>
          fail('room_service_unavailable');
      await open(tester, fixture);
      await toLobby(tester);
      expect(find.text('大厅暂时不可用。'), findsOneWidget);
      expect(find.text('大厅里暂时没有房间。'), findsNothing);

      fixture.handlers['roomLobby.discover'] = (_) => rooms(const []);
      await tester.tap(find.byKey(const Key('lobby-retry')));
      await tester.pumpAndSettle();
      expect(find.text('大厅里暂时没有房间。'), findsOneWidget);
      await finish(tester, fixture);
    },
  );

  testWidgets('a 429 turns refresh off for its Retry-After', (tester) async {
    final fixture = LobbyFixture();
    fixture.handlers['roomLobby.discover'] = (_) =>
        fail('rate_limited', retryAfter: 30);
    await open(tester, fixture);
    await toLobby(tester);
    expect(find.text('操作太频繁，请稍后再试。'), findsOneWidget);
    await tester.tap(find.byKey(const Key('lobby-refresh')));
    await tester.pumpAndSettle();
    expect(
      fixture.named('roomLobby.discover'),
      hasLength(1),
      reason: 'No reread while cooling down',
    );
    await tester.pump(const Duration(seconds: 31));
    await finish(tester, fixture);
  });

  testWidgets('joining a direct room opens it in my rooms', (tester) async {
    final fixture = LobbyFixture();
    fixture.handlers['roomLobby.discover'] = (_) =>
        rooms([lobbyRoom(_forever, '永久房', expiresAt: null)]);
    fixture.handlers['roomLobby.join'] = (request) {
      fixture.joinedKeys.add(_forever);
      return ok({'spaceKey': _forever, 'membershipVersion': _version});
    };
    await open(tester, fixture);
    await toLobby(tester);
    await tester.tap(find.byKey(const ValueKey('lobby-join-$_forever')));
    await tester.pumpAndSettle();

    expect(fixture.named('roomLobby.join'), hasLength(1));
    expect(
      fixture.requests.any(
        (r) => r.name == 'socialSpaces.read' && r.payload['operation'] == 'get',
      ),
      isTrue,
    );
    expect(
      find.byKey(const Key('lobby-list')),
      findsNothing,
      reason: 'Back on my rooms',
    );
    expect(find.text('加入的房间'), findsWidgets);
    await finish(tester, fixture);
  });

  testWidgets('approval rooms and approval_required go to Core applications', (
    tester,
  ) async {
    final fixture = LobbyFixture();
    fixture.handlers['roomLobby.discover'] = (_) => rooms([
      lobbyRoom(_approval, '审批房', admission: 'approval'),
      lobbyRoom(_direct, '后改审批'),
    ]);
    fixture.handlers['roomLobby.join'] = (_) => fail('approval_required');
    await open(tester, fixture);
    await toLobby(tester);

    await tester.tap(find.byKey(const ValueKey('lobby-join-$_approval')));
    await tester.pumpAndSettle();
    expect(
      fixture.named('roomLobby.join'),
      hasLength(1),
      reason: 'Java decides first, approval rooms included',
    );
    expect(find.text('已提交申请，等房主审批。'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('lobby-join-$_direct')));
    await tester.pumpAndSettle();
    final applies = fixture.requests
        .where(
          (r) =>
              r.name == 'socialSpaces.write' &&
              r.payload['operation'] == 'apply',
        )
        .map((r) => r.payload['spaceKey'])
        .toList();
    expect(applies, [_approval, _direct]);
    await finish(tester, fixture);
  });

  testWidgets('an unknown join outcome is not resent; failures say why', (
    tester,
  ) async {
    final fixture = LobbyFixture();
    fixture.handlers['roomLobby.discover'] = (_) =>
        rooms([lobbyRoom(_direct, '满员房')]);
    fixture.handlers['roomLobby.join'] = (_) => fail('outcome_unknown');
    await open(tester, fixture);
    await toLobby(tester);
    await tester.tap(find.byKey(const ValueKey('lobby-join-$_direct')));
    await tester.pumpAndSettle();
    expect(fixture.named('roomLobby.join'), hasLength(1));
    expect(find.text('不确定是否成功，正在刷新你的房间。'), findsOneWidget);

    for (final (code, text) in [
      ('room_full', '房间已满。'),
      ('friends_only', '这个房间只限房主的好友加入。'),
      ('room_service_unavailable', '暂时无法加入，请稍后再试。'),
    ]) {
      fixture.handlers['roomLobby.join'] = (_) => fail(code);
      await tester.tap(find.byKey(const ValueKey('lobby-join-$_direct')));
      await tester.pumpAndSettle();
      expect(find.text(text), findsOneWidget, reason: code);
    }
    await finish(tester, fixture);
  });

  testWidgets('search filters locally without another read', (tester) async {
    final fixture = LobbyFixture();
    fixture.handlers['roomLobby.discover'] = (_) =>
        rooms([lobbyRoom(_direct, '赏金猎人'), lobbyRoom(_approval, '采矿小队')]);
    await open(tester, fixture);
    await toLobby(tester);
    await tester.enterText(find.byKey(const Key('lobby-search')), '采矿');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('lobby-room-$_approval')), findsOneWidget);
    expect(find.byKey(const ValueKey('lobby-room-$_direct')), findsNothing);
    expect(fixture.named('roomLobby.discover'), hasLength(1));
    await tester.enterText(find.byKey(const Key('lobby-search')), '没有这个');
    await tester.pumpAndSettle();
    expect(find.text('没有符合筛选的房间。'), findsOneWidget);
    await finish(tester, fixture);
  });

  testWidgets('filtered empty lobby can load a matching next page', (
    tester,
  ) async {
    final fixture = LobbyFixture();
    fixture.handlers['roomLobby.discover'] = (request) =>
        request.payload['cursor'] == 'next-page'
        ? rooms([lobbyRoom(_approval, '采矿小队')])
        : ok({
            'items': [lobbyRoom(_direct, '赏金猎人')],
            'nextCursor': 'next-page',
          });
    await open(tester, fixture);
    await toLobby(tester);
    await tester.enterText(find.byKey(const Key('lobby-search')), '采矿');
    await tester.pumpAndSettle();
    expect(find.text('已加载的房间中没有符合筛选的房间。'), findsOneWidget);
    await tester.tap(find.byKey(const Key('lobby-more')));
    await tester.pumpAndSettle();
    expect(
      fixture.named('roomLobby.discover').last.payload['cursor'],
      'next-page',
    );
    expect(find.byKey(const ValueKey('lobby-room-$_approval')), findsOneWidget);
    expect(find.byKey(const ValueKey('lobby-room-$_direct')), findsNothing);
    await finish(tester, fixture);
  });

  group('the old room dialog over Core and the lobby (D435)', () {
    Map<String, Object?> listing({
      String voice = 'suggested',
      String language = 'zh-en',
    }) => {
      'public': true,
      'admission': 'approval',
      'eligibility': 'friends',
      'gameplayTagIds': ['combat'],
      'contextTagIds': const <String>[],
      'tagCatalogVersion': 1,
      'language': language,
      'voice': voice,
      'recruitmentClosesAt': null,
      'spaceKey': _mine,
      'updatedAt': '2026-11-29T12:00:00Z',
    };

    Future<void> openSettings(WidgetTester tester, LobbyFixture fixture) async {
      fixture.handlers['roomLobby.discover'] = (_) => rooms(const []);
      await open(tester, fixture, view: const Size(1280, 1100));
      await tester.tap(
        find.byKey(
          const ValueKey((
            'social-space-row',
            (kind: SocialSpaceKind.party, key: _mine),
          )),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('social-spaces-settings')));
      await tester.pumpAndSettle();
    }

    StarBridgeSwitch tile(WidgetTester tester, String key) =>
        tester.widget<StarBridgeSwitch>(find.byKey(Key(key)));

    List<BridgeEnvelope> core(LobbyFixture fixture, String operation) => fixture
        .requests
        .where(
          (r) =>
              r.name == 'socialSpaces.write' &&
              r.payload['operation'] == operation,
        )
        .toList();

    StarBridgeSelectFormField<T> field<T>(WidgetTester tester, String name) =>
        tester.widget<StarBridgeSelectFormField<T>>(
          find.byWidgetPredicate(
            (widget) =>
                widget is StarBridgeSelectFormField<T> &&
                widget.controlKey == Key('space-room-$name'),
          ),
        );

    StarBridgeActionButton action(WidgetTester tester, String name) =>
        tester.widget<StarBridgeActionButton>(
          find.byWidgetPredicate(
            (widget) =>
                widget is StarBridgeActionButton &&
                widget.controlKey == Key('space-room-$name'),
          ),
        );

    Future<void> choose(WidgetTester tester, String name, String label) async {
      final control = find.byKey(Key('space-room-$name'));
      await tester.ensureVisible(control);
      await tester.tap(control);
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    testWidgets('account change while a draft is open blocks Core and lobby', (
      tester,
    ) async {
      final fixture = LobbyFixture();
      fixture.handlers['roomLobby.discover'] = (_) => rooms(const []);
      await open(tester, fixture, view: const Size(1280, 1100));
      await tester.tap(find.byKey(const Key('social-spaces-create')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('space-room-title')),
        '原账号草稿',
      );
      fixture.session.advanceGeneration(fixture.session.activeGeneration + 1);
      await tester.pumpAndSettle();

      expect(find.text('账号已切换，请关闭后重新打开'), findsOneWidget);
      expect(action(tester, 'submit').onActivate, isNull);
      expect(action(tester, 'cancel').onActivate, isNotNull);
      expect(core(fixture, 'create'), isEmpty);
      expect(fixture.named('roomLobby.listing'), isEmpty);
      await tester.tap(find.byKey(const Key('space-room-cancel')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('space-room-title')), findsNothing);
      await finish(tester, fixture);
    });

    testWidgets('scope change during Core preflight unlocks the dialog', (
      tester,
    ) async {
      final fixture = LobbyFixture();
      fixture.handlers['roomLobby.discover'] = (_) => rooms(const []);
      await open(tester, fixture, view: const Size(1280, 1100));
      await tester.tap(find.byKey(const Key('social-spaces-create')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('space-room-title')),
        '等待账号确认的新房',
      );
      await choose(tester, 'eligibility', '仅限邀请');
      final gate = fixture.accountGate = Completer<void>();
      action(tester, 'submit').onActivate!(InteractionSource.programmatic);
      await tester.pump();
      expect(
        fixture.accountGate,
        isNull,
        reason: 'Core preflight reached Host',
      );
      expect(action(tester, 'cancel').onActivate, isNull);
      expect(core(fixture, 'create'), isEmpty);

      await fixture.host.send(
        BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'event',
          name: 'account.changed',
          sessionGeneration: fixture.session.activeGeneration,
          sequence: 1,
          payload: const {'schemaVersion': 1},
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('账号已切换，请关闭后重新打开'), findsOneWidget);
      expect(action(tester, 'cancel').onActivate, isNotNull);
      gate.complete();
      await tester.pumpAndSettle();
      expect(core(fixture, 'create'), isEmpty);
      expect(fixture.named('roomLobby.listing'), isEmpty);
      await finish(tester, fixture);
    });

    testWidgets('a stored listing fills the old fields one to one', (
      tester,
    ) async {
      final fixture = LobbyFixture();
      fixture.handlers['socialSpaces.read:list'] = (_) => ok({
        'items': [
          {
            ...coreSpace(_mine, '我的训练房'),
            'expiresAt': DateTime.now()
                .toUtc()
                .add(const Duration(days: 2))
                .toIso8601String(),
          },
        ],
        'nextAfter': null,
      });
      fixture.handlers['roomLobby.listingRead'] = (_) =>
          ok({...listing(), 'public': false});
      fixture.handlers['roomLobby.listing'] = (request) => ok({
        ...(request.payload['listing'] as Map).cast<String, Object?>(),
        'spaceKey': _mine,
        'updatedAt': '2026-11-29T12:00:00Z',
      });
      await openSettings(tester, fixture);
      expect(find.text('建议语音'), findsOneWidget);
      expect(find.text('中文 / English'), findsOneWidget);
      expect(find.text('需要申请'), findsOneWidget);
      final public = tile(tester, 'space-room-public');
      expect(public.value, isFalse);
      public.onChanged!(true);
      await tester.pump();
      await tester.tap(find.byKey(const Key('space-room-submit')));
      await tester.pumpAndSettle();

      final update = core(fixture, 'update').single.payload;
      expect(update['joinMode'], 'APPROVAL');
      expect(
        update['ttlHours'],
        24,
        reason: 'As the old dialog says, saving restarts auto-disband',
      );
      final sent =
          fixture.named('roomLobby.listing').single.payload['listing'] as Map;
      expect(sent['voice'], 'suggested', reason: 'No lossy mapping');
      expect(sent['language'], 'zh-en', reason: 'No lossy mapping');
      expect(sent['eligibility'], 'friends');
      expect(sent['gameplayTagIds'], ['combat']);
      expect(sent.keys.toSet(), {
        'public',
        'admission',
        'eligibility',
        'gameplayTagIds',
        'contextTagIds',
        'tagCatalogVersion',
        'language',
        'voice',
        'recruitmentClosesAt',
      });
      await finish(tester, fixture);
    });

    testWidgets(
      'an unreadable listing greys the lobby fields; the room saves',
      (tester) async {
        final fixture = LobbyFixture();
        fixture.handlers['socialSpaces.read:list'] = (_) => ok({
          'items': [
            {...coreSpace(_mine, '我的训练房'), 'joinMode': 'APPROVAL'},
          ],
          'nextAfter': null,
        });
        fixture.handlers['roomLobby.listingRead'] = (_) =>
            fail('room_service_unavailable');
        await openSettings(tester, fixture);
        final public = tile(tester, 'space-room-public');
        expect(public.onChanged, isNull);
        expect(public.label, contains('暂时读不到大厅设置'));
        expect(public.value, isFalse);
        for (final name in ['admission', 'eligibility', 'voice', 'language']) {
          final select = field<String>(tester, name);
          expect(select.onChanged, isNull);
          expect(select.decoration.labelText, contains('暂时读不到大厅设置'));
        }
        expect(field<int>(tester, 'recruitment').onChanged, isNull);
        expect(action(tester, 'tags').onActivate, isNull);
        await tester.tap(find.byKey(const Key('space-room-submit')));
        await tester.pumpAndSettle();
        expect(core(fixture, 'update'), hasLength(1));
        expect(
          core(fixture, 'update').single.payload['joinMode'],
          'APPROVAL',
          reason:
              'The Host requires joinMode. Preserve the original Core value.',
        );
        expect(fixture.named('roomLobby.listing'), isEmpty);
        await finish(tester, fixture);
      },
    );

    final legacyListing = {
      ...listing(),
      'gameplayTagIds': ['combat', 'FUTURE-gameplay'],
      'contextTagIds': ['FUTURE-context'],
      'tagCatalogVersion': 2,
      'recruitmentClosesAt': '2020-12-20T12:23:45.000Z',
    };

    testWidgets('name-only update skips the unchanged legacy listing', (
      tester,
    ) async {
      final fixture = LobbyFixture();
      fixture.handlers['roomLobby.listingRead'] = (_) => ok(legacyListing);
      await openSettings(tester, fixture);
      expect(find.text('已截止'), findsOneWidget);
      expect(find.textContaining('FUTURE-'), findsNothing);
      await tester.enterText(find.byKey(const Key('space-room-title')), '新房间名');
      await tester.tap(find.byKey(const Key('space-room-submit')));
      await tester.pumpAndSettle();
      expect(core(fixture, 'update').single.payload['name'], '新房间名');
      expect(fixture.named('roomLobby.listing'), isEmpty);
      await finish(tester, fixture);
    });

    testWidgets(
      'changing language preserves the expired deadline and unknown tags',
      (tester) async {
        final fixture = LobbyFixture();
        fixture.handlers['roomLobby.listingRead'] = (_) => ok(legacyListing);
        fixture.handlers['roomLobby.listing'] = (request) =>
            ok(request.payload['listing']);
        await openSettings(tester, fixture);
        await choose(tester, 'language', '不限');
        await tester.tap(find.byKey(const Key('space-room-submit')));
        await tester.pumpAndSettle();

        final sent =
            fixture.named('roomLobby.listing').single.payload['listing'] as Map;
        expect(sent['language'], 'any');
        for (final key in [
          'gameplayTagIds',
          'contextTagIds',
          'tagCatalogVersion',
          'recruitmentClosesAt',
        ]) {
          expect(sent[key], legacyListing[key]);
        }
        await finish(tester, fixture);
      },
    );

    testWidgets('a failed publish keeps the room and says so', (tester) async {
      final fixture = LobbyFixture();
      fixture.handlers['roomLobby.listingRead'] = (_) => ok(listing());
      fixture.handlers['roomLobby.listing'] = (_) => fail('listing_limit');
      await openSettings(tester, fixture);
      await choose(tester, 'language', 'English');
      await tester.tap(find.byKey(const Key('space-room-submit')));
      await tester.pumpAndSettle();
      expect(core(fixture, 'update'), hasLength(1));
      expect(find.text('一个账号同时只能公开一个房间。'), findsOneWidget);
      expect(find.byKey(const Key('space-room-title')), findsOneWidget);
      expect(find.text('English'), findsOneWidget);
      expect(action(tester, 'cancel').onActivate, isNotNull);
      final first = fixture.named('roomLobby.listing').single.payload;
      fixture.handlers['roomLobby.listing'] = (request) =>
          ok(request.payload['listing']);
      await tester.tap(find.text('重试发布'));
      await tester.pumpAndSettle();
      expect(core(fixture, 'update'), hasLength(1));
      final attempts = fixture.named('roomLobby.listing');
      expect(attempts, hasLength(2));
      expect(attempts.last.payload, first);
      expect(find.byKey(const Key('space-room-title')), findsNothing);
      await finish(tester, fixture);
    });

    for (final (code, text) in const [
      ('insufficient_scope', '需要更新 SCM 授权后才能发布到大厅。'),
      ('invalid_request', '大厅不接受这份登记，请检查标签和招募时长。'),
    ]) {
      testWidgets('a $code publish says why', (tester) async {
        final fixture = LobbyFixture();
        fixture.handlers['roomLobby.listingRead'] = (_) => ok(listing());
        fixture.handlers['roomLobby.listing'] = (_) => fail(code);
        await openSettings(tester, fixture);
        await choose(tester, 'language', 'English');
        await tester.tap(find.byKey(const Key('space-room-submit')));
        await tester.pumpAndSettle();
        expect(find.text(text), findsOneWidget);
        await finish(tester, fixture);
      });
    }

    testWidgets('an unreadable put reply is read back before another write', (
      tester,
    ) async {
      final fixture = LobbyFixture();
      fixture.handlers['roomLobby.listingRead'] = (_) => ok(listing());
      fixture.handlers['roomLobby.listing'] = (request) {
        final saved = request.payload['listing'];
        fixture.handlers['roomLobby.listingRead'] = (_) => ok(saved);
        return ok(null);
      };
      await openSettings(tester, fixture);
      await choose(tester, 'language', 'English');
      await tester.tap(find.byKey(const Key('space-room-submit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('space-room-error')), findsOneWidget);
      await tester.tap(find.text('重试发布'));
      await tester.pumpAndSettle();
      expect(fixture.named('roomLobby.listing'), hasLength(1));
      expect(fixture.named('roomLobby.listingRead'), hasLength(2));
      expect(find.byKey(const Key('space-room-title')), findsNothing);
      await finish(tester, fixture);
    });

    testWidgets('unknown publish outcome is read back before another write', (
      tester,
    ) async {
      final fixture = LobbyFixture();
      fixture.handlers['roomLobby.listingRead'] = (_) => ok(listing());
      fixture.handlers['roomLobby.listing'] = (request) {
        final saved = request.payload['listing'];
        fixture.handlers['roomLobby.listingRead'] = (_) => ok(saved);
        return fail('outcome_unknown');
      };
      await openSettings(tester, fixture);
      await choose(tester, 'language', 'English');
      await tester.tap(find.byKey(const Key('space-room-submit')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('space-room-error')), findsOneWidget);
      await tester.tap(find.text('重试发布'));
      await tester.pumpAndSettle();

      expect(fixture.named('roomLobby.listingRead'), hasLength(2));
      expect(fixture.named('roomLobby.listing'), hasLength(1));
      expect(core(fixture, 'update'), hasLength(1));
      expect(find.byKey(const Key('space-room-title')), findsNothing);
      await finish(tester, fixture);
    });

    testWidgets('failed removal says so and can retry only the removal', (
      tester,
    ) async {
      final fixture = LobbyFixture();
      fixture.handlers['roomLobby.listingRead'] = (_) => ok(listing());
      fixture.handlers['roomLobby.listing'] = (_) => fail('not_owner');
      await openSettings(tester, fixture);
      await choose(tester, 'eligibility', '仅限邀请');
      await tester.tap(find.byKey(const Key('space-room-submit')));
      await tester.pumpAndSettle();

      expect(find.text('只有房主能修改大厅登记。'), findsOneWidget);
      expect(
        fixture.named('roomLobby.listing').single.payload['operation'],
        'delete',
      );
      fixture.handlers['roomLobby.listing'] = (_) => ok(null);
      await tester.tap(find.text('重试撤下'));
      await tester.pumpAndSettle();
      expect(core(fixture, 'update').single.payload['joinMode'], 'INVITE_ONLY');
      expect(
        fixture.named('roomLobby.listing').map((r) => r.payload['operation']),
        ['delete', 'delete'],
      );
      expect(find.byKey(const Key('space-room-title')), findsNothing);
      await finish(tester, fixture);
    });

    testWidgets('creating: no tags blocks publishing; invite only stays out', (
      tester,
    ) async {
      final fixture = LobbyFixture();
      fixture.handlers['roomLobby.discover'] = (_) => rooms(const []);
      await open(tester, fixture, view: const Size(1280, 1100));
      await tester.tap(find.byKey(const Key('social-spaces-create')));
      await tester.pumpAndSettle();
      final password = tile(tester, 'space-room-password');
      expect(password.onChanged, isNull, reason: 'No 0.7.4 backend: greyed');
      expect(password.label, contains('0.7.4 暂不支持房间密码'));

      await tester.enterText(find.byKey(const Key('space-room-title')), '新房');
      await tester.tap(find.byKey(const Key('space-room-submit')));
      await tester.pumpAndSettle();
      expect(core(fixture, 'create'), isEmpty, reason: 'Publishing needs tags');
      expect(find.byKey(const Key('space-room-error')), findsOneWidget);

      await choose(tester, 'admission', '需要申请');
      await choose(tester, 'eligibility', '仅限邀请');
      for (final name in ['admission', 'voice', 'language']) {
        final select = field<String>(tester, name);
        expect(select.onChanged, isNull);
        expect(select.decoration.labelText, contains('仅限邀请的房间不会出现在大厅'));
      }
      expect(field<String>(tester, 'eligibility').onChanged, isNotNull);
      expect(field<int>(tester, 'recruitment').onChanged, isNull);
      expect(action(tester, 'tags').onActivate, isNull);
      final public = tile(tester, 'space-room-public');
      expect(public.onChanged, isNull);
      expect(public.label, contains('仅限邀请的房间不会出现在大厅'));
      await tester.tap(find.byKey(const Key('space-room-submit')));
      await tester.pumpAndSettle();
      final create = core(fixture, 'create').single.payload;
      expect(create['joinMode'], 'INVITE_ONLY');
      expect(create['ttlHours'], 6);
      expect(fixture.named('roomLobby.listing'), isEmpty);
      await finish(tester, fixture);
    });
  });

  testWidgets(
    'members show Core avatars; the profile entry without a ref is greyed with a reason',
    (tester) async {
      final fixture = LobbyFixture(includeBlockedMember: true);
      fixture.handlers['roomLobby.discover'] = (_) => rooms(const []);
      final opened = <UserTarget>[];
      final navigation = UserPageNavigation()
        ..open = (context, page, _) async {
          opened.add((page(context) as UserProfilePage).target);
        };
      await open(tester, fixture, navigation: navigation);
      await tester.tap(
        find.byKey(
          const ValueKey((
            'social-space-row',
            (kind: SocialSpaceKind.party, key: _mine),
          )),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('social-spaces-members')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('space-avatar-image')), findsOneWidget);
      final peerMenus = find.byWidgetPredicate(
        (widget) =>
            widget is UserAvatarMenu &&
            widget.name == '远航者' &&
            widget.target?.reference == 'cccccccccccccccccccccccccccccccc' &&
            widget.profileDisabledReason == null,
      );
      expect(peerMenus, findsNWidgets(2), reason: 'Avatar and name have a ref');
      final viewProfile = find.text('查看资料');
      final disabledReason = find.text('暂时无法查看这份资料。');
      await tester.tap(
        find.descendant(of: peerMenus, matching: find.byType(SpaceAvatar)),
      );
      await tester.pumpAndSettle();
      expect(opened.map((target) => (target.source, target.reference)), [
        ('market', 'cccccccccccccccccccccccccccccccc'),
      ]);
      expect(viewProfile, findsNothing);
      expect(disabledReason, findsNothing);
      final blockedMenus = find.byWidgetPredicate(
        (widget) =>
            widget is UserAvatarMenu &&
            widget.name == '静音飞行员' &&
            widget.target == null &&
            widget.profileDisabledReason == '暂时无法查看这份资料。',
      );
      expect(
        blockedMenus,
        findsNWidgets(2),
        reason: 'Avatar and name have menus',
      );
      final before = fixture.requests.length;
      await tester.tap(
        find.descendant(of: blockedMenus, matching: find.byType(SpaceAvatar)),
      );
      await tester.pumpAndSettle();
      expect(viewProfile, findsOneWidget);
      expect(viewProfile.hitTestable(), findsNothing);
      expect(disabledReason, findsOneWidget);
      expect(opened, hasLength(1));
      expect(
        fixture.requests.skip(before).where((r) => r.name.startsWith('users.')),
        isEmpty,
      );
      await finish(tester, fixture);
    },
  );

  test('the menu relays lobby reads and joins, never the listing', () {
    expect(
      menuRelayRequests,
      containsAll(['roomLobby.discover', 'roomLobby.join']),
    );
    expect(menuRelayRequests, isNot(contains('roomLobby.listing')));
    expect(menuRelayRequests, isNot(contains('roomLobby.listingRead')));
    expect(menuRelayReadOnly, contains('roomLobby.discover'));
    expect(menuRelayCapabilities, contains('roomLobby.core'));
    // The listing is written from the room dialog, greyed in the menu.
    expect(menuCoreRoomsClientOnly, containsAll(['create', 'settings']));
  });
}
