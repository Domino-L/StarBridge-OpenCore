import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_panel_specs.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_loading.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_marketplace_page.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_overlay_theme.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_page_relay.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_page.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_feedback.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

import 'package:starbridge_flutter/features/direct_messages/chat_message_bubble.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_parts.dart';
import 'package:starbridge_flutter/features/onboarding/connection_mode_port.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';
import 'package:starbridge_flutter/platform/window/menu_bridge_relay.dart';

class _Online extends ChangeNotifier implements ConnectionModeControl {
  @override
  bool get allowsOnlineTraffic => true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _channel = MethodChannel('test/hall-surface');
const _owner = BridgeAccountContext(
  environment: 'test',
  authority: 'test',
  subject: 'owner',
);

Widget _app(MenuMarketplaceOwner owner, {Size size = const Size(1180, 760)}) =>
    MaterialApp(
      locale: const Locale('zh', 'CN'),
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [
        AppStringsDelegate(),
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: buildMenuOverlayTheme(const Locale('zh', 'CN')),
      home: Center(
        child: SizedBox.fromSize(
          size: size,
          child: MenuMarketplacePage(owner: owner),
        ),
      ),
    );

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  final requests = <String>[];
  Completer<void>? holdHello;
  var helloCalls = 0, closedHellos = 0;
  var missingRelay = false, garbledHello = false;
  var capabilities = ['marketplace.read', 'marketplace.preferences'];
  var relayId = 1;

  setUp(() {
    requests.clear();
    holdHello = null;
    helloCalls = closedHellos = 0;
    missingRelay = garbledHello = false;
    relayId = 1;
    capabilities = ['marketplace.read', 'marketplace.preferences'];
    messenger.setMockMethodCallHandler(_channel, (call) async {
      // no expect() here: the handler can run inside tester.pump (a retry timer), where expect() is a guarded-call conflict
      if (call.method != 'bridgeRelay') {
        throw StateError('unexpected ${call.method}');
      }
      final args = call.arguments as Map;
      if (args['action'] == 'hello') {
        helloCalls++;
        if (missingRelay) throw MissingPluginException();
        if (garbledHello) return 'not json';
        if (closedHellos > 0) {
          closedHellos--;
          throw PlatformException(code: 'menu.closed');
        }
        await holdHello?.future;
        return jsonEncode({
          'kind': 'state',
          'relay': relayId,
          'generation': 1,
          'capabilities': capabilities,
          'online': true,
        });
      }
      final request = BridgeEnvelope.fromJson(
        (jsonDecode(args['payload'] as String) as Map).cast<String, Object?>(),
      );
      requests.add(request.name);
      return jsonEncode(
        BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'response',
          name: request.name,
          correlationId: request.correlationId,
          sessionGeneration: 1,
          accountContext: request.name == 'account.getCurrent' ? _owner : null,
          payload: request.name == 'account.getCurrent'
              ? const {'schemaVersion': 1, 'state': 'signedIn'}
              : {
                  'schemaVersion': 1,
                  'data': {'rows': <Object?>[]},
                  'readAt': '2026-10-30T00:00:00Z',
                },
          status: 'ok',
        ).toJson(),
      );
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(_channel, null));

  Future<void> pumpFor(WidgetTester tester, Duration total) async {
    for (
      var left = total;
      left > Duration.zero;
      left -= const Duration(milliseconds: 100)
    ) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('the real hall waits for a temporary hello failure and loads', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final relay = MenuPageRelay(_channel)
      ..update(opening: 4, wanted: true, enabled: true);
    final owner = MenuMarketplaceOwner(relay);
    closedHellos = 1;
    await tester.pumpWidget(_app(owner));
    final waiting = relay.connect();
    await tester.pump(const Duration(milliseconds: 999));
    expect(helloCalls, 1);
    expect(identical(relay.connect(), waiting), isTrue);
    expect(find.byType(MenuLoading), findsOneWidget);
    expect(find.byType(MarketplacePage), findsNothing);
    expect(requests, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    expect(await waiting, isNotNull);
    await pumpFor(tester, const Duration(seconds: 1));
    expect(helloCalls, 2);
    expect(find.byType(MarketplacePage), findsOneWidget);
    expect(requests, contains('marketplace.read'));
    expect(
      MediaQuery.sizeOf(tester.element(find.byType(MarketplacePage))),
      const Size(1180, 760),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await pumpFor(tester, const Duration(seconds: 1));
    owner.dispose();
    await pumpFor(tester, const Duration(seconds: 1));
  });

  testWidgets('an unreadable hello reply fails instead of loading forever', (
    tester,
  ) async {
    // 12-03 feedback 15: the decode error used to escape _start.
    garbledHello = true;
    final relay = MenuPageRelay(_channel)
      ..update(opening: 4, wanted: true, enabled: true);
    final owner = MenuMarketplaceOwner(relay);
    await tester.pumpWidget(_app(owner));
    await tester.pump();
    await tester.pump();
    final strings = AppStrings.of(
      tester.element(find.byType(MenuMarketplacePage)),
    );
    expect(find.text(strings.text('menu.overlay.relay.invalid')), findsOneWidget);
    expect(find.byType(MenuLoading), findsNothing);
    await tester.pumpWidget(const SizedBox());
    owner.dispose();
    await tester.pump();
  });

  testWidgets('a missing relay says the client is starting and retries', (
    tester,
  ) async {
    missingRelay = true;
    final relay = MenuPageRelay(_channel)
      ..update(opening: 4, wanted: true, enabled: true);
    final owner = MenuMarketplaceOwner(relay);
    await tester.pumpWidget(_app(owner));
    await tester.pump();
    // the shared greeting settles through its completer: the hint comes one frame later than the old direct reply
    await tester.pump();

    final strings = AppStrings.of(
      tester.element(find.byType(MenuMarketplacePage)),
    );
    // 12-03 feedback 15: no longer a dead end; it says why and keeps trying.
    expect(
      find.text(strings.text('menu.overlay.relay.clientStarting')),
      findsOneWidget,
    );
    expect(find.byType(MenuLoading), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(helloCalls, greaterThan(1));
    missingRelay = false;
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    expect(
      find.text(strings.text('menu.overlay.relay.clientStarting')),
      findsNothing,
    );

    await tester.pumpWidget(const SizedBox());
    owner.dispose();
    await tester.pump();
  });

  testWidgets('a hall hidden long enough lets go, and comes back on return', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final relay = MenuPageRelay(_channel)
      ..update(opening: 4, wanted: true, enabled: true);
    final owner = MenuMarketplaceOwner(relay);
    await tester.pumpWidget(_app(owner));
    await pumpFor(tester, const Duration(seconds: 1));
    relay.update(opening: 4, wanted: false, enabled: true);
    await tester.pump(const Duration(minutes: 9));
    expect(find.byType(MarketplacePage), findsOneWidget);
    await tester.pump(const Duration(minutes: 2));
    await pumpFor(tester, const Duration(seconds: 1));
    expect(find.byType(MarketplacePage), findsNothing);
    relay.update(opening: 5, wanted: true, enabled: true);
    await pumpFor(tester, const Duration(seconds: 1));
    expect(find.byType(MarketplacePage), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await pumpFor(tester, const Duration(seconds: 1));
    owner.dispose();
    await pumpFor(tester, const Duration(seconds: 1));
  });

  testWidgets(
    'the hall outlives a panel rebuild, and an account change clears its dialogs',
    (tester) async {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final relay = MenuPageRelay(_channel)
        ..update(opening: 4, wanted: true, enabled: true);
      final owner = MenuMarketplaceOwner(relay);
      await tester.pumpWidget(_app(owner));
      await pumpFor(tester, const Duration(seconds: 1));
      final first = tester.widget<MarketplacePage>(
        find.byType(MarketplacePage),
      );
      // The workspace builds new panels every opening.
      relay.update(opening: 4, wanted: false, enabled: true);
      await tester.pumpWidget(const SizedBox());
      relay.update(opening: 5, wanted: true, enabled: true);
      await tester.pumpWidget(_app(owner));
      await pumpFor(tester, const Duration(seconds: 1));
      final second = tester.widget<MarketplacePage>(
        find.byType(MarketplacePage),
      );
      expect(identical(first.controller, second.controller), isTrue);

      final page = tester.element(find.byType(MarketplacePage));
      unawaited(
        tradeMotionDialog<void>(page, (_) => const Text('panel-dialog')),
      );
      await pumpFor(tester, const Duration(seconds: 1));
      final dialog = find.text('panel-dialog');
      expect(dialog, findsOneWidget);
      // Inside the panel's navigator, not the app's.
      expect(
        Navigator.of(tester.element(dialog)),
        isNot(same(Navigator.of(tester.element(dialog), rootNavigator: true))),
      );

      relay.accept({
        'opening': 5,
        'payload': jsonEncode({
          'kind': 'state',
          'generation': 2,
          'capabilities': ['marketplace.read', 'marketplace.preferences'],
          'online': true,
        }),
      });
      await pumpFor(tester, const Duration(seconds: 1));
      expect(find.text('panel-dialog'), findsNothing);
      expect(find.byType(MarketplacePage), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      owner.dispose();
      await pumpFor(tester, const Duration(seconds: 1));
    },
  );

  testWidgets('trade dialog resolves only the relayed item and falls back for unknown skins', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const primary = MethodChannel('test/hall-primary');
    final pair = InMemoryBridgeConnection.createPair();
    final session = BridgeClientSession(connection: pair.client, sessionGeneration: 1)
      ..acceptHostCapabilities({...capabilities, 'marketplace.chat', 'appearance.readChatBubbles'});
    final mode = _Online();
    final relay = MenuBridgeRelay(session, mode: () => mode, channel: primary);
    final replies = <String>[], reads = <String>[];
    pair.host.incoming.listen((request) {
      final account = request.name == 'account.getCurrent';
      final looks = request.name == 'appearance.readChatBubbles';
      final ref = looks ? (request.payload['refs'] as List).single as String : null;
      if (ref != null) reads.add(ref);
      pair.host.send(BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'response',
        name: request.name,
        correlationId: request.correlationId,
        sessionGeneration: 1,
        accountContext: account ? _owner : request.accountContext,
        payload: {
          'schemaVersion': 1,
          if (account)
            'state': 'signedIn'
          else if (looks)
            'items': [
              {'ref': ref, 'itemId': ref == 'p1' ? 'bubble.verdict' : 'bubble.unknown', 'version': 17},
            ]
          else ...{
            'readAt': '2026-10-30T00:00:00Z',
            'data': {
              'rows': switch (request.payload['operation']) {
                'conversations' => [
                  {'ref': 'p1', 'name': '甲', 'unread': 0},
                  {'ref': 'p2', 'name': '乙', 'unread': 0},
                ],
                'history' => [
                  {'id': request.payload['ref'] == 'p1' ? 1 : 2, 'mine': false, 'content': '收到'},
                ],
                _ => [],
              },
            },
          },
        },
        status: 'ok',
      ));
    });
    messenger.setMockMethodCallHandler(primary, (_) async => null);
    messenger.setMockMethodCallHandler(_channel, (call) async {
      final args = call.arguments as Map;
      final reply = await relay.handle(args, opening: 4, isCurrent: () => true);
      final wire = reply is String ? reply : jsonEncode(reply);
      if (args['payload'].toString().contains('"history"')) {
        replies.add(wire);
      }
      return wire;
    });
    final page = MenuPageRelay(_channel)
      ..update(opening: 4, wanted: true, enabled: true);
    final owner = MenuMarketplaceOwner(page);
    addTearDown(() {
      relay.dispose();
      unawaited(session.close());
      mode.dispose();
      messenger.setMockMethodCallHandler(primary, null);
    });
    await tester.pumpWidget(_app(owner));
    await pumpFor(tester, const Duration(seconds: 1));
    final chat = tester.widget<MarketplacePage>(find.byType(MarketplacePage)).controller.tradeChat!;
    chat.requestOpen('p1');
    await pumpFor(tester, const Duration(seconds: 1));
    final incoming = find.descendant(
      of: find.byKey(const Key('menu-trade-chat')),
      matching: find.byType(TradeChatBubble),
    );
    expect(incoming, findsOneWidget);
    final styled = find.descendant(of: incoming, matching: find.byType(ChatMessageBubble));
    expect(styled, findsOneWidget);
    expect(tester.widget<ChatMessageBubble>(styled).skin?.cornerCut, 10);
    expect(MediaQuery.disableAnimationsOf(tester.element(styled)), isTrue);
    expect(reads, contains('p1'));
    expect(replies.first, contains('"partnerBubbleItem":"bubble.verdict"'));
    expect(replies.first, isNot(contains('"p1"')));
    expect(replies.first, isNot(contains('"version"')));
    chat.requestOpen('p2');
    await pumpFor(tester, const Duration(seconds: 1));
    expect(reads, contains('p2'));
    expect(incoming, findsOneWidget);
    expect(styled, findsNothing);
    await tester.pumpWidget(const SizedBox());
    owner.dispose();
    await pumpFor(tester, const Duration(seconds: 1));
  });

  testWidgets('trade chat opens inside the panel and catches up on reopening', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    capabilities = [...capabilities, 'marketplace.chat'];
    final relay = MenuPageRelay(_channel)
      ..update(opening: 4, wanted: true, enabled: true);
    final owner = MenuMarketplaceOwner(relay);
    await tester.pumpWidget(_app(owner));
    await pumpFor(tester, const Duration(seconds: 1));
    final chat = tester
        .widget<MarketplacePage>(find.byType(MarketplacePage))
        .controller
        .tradeChat;
    expect(chat, isNotNull);
    expect(chat!.supported, isTrue);

    requests.clear();
    chat.requestShow();
    await pumpFor(tester, const Duration(seconds: 1));
    final view = find.byKey(const Key('menu-trade-chat'));
    expect(view, findsOneWidget);
    expect(requests, contains('marketplace.chat'));
    expect(
      Navigator.of(tester.element(view)),
      isNot(same(Navigator.of(tester.element(view), rootNavigator: true))),
    );
    // A second request while it is open goes to the open view.
    chat.requestShow();
    await pumpFor(tester, const Duration(milliseconds: 500));
    expect(view, findsOneWidget);
    await tester.tap(find.byKey(const Key('menu-trade-chat-close')));
    await pumpFor(tester, const Duration(seconds: 1));
    expect(view, findsNothing);

    // Hidden: no pushes reach the menu. Reopening reads what was missed.
    relay.update(opening: 4, wanted: false, enabled: true);
    await tester.pumpWidget(const SizedBox());
    requests.clear();
    relay.update(opening: 5, wanted: true, enabled: true);
    await tester.pumpWidget(_app(owner));
    await pumpFor(tester, const Duration(seconds: 1));
    expect(requests, contains('marketplace.chat'));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    owner.dispose();
    await pumpFor(tester, const Duration(seconds: 1));
  });

  testWidgets('retained content stays covered until the opening is verified', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final relay = MenuPageRelay(_channel)
      ..update(opening: 4, wanted: true, enabled: true);
    final owner = MenuMarketplaceOwner(relay);
    await tester.pumpWidget(_app(owner));
    await pumpFor(tester, const Duration(seconds: 1));
    final first = tester.widget<MarketplacePage>(find.byType(MarketplacePage));
    relay.update(opening: 4, wanted: false, enabled: true);
    await tester.pumpWidget(const SizedBox());

    holdHello = Completer();
    relay.update(opening: 5, wanted: true, enabled: true);
    await tester.pumpWidget(_app(owner));
    await pumpFor(tester, const Duration(seconds: 1));
    expect(find.byType(MarketplacePage), findsNothing);

    // The greeting shows another primary composition: nothing old is reused.
    relayId = 2;
    holdHello!.complete();
    await pumpFor(tester, const Duration(seconds: 1));
    final second = tester.widget<MarketplacePage>(find.byType(MarketplacePage));
    expect(identical(first.controller, second.controller), isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    owner.dispose();
    await pumpFor(tester, const Duration(seconds: 6));
  });

  test('the hall panel starts from the approved size and stays on screen', () {
    final spec = menuBridgePanelSpecs(
      hasHangar: false,
      hasLocalTools: false,
      profileIds: const [],
      relayPages: const {'marketplace'},
    ).singleWhere((panel) => panel.id == 'marketplace');
    expect(spec.minimumSize, const Size(900, 600));
    expect(
      spec.viewportBounds!(const Size(1920, 1080)).size,
      const Size(1180, 760),
    );
    final small = spec.viewportBounds!(const Size(1280, 720));
    expect(small.size, const Size(1180, 600));
    expect(
      (const Offset(0, 0) & const Size(1280, 720)).contains(small.center),
      isTrue,
    );
    expect(
      menuBridgePanelSpecs(
        hasHangar: false,
        hasLocalTools: false,
        profileIds: const [],
      ).any((panel) => panel.id == 'marketplace'),
      isFalse,
    );
  });
}
