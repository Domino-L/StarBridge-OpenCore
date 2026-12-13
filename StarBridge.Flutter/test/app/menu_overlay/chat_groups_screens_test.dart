// C6 + C7 (D431, D433): the screens the user reviews on the board, drawn by
// Flutter itself with fake data. Always checks that every screen draws without
// an exception; writes PNGs only when STARBRIDGE_TEST_VISUAL_DIR is set.
//  - client: rooms page (party rooms only), messages page with groups
//    (filters, a group's chat, group invitations);
//  - menu: rooms tool (the client page reused), comms tool's groups side.
import 'dart:convert';
import 'dart:async';

import 'menu_retry_page_cases.dart';
import 'menu_read_timers.dart';

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_preview.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_comms_view.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_core_rooms_page.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_feature_view.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_view.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_group_chats_page.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_page_relay.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_page.dart';
import 'package:starbridge_flutter/features/direct_messages/example_direct_messages.dart';
import 'package:starbridge_flutter/features/onboarding/connection_mode_port.dart';
import 'package:starbridge_flutter/features/social_spaces/bridge_social_spaces.dart';
import 'package:starbridge_flutter/features/social_spaces/message_groups.dart';
import 'package:starbridge_flutter/features/social_spaces/social_spaces_page.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';
import 'package:starbridge_flutter/platform/window/menu_bridge_relay.dart';

import '../../features/friends/social_layout_test.dart' show loadFonts;

const _primary = MethodChannel('test/screens-primary');
const _surface = MethodChannel('test/screens-surface');
const _owner = BridgeAccountContext(
  environment: 'test',
  authority: 'scm',
  subject: 'screens',
);
const _me = 11;
final _dir = Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'] ?? '';
const _g1 = '0000000000000000000000000000000a';
const _g2 = '0000000000000000000000000000000b';
const _p1 = '0000000000000000000000000000000c';

Map<String, Object?> _space(String kind, String key, String name) => {
  'kind': kind,
  'spaceKey': key,
  'isOwner': true,
  'name': name,
  'description': '',
  'joinMode': kind == 'PARTY' ? 'APPROVAL' : 'INVITE_ONLY',
  'capacity': kind == 'PARTY' ? 8 : 20,
  'expiresAt': kind == 'PARTY' ? '2026-11-29T23:00:00Z' : null,
};

final class _Host {
  _Host() {
    final pair = InMemoryBridgeConnection.createPair();
    connection = pair.host;
    session = BridgeClientSession(connection: pair.client, sessionGeneration: 3)
      ..acceptHostCapabilities(const {
        'account.getCurrent',
        BridgeSocialSpaces.capability,
      });
    pair.host.incoming.listen(_answer);
  }
  late final dynamic connection;
  late final BridgeClientSession session;
  int lists = 0;
  String? listError;
  Completer<void>? accountReady;
  final seen = <BridgeEnvelope>[];

