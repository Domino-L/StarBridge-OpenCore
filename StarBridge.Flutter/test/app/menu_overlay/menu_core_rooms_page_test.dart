// C6 (D379 甲, D429): the in-game menu shows the client's own groups and rooms
// page through the page relay. Management is greyed out with "do this in the
// main window" and refused by the relay; a PARTY shown in the menu is held
// beside the client page, so hiding the menu never drops presence the client
// page still needs. Writes board screenshots when STARBRIDGE_TEST_VISUAL_DIR
// is set (Flutter's own renderer).
import 'dart:async';
import 'dart:convert';

import 'menu_read_timers.dart';

import 'menu_retry_page_cases.dart';

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_preview.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_core_rooms_page.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_feature_view.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_view.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_overlay_theme.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_page_relay.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/onboarding/connection_mode_port.dart';
import 'package:starbridge_flutter/features/social_spaces/bridge_social_spaces.dart';
import 'package:starbridge_flutter/features/social_spaces/core_party_view_leases.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';
import 'package:starbridge_flutter/platform/window/menu_bridge_relay.dart';

import '../../features/friends/social_layout_test.dart' show loadFonts;

const _primary = MethodChannel('test/rooms-primary');
const _surface = MethodChannel('test/rooms-surface');
const _owner = BridgeAccountContext(
  environment: 'test',
  authority: 'scm',
  subject: 'owner',
);
const _me = 11;
final _dir = Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'] ?? '';

Map<String, Object?> _space(String kind, String key, String name, int owner) =>
    {
      'kind': kind,
      'spaceKey': key,
      'isOwner': owner == _me,
      'name': name,
      'description': '',
      'joinMode': 'APPROVAL',
      'capacity': 8,
      'expiresAt': kind == 'PARTY' ? '2026-11-29T23:00:00Z' : null,
    };

