import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_fleet_page.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_overlay_theme.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_page_relay.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_passive_count.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/onboarding/connection_mode_port.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';
import 'package:starbridge_flutter/platform/window/menu_bridge_relay.dart';

import '../../features/friends/social_layout_test.dart' show loadFonts;
import '../../features/official_fleet/official_fleet_runtime_members_test.dart'
    show connectedPage;

const _primary = MethodChannel('test/fleet-overview-primary');
const _surface = MethodChannel('test/fleet-overview-surface');
const _owner = BridgeAccountContext(
  environment: 'fixture',
  authority: 'scm',
  subject: 'synthetic',
);

/// The client's Host for the in-game menu: fleet, account and the r54 list.
final class _Host {
  _Host() {
    final pair = InMemoryBridgeConnection.createPair();
    connection = pair.host;
    session = BridgeClientSession(connection: pair.client, sessionGeneration: 3)
      ..acceptHostCapabilities(const {
        'account.getCurrent',
        'officialFleet.getCurrent',
        'officialFleet.getMembers',
        'officialFleet.connectedMembers',
      });
    pair.host.incoming.listen(_answer);
  }
  late final dynamic connection;
  late final BridgeClientSession session;
  final seen = <String>[];

  Future<void> _answer(BridgeEnvelope request) async {
    if (request.name == 'bridge.cancel') return;
    seen.add(request.name);
    final payload = switch (request.name) {
      'account.getCurrent' => {
        'schemaVersion': 1,
        'state': 'signedIn',
        'displayName': 'Test Pilot',
      },
      'officialFleet.getCurrent' => {
        'schemaVersion': 1,
        'state': 'member',
        'fleet': {
          'sourceRef': 'officialFleet:7',
          'sid': 'TESTFLT',
          'name': '测试舰队',
          'logoUrl': null,
          'officialRankName': 'Officer',
          'officialRankValue': 2,
          'profile': null,
        },
        'freshness': 'live',
        'resourceVersion': 11,
        'observedAtUtc': '2026-09-01T12:00:00Z',
      },
      'officialFleet.getConnectedMembers' => connectedPage(count: 12),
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
        payload: payload ?? const {},
        status: payload == null ? 'error' : 'ok',
        error: payload == null
            ? const BridgeErrorBody(
                code: 'test.unanswered',
                message: 'test.unanswered',
                retryable: false,
              )
            : null,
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
  const opening = 9;
  late _Host host;
  late MenuBridgeRelay primary;
  late MenuPageRelay menu;

  setUp(() {
    host = _Host();
    menu = MenuPageRelay(_surface);
    primary = MenuBridgeRelay(
      host.session,
      mode: () => _Online(),
      channel: _primary,
      ownProfile: () => const AccountProfile(
        displayName: 'Test Pilot',
        email: 'pilot@example.invalid',
      ),
    );
    messenger.setMockMethodCallHandler(_primary, (call) async {
      if (call.method == 'bridgeEvent') menu.accept(call.arguments);
      return null;
    });
    messenger.setMockMethodCallHandler(_surface, (call) async {
      return primary.handle(
        call.arguments,
        opening: opening,
        isCurrent: () => true,
      );
    });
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

  testWidgets('menu fleet overview shows the r54 online and in-game counts', (
    tester,
  ) async {
    const width = 1350.0;
    final capture = Platform.environment['MENU_FLEET_OVERVIEW_CAPTURE'];
    if (capture != null) {
      await loadFonts();
      // The SID and the deck numbers use these; loadFonts leaves them out.
      for (final (family, asset) in [
        ('Source Code Pro', 'assets/fonts/SourceCodeVF-Upright.ttf'),
        ('Rajdhani', 'assets/fonts/Rajdhani-Bold.ttf'),
        ('Rajdhani', 'assets/fonts/Rajdhani-Medium.ttf'),
      ]) {
        await (FontLoader(family)..addFont(rootBundle.load(asset))).load();
      }
      debugDisableShadows = false;
      tester.view.physicalSize = const Size(width, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }
    menu.fromSnapshot(opening, true, primary.presentation);
    final owner = MenuFleetOwner(menu);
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
            width: width,
            height: 760,
            child: RepaintBoundary(
              key: const Key('menu-fleet-overview-capture'),
              child: MenuFleetPage(owner: owner),
            ),
          ),
        ),
      ),
    );
    try {
      // Fleet read, then the overview read, then the deck's count-up.
      await pumpFor(tester, const Duration(seconds: 5));
      if (capture != null) {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(const Key('menu-fleet-overview-capture')),
        );
        await tester.runAsync(() async {
          final image = await boundary.toImage();
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          File(capture).writeAsBytesSync(bytes!.buffer.asUint8List());
        });
      }
      Finder count(int value) => find.byWidgetPredicate(
        (widget) => widget is StarBridgePassiveCount && widget.value == value,
      );
      // r54 online and in-game counts; the connected list never knows the
      // RSI total or the requestable ships, so neither reads as 0.
      expect(find.text('可见在线'), findsOneWidget);
      expect(count(12), findsOneWidget);
      expect(find.text('游戏中'), findsOneWidget);
      expect(count(6), findsOneWidget);
      expect(find.text('官网成员'), findsNothing);
      expect(find.text('还没有成员共享舰船'), findsNothing);
      expect(host.seen, contains('officialFleet.getConnectedMembers'));
    } finally {
      debugDisableShadows = true;
      await tester.pumpWidget(const SizedBox.shrink());
      owner.dispose();
      primary.dispose();
      menu.dispose();
      await tester.runAsync(host.session.close);
    }
  });
}