  Future<void> _answer(BridgeEnvelope request) async {
    if (request.name == 'bridge.cancel') return;
    seen.add(request);
    if (request.name == 'account.getCurrent') await accountReady?.future;
    if (request.payload['operation'] == 'list') {
      lists++;
      if (listError != null) {
        await connection.send(
          BridgeEnvelope(
            protocolVersion: 1,
            messageType: 'response',
            name: request.name,
            correlationId: request.correlationId,
            sessionGeneration: request.sessionGeneration,
            accountContext: _owner,
            status: 'error',
            payload: const {},
            error: BridgeErrorBody(
              code: listError!,
              message: 'Fixture',
              retryable: true,
            ),
          ),
        );
        return;
      }
    }
    final op = request.payload['operation'];
    final kind = request.payload['kind'];
    final key = request.payload['spaceKey'];
    final now = DateTime.now().toUtc();
    final Object? data = switch (op) {
      _ when request.name == 'account.getCurrent' => null,
      'list' => {
        'items': kind == 'PARTY'
            ? [_space('PARTY', _p1, '今晚货运 · 斯坦顿')]
            : [_space('GROUP', _g1, '北辰联合舰队'), _space('GROUP', _g2, '赏金频道')],
        'nextAfter': null,
      },
      'invitations' => {
        'items': [
          {
            'kind': 'GROUP',
            'spaceKey': '0000000000000000000000000000000d',
            'spaceName': '新手互助群',
            'request': {'id': 5, 'state': 'PENDING'},
          },
        ],
        'nextAfter': null,
      },
      'history' => {
        'generation': request.sessionGeneration,
        'latestSequence': key == _g1 ? 6 : 3,
        'lastReadSequence': key == _g1 ? 3 : 3,
        'messages': [
          for (final (seq, from, name, body)
              in key == _p1
                  ? const [
                      (1, 24, '舰长 Vega', '八点在 Area18 集合，护航两艘。'),
                      (2, 31, 'Orion', '收到，我开 Vanguard。'),
                      (3, _me, '我', '我带货，五分钟后上线。'),
                    ]
                  : key == _g1
                  ? const [
                      (4, 24, 'Vega', '周末联合行动报名开始了'),
                      (5, 31, 'Orion', '我报名，带一艘 Carrack'),
                      (6, 40, 'Lyra', '今晚八点集合'),
                    ]
                  : const [(3, 31, 'Orion', '新的赏金任务已发布')])
            if (request.payload['passive'] != true ||
                seq == (key == _g1 ? 6 : 3))
              {
                'id': seq,
                'sequence': seq,
                'isSelf': from == _me,
                if (from != _me) 'senderRef': 'peer-$from',
                'senderName': name,
                'body': body,
                'createdAt': now
                    .subtract(Duration(minutes: 10 - seq))
                    .toIso8601String(),
              },
        ],
      },
      'members' => [
        {
          'isSelf': true,
          'membershipVersion': 'v1',
          'name': '我',
          'isOwner': true,
          'onlineInRoom': true,
        },
        {
          'memberRef': 'peer-24',
          'membershipVersion': 'v1',
          'name': 'Vega',
          'onlineInRoom': true,
        },
        {'memberRef': 'peer-31', 'membershipVersion': 'v1', 'name': 'Orion'},
      ],
      'applications' => {'items': const [], 'nextAfter': null},
      'markRead' => 6,
      'deactivate' => true,
      _ => null,
    };
    await connection.send(
      BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'response',
        name: request.name,
        correlationId: request.correlationId,
        sessionGeneration: request.sessionGeneration,
        accountContext: _owner,
        status: 'ok',
        payload: request.name == 'account.getCurrent'
            ? const {'schemaVersion': 1, 'state': 'signedIn'}
            : {'schemaVersion': 1, 'data': data},
      ),
    );
  }
}

final class _Online extends ChangeNotifier implements ConnectionModeControl {
  @override
  bool get allowsOnlineTraffic => true;
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Widget _app(Widget home) => MaterialApp(
  debugShowCheckedModeBanner: false,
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
  home: home,
);

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late _Host host;
  late MenuBridgeRelay primary;
  late MenuPageRelay menu;
  const opening = 5;

  setUpAll(() async {
    if (_dir.isNotEmpty) await loadFonts();
  });
  setUp(() {
    host = _Host();
    menu = MenuPageRelay(_surface);
    primary = MenuBridgeRelay(
      host.session,
      mode: () => _Online(),
      channel: _primary,
    );
    messenger.setMockMethodCallHandler(_primary, (call) async {
      if (call.method == 'bridgeEvent') menu.accept(call.arguments);
      return null;
    });
    messenger.setMockMethodCallHandler(
      _surface,
      (call) async => primary.handle(
        call.arguments,
        opening: opening,
        isCurrent: () => true,
      ),
    );
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(_primary, null);
    messenger.setMockMethodCallHandler(_surface, null);
  });

