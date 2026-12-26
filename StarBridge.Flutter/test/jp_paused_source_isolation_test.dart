import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/presence/manual_presence.dart';
import 'package:starbridge_flutter/app/presence/manual_presence_widgets.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_image_scope.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_port.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_page.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';
import 'package:starbridge_flutter/shared/relay_service_banner.dart';

import 'app/presence/manual_presence_test.dart' show state;
import 'features/friends/social_layout_test.dart' show loadFonts, size;
import 'jp_paused_preview_test.dart' show save;

class _Scope implements LocalHangarImageScopePort {
  String? saved;
  @override
  bool get imageScopeAvailable => true;

  @override
  Future<LocalHangarImageScopeResult> setImageScope(String scope) async {
    saved = scope;
    return LocalHangarImageScopeResult(
      catalogOnly: scope == 'catalog',
      synced: false,
    );
  }
}

class _Fixture {
  final source = ValueNotifier(state(PresenceVisibility.online));
  late final control = ManualPresenceController(
    source: source,
    write: (mode, _) async => source.value = state(mode),
  );
  final scope = _Scope();
  int reads = 0, writes = 0;
  bool localOnly = false;
  late final NotificationInboxController inbox;

  _Fixture(Set<RelayService> paused) {
    relayServices.apply({
      for (final s in RelayService.values)
        s.name: paused.contains(s) ? 'paused' : 'normal',
    }, null);
    final pair = InMemoryBridgeConnection.createPair();
    final session =
        BridgeClientSession(connection: pair.client, sessionGeneration: 1)
          ..acceptHostCapabilities([
            'notificationInbox.read',
            'notificationInbox.markRead',
          ]);
    const owner = BridgeAccountContext(
      environment: 'test',
      authority: 'starbridge-relay-test',
      subject: 'test',
    );
    final sub = pair.host.incoming.listen((r) {
      if (r.name == 'notificationInbox.read') reads++;
      if (r.name == 'notificationInbox.markRead') writes++;
      pair.host.send(
        BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'response',
          name: r.name,
          correlationId: r.correlationId,
          sessionGeneration: 1,
          accountContext: owner,
          status: 'ok',
          payload: {
            'schemaVersion': 1,
            if (r.name == 'account.getCurrent') 'state': 'legacySignedIn',
            if (r.name == 'notificationInbox.markRead') ...{
              'confirmed': true,
              if (localOnly)
                'results': [
                  {
                    'reference': 'a' * 32,
                    'confirmed': false,
                    'localOnly': true,
                  },
                ],
            },
            if (r.name == 'notificationInbox.read') ...{
              'sources': {
                'relay': {'mode': 'paused', 'ok': false, 'count': 0},
                'scm': {'ok': true, 'count': 1, 'hasMore': false},
              },
              'unreadCount': 1,
              'items': [
                {
                  'reference': 'a' * 32,
                  'eventKey': 'b' * 64,
                  'category': 'system',
                  'priority': 'normal',
                  'title': '账号通知',
                  'body': '你的个人资料已更新。',
                  'createdAt': '2026-12-16T21:30:00Z',
                  'read': false,
                  'actionTarget': '',
                  'actionLabel': '',
                  'isAvailable': true,
                },
              ],
            },
          },
        ),
      );
    });
    inbox = NotificationInboxController(session);
    addTearDown(() async {
      inbox.dispose();
      control.dispose();
      source.dispose();
      await sub.cancel();
      await session.close();
      await pair.host.close();
      relayServices.reset();
    });
  }

  Widget get visibility => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      const RelayServiceBanner([RelayService.presence]),
      ManualPresenceBadge(controller: control),
      ManualPresenceChoices(controller: control),
    ],
  );
  Widget get images => LocalHangarImageScopeSection(
    ship: const LocalHangarShip(id: 'fixture', title: '探索船'),
    port: scope,
    onChanged: () {},
  );
  Widget get notices => NotificationInboxPage(controller: inbox);
}