/// The primary engine's Host, answering Core group and room reads.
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
  final seen = <BridgeEnvelope>[];
  String? listError;
  Completer<void>? accountReady;
  int accounts = 0;

  List<String> get writes => [
    for (final r in seen)
      if (r.name == 'socialSpaces.write') '${r.payload['operation']}',
  ];

  Future<void> _answer(BridgeEnvelope request) async {
    // Cancelling a read (the menu hid) needs no answer.
    if (request.name == 'bridge.cancel') return;
    if (request.name == 'account.getCurrent') {
      accounts++;
      await accountReady?.future;
    }
    if (request.name != 'account.getCurrent') seen.add(request);
    if (request.payload['operation'] == 'list' && listError != null) {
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
    final kind = request.payload['kind'];
    final Object? data = switch (request.payload['operation']) {
      _ when request.name == 'account.getCurrent' => null,
      'list' => {
        'items': [
          if (kind == 'PARTY')
            _space('PARTY', 'p1', '今晚货运 · 斯坦顿', _me)
          else
            _space('GROUP', 'g1', '北辰联合舰队', 24),
        ],
        'nextAfter': null,
      },
      'invitations' => {'items': const [], 'nextAfter': null},
      'history' => {
        'generation': request.sessionGeneration,
        'latestSequence': 3,
        'lastReadSequence': 3,
        'messages': [
          for (final (sequence, sender, body) in const [
            (1, 24, '八点在 Area18 集合，护航两艘。'),
            (2, 31, '收到，我开 Vanguard。'),
            (3, _me, '我带货，五分钟后上线。'),
          ])
            {
              'id': sequence,
              'sequence': sequence,
              'isSelf': sender == _me,
              if (sender != _me) 'senderRef': 'peer-$sender',
              'senderName': sender == 24
                  ? '舰长 Vega'
                  : sender == 31
                  ? 'Orion'
                  : '我',
              'body': body,
              'createdAt': '2026-11-28T20:0${sequence + 1}:00Z',
            },
        ],
      },
      'members' => [
        {
          'memberRef': 'peer-24',
          'membershipVersion': 'v1',
          'name': '舰长 Vega',
          'onlineInRoom': true,
        },
        {
          'memberRef': 'peer-31',
          'membershipVersion': 'v1',
          'name': 'Orion',
          'onlineInRoom': true,
        },
        {
          'isSelf': true,
          'membershipVersion': 'v1',
          'name': '我',
          'isOwner': true,
          'onlineInRoom': true,
        },
      ],
      'markRead' => 3,
      'deactivate' => true,
      'applications' => {'items': const [], 'nextAfter': null},
      final other => throw StateError('Unexpected ${request.name} $other'),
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

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late _Host host;
  late MenuBridgeRelay primary;
  late MenuPageRelay menu;
  const opening = 7;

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

  Future<void> pumpFor(WidgetTester tester, Duration total) async {
    for (
      var left = total;
      left > Duration.zero;
      left -= const Duration(milliseconds: 100)
    ) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<MenuCoreRoomsOwner> mount(
    WidgetTester tester, {
    Duration wait = const Duration(seconds: 2),
  }) async {
    menu.fromSnapshot(opening, true, primary.presentation);
    final owner = MenuCoreRoomsOwner(menu);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh', 'CN'),
        supportedLocales: AppStrings.supportedLocales,
        localizationsDelegates: const [
          AppStringsDelegate(),
          ...GlobalMaterialLocalizations.delegates,
        ],
        theme: buildMenuOverlayTheme(const Locale('zh', 'CN')),
        home: Center(
          child: SizedBox(
            width: 1100,
            height: 720,
            child: MenuCoreRoomsPage(owner: owner),
          ),
        ),
      ),
    );
    await pumpFor(tester, wait);
    return owner;
  }

  menuRetryPageCases(
    'rooms',
    pump: pumpFor,
    mount: (tester) async {
      host.listError = 'bridge.mode_changing';
      final owner = await mount(
        tester,
        wait: const Duration(milliseconds: 500),
      );
      final page = owner.content!;
      return MenuRetryPageCase(
        reads: () =>
            host.seen.where((r) => r.payload['operation'] == 'list').length,
        pending: () => page.retry.pending,
        failed: () => page.model.listError == 'unavailable',
        recovered: () =>
            page.model.spaces != null && page.model.listError == null,
        clearFailure: () => host.listError = null,
        hide: () => menu.update(opening: opening, wanted: false, enabled: true),
        show: () => menu.update(opening: opening, wanted: true, enabled: true),
        dispose: () async {
          await tester.pumpWidget(const SizedBox.shrink());
          owner.dispose();
          primary.dispose();
          menu.dispose();
          await tester.runAsync(host.session.close);
        },
      );
    },
  );

  Future<void> openRoom(WidgetTester tester) async {
    await tester.tap(find.text('今晚货运 · 斯坦顿'));
    await pumpFor(tester, const Duration(seconds: 2));
  }

  testWidgets('rooms hide during retry account read sends no business read', (
    tester,
  ) async {
    host.listError = 'bridge.mode_changing';
    final owner = await mount(tester, wait: const Duration(milliseconds: 500));
    final page = owner.content!;
    final gate = host.accountReady = Completer<void>();
    try {
      expect(page.retry.pending, isTrue);
      final accounts = host.accounts;
      final reads = host.seen.length;
      await pumpFor(tester, const Duration(seconds: 2));
      expect(host.accounts, greaterThan(accounts));
      owner.pageVerificationCancelled(); // Other tool shown; menu stays open.
      expect(menu.active, isTrue);
      host.listError = null;
      gate.complete();
      await pumpFor(tester, const Duration(seconds: 1));
      expect(host.seen, hasLength(reads));
      expect(page.retry.pending, isFalse);
    } finally {
      if (!gate.isCompleted) gate.complete();
      await tester.pumpWidget(const SizedBox.shrink());
      owner.dispose();
      primary.dispose();
      menu.dispose();
      await tester.runAsync(host.session.close);
    }
  });

  testWidgets('offline rooms cancel history polling for over sixty seconds', (
    tester,
  ) async {
    final timers = MenuReadTimers();
    await runZoned(() async {
      final owner = await mount(tester);
      try {
        await openRoom(tester);
        final polling = timers.activeBetween(
          const Duration(seconds: 15),
          const Duration(seconds: 15),
        );
        expect(polling, isNotEmpty);
        menu.accept({
          'opening': opening,
          'payload': jsonEncode({
            'kind': 'state',
            'generation': 3,
            'online': false,
          }),
        });
        expect(owner.content!.visible.value, isFalse);
        expect(polling.every((timer) => !timer.isActive), isTrue);
        // Allow room-presence retirement to finish before measuring idle reads.
        await pumpFor(tester, const Duration(milliseconds: 500));
        final reads = host.seen.length, accounts = host.accounts;
        await pumpFor(tester, const Duration(seconds: 61));
        expect(host.seen, hasLength(reads));
        expect(host.accounts, accounts);
        expect(
          timers.activeBetween(
            const Duration(seconds: 15),
            const Duration(seconds: 15),
          ),
          isEmpty,
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        owner.dispose();
        primary.dispose();
        menu.dispose();
        await tester.runAsync(host.session.close);
      }
    }, zoneSpecification: timers.zone);
  });

  testWidgets('the client page runs in the menu; management is greyed out '
      'with the reason; opening a room holds it for the menu', (tester) async {
    final owner = await mount(tester);
    try {
      expect(find.text('今晚货运 · 斯坦顿'), findsOneWidget);
      expect(find.text('创建 · 请在客户端操作'), findsOneWidget);
      final create = tester.widget<Text>(find.text('创建 · 请在客户端操作'));
      expect(create.data, contains('请在客户端操作'));
      await openRoom(tester);
      expect(find.textContaining('五分钟后上线', findRichText: true), findsOneWidget);
      const ref = (kind: SocialSpaceKind.party, key: 'p1');
      expect(
        CorePartyViewLeases.of(host.session).held(ref),
        isTrue,
        reason: 'The relay holds it for the menu',
      );

      // The client page shows the same room: hiding the menu keeps presence.
      final page = Object();
      CorePartyViewLeases.of(host.session).hold(page, ref);
      primary.retire();
      await pumpFor(tester, const Duration(milliseconds: 500));
      expect(host.writes, isNot(contains('deactivate')));
      expect(CorePartyViewLeases.of(host.session).release(page, ref), isTrue);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      owner.dispose();
      primary.dispose();
      await tester.pump(const Duration(minutes: 11));
    }
  });

  testWidgets('alone in the room, hiding the menu deactivates it', (
    tester,
  ) async {
    final owner = await mount(tester);
    try {
      await openRoom(tester);
      primary.retire();
      await pumpFor(tester, const Duration(milliseconds: 500));
      expect(host.writes, contains('deactivate'));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      owner.dispose();
      primary.dispose();
      await tester.pump(const Duration(minutes: 11));
    }
  });

  testWidgets('R1 P1-1: members open through the relay with opaque ids; '
      'remove and transfer are greyed out', (tester) async {
    final owner = await mount(tester);
    try {
      await openRoom(tester);
      await tester.tap(find.byKey(const Key('social-spaces-members')));
      await pumpFor(tester, const Duration(seconds: 1));
      expect(
        find.text('Orion'),
        findsWidgets,
        reason: 'Members read through the relay',
      );
      final menus = find.byType(PopupMenuButton<String>);
      expect(menus, findsWidgets, reason: 'The owner sees member actions');
      await tester.tap(menus.first);
      await pumpFor(tester, const Duration(milliseconds: 500));
      final items = tester
          .widgetList<PopupMenuItem<String>>(find.byType(PopupMenuItem<String>))
          .toList();
      expect(items.map((item) => item.value), ['remove', 'transfer']);
      expect(items.every((item) => !item.enabled), isTrue);
      expect(
        items.every((item) => (item.child! as Text).data!.endsWith('请在客户端操作')),
        isTrue,
      );
      final members = host.seen.where(
        (r) => r.payload['operation'] == 'members',
      );
      expect(members, isNotEmpty);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      owner.dispose();
      primary.dispose();
      await tester.pump(const Duration(minutes: 11));
    }
  });

  testWidgets('R1 P1-2: an account reset releases the room the menu held', (
    tester,
  ) async {
    final owner = await mount(tester);
    try {
      await openRoom(tester);
      const ref = (kind: SocialSpaceKind.party, key: 'p1');
      expect(CorePartyViewLeases.of(host.session).held(ref), isTrue);
      await host.connection.send(
        const BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'event',
          name: 'bootstrap.invalidated',
          sessionGeneration: 3,
          sequence: 1,
          payload: {'schemaVersion': 1},
        ),
      );
      await pumpFor(tester, const Duration(milliseconds: 500));
      expect(CorePartyViewLeases.of(host.session).held(ref), isFalse);
      expect(host.writes, contains('deactivate'));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      owner.dispose();
      primary.dispose();
      await tester.pump(const Duration(minutes: 11));
    }
  });

  test('the relay refuses management writes even if a page asked', () async {
    primary.handle(
      {'action': 'hello', 'opening': opening},
      opening: opening,
      isCurrent: () => true,
    );
    for (final operation in const [
      'create',
      'update',
      'close',
      'transfer',
      'remove',
      'invite',
    ]) {
      final request = BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'request',
        name: 'socialSpaces.write',
        correlationId: 'c-$operation',
        sessionGeneration: 3,
        payload: {'schemaVersion': 1, 'operation': operation, 'kind': 'PARTY'},
      );
      final answer = await primary.handle(
        {
          'action': 'request',
          'opening': opening,
          'payload': jsonEncode(request.toJson()),
        },
        opening: opening,
        isCurrent: () => true,
      );
      final reply = jsonDecode(answer as String) as Map;
      expect(
        (reply['error'] as Map)['code'],
        'menu.relay_not_allowed',
        reason: operation,
      );
    }
    expect(host.seen, isEmpty);
    primary.dispose();
  });

  for (final size in const [Size(1920, 1080), Size(1280, 720)]) {
    for (final inRoom in [false, true]) {
      testWidgets(
        'board screenshot ${inRoom ? 'room' : 'list'} ${size.width.toInt()}',
        (tester) async {
          if (_dir.isEmpty) return;
          await loadFonts();
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = size;
          addTearDown(tester.view.reset);
          menu.fromSnapshot(opening, true, primary.presentation);
          final owner = MenuCoreRoomsOwner(menu);
          final shot = GlobalKey();
          await tester.pumpWidget(
            RepaintBoundary(
              key: shot,
              child: MaterialApp(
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
                home: MenuBridgePreview(
                  visible: true,
                  onDismiss: () {},
                  friends: const MenuFriendsView('idle'),
                  features: {
                    'rooms': MenuFeatureView.parse(const {
                      'state': 'unavailable',
                      'title': 'coreSpaces',
                      'notice': '',
                    }),
                  },
                  relayPages: {'rooms': () => MenuCoreRoomsPage(owner: owner)},
                  onFeatureVisible: (_, _) {},
                  onFeatureAction: (_, _, _) {},
                ),
              ),
            ),
          );
          await pumpFor(tester, const Duration(seconds: 1));
          if (find.text('今晚货运 · 斯坦顿').evaluate().isEmpty) {
            await tester.tap(find.byKey(const ValueKey('menu-tool-room')));
            await pumpFor(tester, const Duration(seconds: 2));
          }
          if (inRoom) await openRoom(tester);
          expect(tester.takeException(), isNull);
          await tester.runAsync(() async {
            final image =
                await (shot.currentContext!.findRenderObject()!
                        as RenderRepaintBoundary)
                    .toImage();
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            final file = File(
              '$_dir/menu-core-rooms-${inRoom ? 'room' : 'list'}-${size.width.toInt()}.png',
            );
            await file.parent.create(recursive: true);
            await file.writeAsBytes(data!.buffer.asUint8List());
            image.dispose();
          });
          await tester.pumpWidget(const SizedBox.shrink());
          owner.dispose();
          primary.dispose();
          await tester.pump(const Duration(minutes: 11));
        },
      );
    }
  }
}