  Future<void> settle(WidgetTester tester, [int steps = 20]) async {
    for (var i = 0; i < steps; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> shoot(WidgetTester tester, GlobalKey key, String name) async {
    expect(tester.takeException(), isNull, reason: name);
    if (_dir.isEmpty) return;
    await tester.runAsync(() async {
      final image =
          await (key.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage();
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('$_dir/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(data!.buffer.asUint8List());
      image.dispose();
    });
  }

  Future<void> finish(WidgetTester tester, List<VoidCallback> disposers) async {
    await tester.pumpWidget(const SizedBox.shrink());
    for (final dispose in disposers) {
      dispose();
    }
    await tester.pump(const Duration(minutes: 11));
  }

  menuRetryPageCases(
    'groups',
    pump: (tester, duration) => settle(tester, duration.inMilliseconds ~/ 100),
    mount: (tester) async {
      host.listError = 'bridge.mode_changing';
      menu.fromSnapshot(opening, true, primary.presentation);
      final owner = MenuGroupChatsOwner(menu);
      await tester.pumpWidget(_app(MenuGroupChatsPage(owner: owner)));
      await settle(tester, 5);
      final page = owner.content!;
      return MenuRetryPageCase(
        reads: () => host.lists,
        pending: () => page.retry.pending,
        failed: () => page.groups.chat.listError == 'unavailable',
        recovered: () =>
            page.groups.chat.spaces != null &&
            page.groups.chat.listError == null,
        clearFailure: () => host.listError = null,
        hide: () => menu.update(opening: opening, wanted: false, enabled: true),
        show: () => menu.update(opening: opening, wanted: true, enabled: true),
        dispose: () async {
          await finish(tester, [owner.dispose, primary.dispose, menu.dispose]);
          await tester.runAsync(host.session.close);
        },
      );
    },
  );

  testWidgets('groups hide during retry account read sends no business read', (
    tester,
  ) async {
    host.listError = 'bridge.mode_changing';
    menu.fromSnapshot(opening, true, primary.presentation);
    final owner = MenuGroupChatsOwner(menu);
    await tester.pumpWidget(_app(MenuGroupChatsPage(owner: owner)));
    await settle(tester, 5);
    final page = owner.content!;
    final gate = host.accountReady = Completer<void>();
    try {
      expect(page.retry.pending, isTrue);
      final accounts = host.seen
          .where((r) => r.name == 'account.getCurrent')
          .length;
      final business = host.seen
          .where((r) => r.name == 'socialSpaces.read')
          .length;
      await settle(tester, 20);
      expect(
        host.seen.where((r) => r.name == 'account.getCurrent').length,
        greaterThan(accounts),
      );
      owner.pageVerificationCancelled();
      expect(menu.active, isTrue);
      host.listError = null;
      gate.complete();
      await settle(tester, 10);
      expect(
        host.seen.where((r) => r.name == 'socialSpaces.read'),
        hasLength(business),
      );
      expect(page.retry.pending, isFalse);
    } finally {
      if (!gate.isCompleted) gate.complete();
      await finish(tester, [owner.dispose, primary.dispose, menu.dispose]);
      await tester.runAsync(host.session.close);
    }
  });

  testWidgets(
    'offline groups cancel wait and send no reads for sixty seconds',
    (tester) async {
      final timers = MenuReadTimers();
      await runZoned(() async {
        menu.fromSnapshot(opening, true, primary.presentation);
        final owner = MenuGroupChatsOwner(menu);
        await tester.pumpWidget(_app(MenuGroupChatsPage(owner: owner)));
        await settle(tester, 5);
        try {
          // A second hint inside the five-second interval must create _wait.
          await tester.runAsync(
            () => host.connection.send(
              const BridgeEnvelope(
                protocolVersion: 1,
                messageType: 'event',
                name: 'socialSpaces.changed',
                sessionGeneration: 3,
                sequence: 1,
                payload: {'schemaVersion': 1},
              ),
            ) as Future<void>,
          );
          await settle(tester, 2);
          final waits = timers.activeBetween(
            const Duration(milliseconds: 1),
            const Duration(seconds: 5),
          );
          expect(waits, isNotEmpty);
          menu.accept({
            'opening': opening,
            'payload': jsonEncode({
              'kind': 'state',
              'generation': 3,
              'online': false,
            }),
          });
          expect(owner.content!.groups.chat.active, isFalse);
          expect(waits.every((timer) => !timer.isActive), isTrue);
          await settle(tester, 2);
          final reads = host.seen.length;
          await tester.pump(const Duration(seconds: 61));
          await settle(tester, 2);
          expect(host.seen, hasLength(reads));
          expect(
            timers.activeBetween(
              const Duration(milliseconds: 1),
              const Duration(seconds: 5),
            ),
            isEmpty,
          );
        } finally {
          await finish(tester, [owner.dispose, primary.dispose, menu.dispose]);
          await tester.runAsync(host.session.close);
        }
      }, zoneSpecification: timers.zone);
    },
  );

  for (final screen in const [Size(1920, 1080), Size(1280, 720)]) {
    final w = screen.width.toInt();

    testWidgets('client rooms page (party rooms only) $w', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = screen;
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: _app(Scaffold(body: SocialSpacesPage(session: host.session))),
        ),
      );
      await settle(tester);
      expect(find.byKey(const Key('social-spaces-kind')), findsNothing);
      await tester.tap(find.text('今晚货运 · 斯坦顿'));
      await settle(tester);
      await shoot(tester, key, 'client-rooms-$w');
      await finish(tester, [primary.dispose]);
    });

    for (final view in const ['all', 'group', 'invites']) {
      testWidgets('client messages page with groups ($view) $w', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = screen;
        addTearDown(tester.view.reset);
        final groups = MessageGroups(host.session);
        final key = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: key,
            child: _app(
              Scaffold(
                body: MessageGroupsScope(
                  groups: groups,
                  child: DirectMessagesPage(
                    createPort: ExampleDirectMessages.new,
                    onBack: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await settle(tester);
        if (view != 'all') {
          await tester.tap(find.byKey(const Key('messages-filter-groups')));
          await settle(tester, 5);
          await tester.tap(find.text('北辰联合舰队'));
          await settle(tester);
        }
        if (view == 'invites') {
          await tester.tap(find.byKey(const Key('messages-group-invitations')));
          await settle(tester);
        }
        await shoot(tester, key, 'client-messages-$view-$w');
        await finish(tester, [
          primary.dispose,
          () => unawaited(tester.runAsync(() async => groups.dispose())),
        ]);
      });
    }

    for (final tool in const ['rooms', 'groups']) {
      testWidgets('menu $tool $w', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = screen;
        addTearDown(tester.view.reset);
        menu.fromSnapshot(opening, true, primary.presentation);
        final rooms = MenuCoreRoomsOwner(menu);
        final groups = MenuGroupChatsOwner(menu);
        final key = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: key,
            child: _app(
              MenuBridgePreview(
                visible: true,
                onDismiss: () {},
                friends: const MenuFriendsView('idle'),
                comms: const MenuCommsView('restricted', reason: 'recovering'),
                onCommsAction: (_, _) {},
                features: {
                  'rooms': MenuFeatureView.parse(const {
                    'state': 'unavailable',
                    'title': 'coreSpaces',
                    'notice': '',
                  }),
                },
                relayPages: {
                  'rooms': () => MenuCoreRoomsPage(owner: rooms),
                  'groups': () => MenuGroupChatsPage(owner: groups),
                },
                onFeatureVisible: (_, _) {},
                onFeatureAction: (_, _, _) {},
              ),
            ),
          ),
        );
        await settle(tester, 8);
        if (tool == 'rooms') {
          if (find.text('今晚货运 · 斯坦顿').evaluate().isEmpty) {
            await tester.tap(find.byKey(const ValueKey('menu-tool-room')));
            await settle(tester);
          }
          await tester.tap(find.text('今晚货运 · 斯坦顿'));
        } else {
          if (find.byKey(const Key('menu-comms-kind')).evaluate().isEmpty) {
            await tester.tap(find.byKey(const ValueKey('menu-tool-chat')));
            await settle(tester, 8);
          }
          await tester.tap(find.text('群').last);
          await settle(tester);
          await tester.tap(find.text('北辰联合舰队'));
        }
        await settle(tester);
        await shoot(tester, key, 'menu-$tool-$w');
        await finish(tester, [rooms.dispose, groups.dispose, primary.dispose]);
      });
    }
  }
}