Future<void> _pump(WidgetTester tester, Widget body, {Key? capture}) async {
  const locale = Locale('zh', 'CN');
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: locale,
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [
        AppStringsDelegate(),
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: buildStarBridgeTheme(
        FutureRestraintStyle.resolve(AppearanceMode.dark),
        locale,
      ),
      home: RepaintBoundary(
        key: capture,
        child: Scaffold(body: body),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadFonts);
  testWidgets('paused presence keeps invisible selectable', (tester) async {
    final f = _Fixture({RelayService.presence});
    await _pump(tester, f.visibility);
    await tester.tap(find.byKey(const Key('manual-presence-invisible')));
    await tester.pumpAndSettle();
    expect(f.control.snapshot.confirmedMode, PresenceVisibility.invisible);
    expect(f.control.failed, isFalse);
  });
  testWidgets('paused ship images keep catalog scope selectable', (
    tester,
  ) async {
    final f = _Fixture({RelayService.shipImages});
    await _pump(tester, f.images);
    await tester.tap(find.text('只用图鉴图'));
    await tester.pumpAndSettle();
    expect(f.scope.saved, 'catalog');
    expect(find.textContaining('副本待处理'), findsOneWidget);
  });
  testWidgets('paused notifications keep SCM refresh and read receipts', (
    tester,
  ) async {
    final f = _Fixture({RelayService.notifications});
    await f.inbox.refresh();
    await _pump(tester, f.notices);
    final before = f.reads;
    await tester.tap(find.byKey(const Key('notification-refresh')));
    await tester.pumpAndSettle();
    expect(f.reads, greaterThan(before));
    expect(find.text('账号通知'), findsOneWidget);
    expect(await f.inbox.markRead(f.inbox.items), isTrue);
    await tester.pumpAndSettle();
    expect(f.writes, greaterThan(0));
    expect(f.inbox.unread.value, 0);
  });

  testWidgets('paused relay read stays local across refresh', (tester) async {
    final f = _Fixture({});
    expect(await f.inbox.refresh(), isTrue);
    f.localOnly = true;
    relayServices.apply({
      for (final s in RelayService.values)
        s.name: s == RelayService.notifications ? 'paused' : 'normal',
    }, null);
    expect(await f.inbox.markRead(f.inbox.items), isTrue);
    expect(f.inbox.error, isNull);
    expect(f.reads, 1);
    expect(await f.inbox.refresh(), isTrue);
    expect(f.inbox.items.single.read, isTrue);
    expect(f.writes, 1);
  });

  final root = Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'];
  if (root == null) return;
  testWidgets('中转暂停时，隐身、图片范围、收件箱仍然可用', (tester) async {
    final old = debugDisableShadows;
    debugDisableShadows = false;
    size(tester, const Size(1240, 780));
    final f = _Fixture({
      RelayService.presence,
      RelayService.shipImages,
      RelayService.notifications,
    });
    await f.inbox.refresh();
    final key = GlobalKey();
    final data = await rootBundle.load('assets/achievements/collection-3.png');
    final avatar = MemoryImage(Uint8List.sublistView(data));
    await _pump(
      tester,
      Padding(
        padding: const EdgeInsets.all(24),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Card(
                elevation: 6,
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          ClipOval(
                            child: Image(image: avatar, width: 56, height: 56),
                          ),
                          const SizedBox(width: 16),
                          const Text('白昼'),
                        ],
                      ),
                      f.visibility,
                      const Divider(height: 36),
                      f.images,
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 20),
            Expanded(child: Card(elevation: 6, child: f.notices)),
          ],
        ),
      ),
      capture: key,
    );
    await tester.runAsync(() => precacheImage(avatar, key.currentContext!));
    await tester.tap(find.byKey(const Key('manual-presence-invisible')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('只用图鉴图'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widgetList<RawImage>(find.byType(RawImage))
          .any((w) => w.image != null),
      isTrue,
    );
    expect(find.text('账号通知'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.runAsync(() async {
      final folder = await Directory('$root/jp-banner').create(recursive: true);
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      try {
        await save(
          image,
          File('${folder.path}/B-source-isolation-zh-CN-dark.png'),
        );
      } finally {
        image.dispose();
      }
    });
    await tester.pumpWidget(const SizedBox.shrink());
    // The framework checks painting debug flags before tearDown callbacks run.
    debugDisableShadows = old;
  });
}
