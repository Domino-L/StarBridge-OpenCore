import 'dart:async';
import 'dart:convert';

import 'menu_retry_page_cases.dart';
import 'menu_read_timers.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_fleet_page.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_overlay_theme.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_page_relay.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_dialog.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_activity_section.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_page.dart';
import 'package:starbridge_flutter/features/onboarding/connection_mode_port.dart';
import 'package:starbridge_flutter/platform/bridge/activity_protocol.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';
import 'package:starbridge_flutter/platform/window/menu_bridge_relay.dart';

import '../../_support/restricted_files.dart';
import '../../_support/organization_poll_fixture.dart';
import '../../features/communities/community_announcements_test.dart'
    show announcementAuthor, announcementPage, announcementRow, target;
import '../../features/friends/social_layout_test.dart' show loadFonts;
import '../../_support/organization_event_fixture.dart';

part 'menu_fleet_retry_cases.dart';

const _primary = MethodChannel('test/fleet-primary');
const _surface = MethodChannel('test/fleet-surface');
const _owner = BridgeAccountContext(
  environment: 'test',
  authority: 'test',
  subject: 'owner',
);

/// The primary engine's Host, answering the main fleet reads.
final class _Host {
  _Host() {
    final pair = InMemoryBridgeConnection.createPair();
    connection = pair.host;
    session = BridgeClientSession(connection: pair.client, sessionGeneration: 3)
      ..acceptHostCapabilities(const {
        'account.getCurrent',
        'officialFleet.getCurrent',
        'officialFleet.getMembers',
        'officialFleet.governanceRole',
        'organizationActivities.setScope',
        'organizationActivities.read',
      });
    pair.host.incoming.listen(_answer);
  }
  late final dynamic connection;
  late final BridgeClientSession session;
  final seen = <String>[];
  final scopeIntents = <Object?>[];
  bool hasPoll = false, hasEvent = false;
  String? announcementBody;
  String? activityError;
  String? readError;
  String? accountError;
  int accountSchema = 1;
  Completer<void>? accountReady;

  Future<void> invalidateActivities() async {
    await connection.send(
      const BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'event',
        name: 'organizationActivities.invalidated',
        sessionGeneration: 3,
        sequence: 1,
        payload: {'schemaVersion': 1, 'scopeRef': 'fake-activity-scope'},
      ),
    );
  }

  Future<void> _answer(BridgeEnvelope request) async {
    seen.add(request.name);
    if (request.name == 'account.getCurrent') await accountReady?.future;
    if (request.name == 'organizationActivities.setScope' &&
        !request.payload.containsKey('scopeRef')) {
      scopeIntents.add(request.payload['openIntent']);
    }
    final payload = switch (request.name) {
      'account.getCurrent' => {
        'schemaVersion': accountSchema,
        'state': 'signedIn',
        'displayName': 'Aster Lin',
      },
      'officialFleet.getCurrent' => {
        'schemaVersion': 1,
        'state': 'member',
        'fleet': {
          'sourceRef': 'officialFleet:7',
          'sid': 'ASTER',
          'name': "Aster's Wing",
          'logoUrl': null,
          'officialRankName': 'Officer',
          'officialRankValue': 2, // D786: Officer, 4★ (stars = 6 - value)
          'profile': null,
        },
        'freshness': 'live',
        'resourceVersion': 11,
        'observedAtUtc': '2026-09-01T12:00:00Z',
      },
      'officialFleet.communication' when announcementBody != null =>
        switch (request.payload['action']) {
          'open' => {
            'schemaVersion': 1,
            'sourceRef': 'officialFleet:7',
            'targetRef': target,
            'name': "Aster's Wing",
            'announcementsAvailable': true,
            'chatAvailable': false,
            'chatSendAvailable': false,
            'readReceiptsAvailable': false,
          },
          'announcements' => {
            ...announcementPage(),
            'canManage': false,
            'current': {
              ...announcementRow(),
              'content': announcementBody,
              'author': announcementAuthor(hasAvatar: false),
              'editor': announcementAuthor(hasAvatar: false),
            },
          },
          _ => null,
        },
      'organizationActivities.setScope' => {
        'schemaVersion': 1,
        if (request.payload.containsKey('scopeRef'))
          'closed': true
        else
          'scopeRef': 'fake-activity-scope',
      },
      'organizationActivities.read' => {
        'schemaVersion': 1,
        'complete': false,
        if (hasEvent) 'features': ['events'],
        'organizations': [
          if (hasEvent)
            {
              ...eventOrganization(),
              'scopeType': 'OFFICIAL_FLEET',
              'scopeId': '7',
            }
          else if (hasPoll)
            pollOrganization('OFFICIAL_FLEET', '7', [pollFixture()]),
        ],
      },
      _ => null,
    };
    final error = request.name == 'account.getCurrent'
        ? accountError
        : request.name == 'officialFleet.getCurrent'
        ? readError
        : request.name == 'organizationActivities.read'
        ? activityError
        : null;
    await connection.send(
      BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'response',
        name: request.name,
        correlationId: request.correlationId,
        sessionGeneration: request.sessionGeneration,
        accountContext: _owner,
        payload: payload ?? const {},
        status: payload == null || error != null ? 'error' : 'ok',
        error: payload == null || error != null
            ? BridgeErrorBody(
                code: error ?? 'test.unanswered',
                message: error ?? 'test.unanswered',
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
  late _Host host;
  late MenuBridgeRelay primary;
  late MenuPageRelay menu;
  const opening = 9;
  late int currentOpening;
  Completer<void>? holdHello;

  setUp(() {
    currentOpening = opening;
    holdHello = null;
    host = _Host();
    menu = MenuPageRelay(_surface);
    primary = MenuBridgeRelay(
      host.session,
      mode: () => _Online(),
      channel: _primary,
      ownProfile: () => const AccountProfile(
        displayName: 'Aster Lin',
        email: 'aster@example.invalid',
      ),
    );
    messenger.setMockMethodCallHandler(_primary, (call) async {
      if (call.method == 'bridgeEvent') menu.accept(call.arguments);
      return null;
    });
    messenger.setMockMethodCallHandler(_surface, (call) async {
      if ((call.arguments as Map)['action'] == 'hello') {
        await holdHello?.future;
      }
      return primary.handle(
        call.arguments,
        opening: currentOpening,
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

  Future<MenuFleetOwner> mountMenu(
    WidgetTester tester,
    double width, {
    Duration wait = const Duration(seconds: 2),
  }) async {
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
              key: const Key('menu-activity-golden'),
              child: MenuFleetPage(owner: owner),
            ),
          ),
        ),
      ),
    );
    await pumpFor(tester, wait);
    return owner;
  }

  menuRetryPageCases(
    'fleet',
    pump: pumpFor,
    mount: (tester) async {
      host.readError = 'bridge.mode_changing';
      final owner = await mountMenu(
        tester,
        1350,
        wait: const Duration(milliseconds: 500),
      );
      final page = owner.content!;
      return MenuRetryPageCase(
        reads: () =>
            host.seen.where((r) => r == 'officialFleet.getCurrent').length,
        pending: () => page.retryPending,
        failed: () => page.module.projection.value.failureKey != null,
        recovered: () =>
            page.module.projection.value.fleet != null &&
            page.module.projection.value.failureKey == null,
        clearFailure: () => host.readError = null,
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

  _fleetReviewCases(
    () => host,
    () => menu,
    (tester) =>
        mountMenu(tester, 1350, wait: const Duration(milliseconds: 500)),
    (tester, owner) async {
      await tester.pumpWidget(const SizedBox.shrink());
      owner.dispose();
      primary.dispose();
      menu.dispose();
      await tester.runAsync(host.session.close);
    },
    pumpFor,
  );

  // 0.7.3 enables the tab only with a legacy announcement or rally capability.
  testWidgets(
    'menu fleet shows calendar and schedule only with the host capability',
    (tester) async {
      host.hasEvent = true;
      host.session.acceptHostCapabilities([
        ...host.session.hostCapabilities,
        activityEventsCapability,
      ]);
      final owner = await mountMenu(tester, 1350);
      try {
        await tester.tap(
          find.byKey(const Key('official-fleet-tab-broadcasts')),
        );
        await pumpFor(tester, const Duration(seconds: 2));
        expect(find.byKey(const Key('activity-calendar')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('event-stage:$eventId')),
          findsOneWidget,
        );
        expect(host.scopeIntents.single, isTrue);
        await tester.tap(find.byKey(const Key('activity-calendar')));
        await pumpFor(tester, const Duration(milliseconds: 300));
        expect(
          find.byKey(const Key('activity-all-events-page')),
          findsOneWidget,
        );
        expect(find.byType(Dialog), findsNothing);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        owner.dispose();
        primary.dispose();
        menu.dispose();
        await tester.runAsync(host.session.close);
      }
    },
  );

  for (final (code, legacy) in [
    ('activities.unavailable', false),
    ('activities.upgradeRequired', false),
    ('activities.unavailable', true),
  ]) {
    testWidgets(
      'menu ready to $code keeps the 0.7.3 activity tab '
      '(${legacy ? 'enabled by announcements' : 'disabled'}) and drops polls',
      (tester) async {
        tester.view.physicalSize = const Size(1350, 880);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final semantics = tester.ensureSemantics();
        host.hasPoll = true;
        if (legacy) {
          host.announcementBody = 'Fleet announcement text';
          host.session.acceptHostCapabilities([
            ...host.session.hostCapabilities,
            'officialFleet.communication',
          ]);
        }
        final owner = await mountMenu(tester, 1350);
        final tab = find.byKey(const Key('official-fleet-tab-broadcasts'));
        try {
          await tester.tap(tab);
          await pumpFor(tester, const Duration(seconds: 2));
          expect(find.byKey(ValueKey('poll-stage:$pollId')), findsOneWidget);
          final schedule = find.byKey(const Key('activity-shelf-schedule'));
          Finder insideSchedule(Finder matching) =>
              find.descendant(of: schedule, matching: matching);
          expect(insideSchedule(find.text('日程')), findsOneWidget);
          expect(insideSchedule(find.text('即将开放')), findsOneWidget);
          expect(insideSchedule(find.byType(InkWell)), findsNothing);
          expect(insideSchedule(find.byType(ButtonStyleButton)), findsNothing);
          for (final key in [
            'activity-calendar',
            'activity-create-event',
            'activity-all-events',
            'activity-event-convert',
          ]) {
            expect(find.byKey(ValueKey(key)), findsNothing);
          }
          // The only poll is on the stage, so no "no open poll" row; only the
          // legacy announcement (when present) takes a shelf of its own.
          expect(
            find.byKey(const Key('activity-shelf-poll')).evaluate().length +
                find
                    .byKey(const Key('activity-shelf-announcement'))
                    .evaluate()
                    .length,
            legacy ? 1 : 0,
          );
          // D204: today's sign is never on the activity page.
          expect(
            find.byKey(const Key('activity-shelf-fortune')).evaluate().length +
                find
                    .byKey(const Key('activity-directory-fortune'))
                    .evaluate()
                    .length,
            0,
          );
          host.activityError = code;
          await tester.runAsync(host.invalidateActivities);
          await pumpFor(tester, const Duration(seconds: 2));
          // Closed activities look like 0.7.3: the tab stays (0.7.3 always shows it), polls go.
          expect(tab, findsOneWidget);
          expect(
            find.descendant(of: tab, matching: find.text('活动')),
            findsOneWidget,
          );
          expect(
            tester.getSemantics(tab),
            isSemantics(hasEnabledState: true, isEnabled: legacy),
          );
          expect(find.byKey(ValueKey('poll-stage:$pollId')), findsNothing);
          expect(find.byKey(const Key('activity-create-poll')), findsNothing);
          // D204: the page stays; a blocked page's schedule row, if shown,
          // only says "unavailable" and carries no real schedule.
          for (final row
              in find.byKey(const Key('activity-shelf-schedule')).evaluate()) {
            expect(
              find.descendant(
                of: find.byWidget(row.widget),
                matching: find.text('暂时不可用'),
              ),
              findsOneWidget,
            );
          }
          expect(find.byKey(const Key('activity-event-shelf')), findsNothing);
          expect(host.scopeIntents, [true]);
          final count = host.seen
              .where((name) => name.startsWith('organizationActivities.'))
              .length;
          await pumpFor(tester, const Duration(seconds: 2));
          expect(
            host.seen.where(
              (name) => name.startsWith('organizationActivities.'),
            ),
            hasLength(count),
          );
          if (code == 'activities.unavailable') {
            host.activityError = null;
            owner.explicitOpen(() => true);
            await pumpFor(tester, const Duration(seconds: 1));
            expect(
              host.scopeIntents.where((value) => value == true),
              hasLength(2),
            );
            expect(tab, findsOneWidget);
          }
        } finally {
          // Handles are checked before tear-downs run.
          semantics.dispose();
          await tester.pumpWidget(const SizedBox.shrink());
          owner.dispose();
          primary.dispose();
          menu.dispose();
          await tester.runAsync(host.session.close);
        }
      },
    );
  }

  testWidgets('legacy fleet announcements restore scroll after collapse', (
    tester,
  ) async {
    // Short enough that the legacy announcement stage must scroll (the stage
    // shows four body lines, so the window, not the body, makes it overflow).
    tester.view.physicalSize = const Size(1350, 340);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // Stays under the 1200-character announcement limit (48 lines = 1151 characters).
    host.announcementBody = List.filled(
      48,
      'Fleet announcement text',
    ).join('\n');
    ActivityProtocol.of(host.session).rememberBlock('activities.unavailable');
    host.session.acceptHostCapabilities([
      ...host.session.hostCapabilities,
      'officialFleet.communication',
    ]);
    final owner = await mountMenu(tester, 1350);
    try {
      final tab = find.byKey(const Key('official-fleet-tab-broadcasts'));
      await tester.tap(tab);
      await pumpFor(tester, const Duration(seconds: 2));
      final page = find.byKey(const Key('organization-activity-page'));
      // D296: the page fills the panel and is never inside a scroll viewport;
      // the long announcement scrolls inside the stage instead.
      expect(
        find.ancestor(of: page, matching: find.byType(Scrollable)),
        findsNothing,
      );
      final module = owner.content!.module;
      expect(
        find.ancestor(
          of: page,
          matching: find.byKey(
            PageStorageKey((
              module,
              module.contextRevision,
              'officialFleet:7',
              OfficialFleetActivitySection,
            )),
          ),
        ),
        findsOneWidget,
      );
      final scrollable = find
          .ancestor(
            of: find.textContaining('Fleet announcement text').first,
            matching: find.byType(Scrollable),
          )
          .first;
      double offset() =>
          tester.state<ScrollableState>(scrollable).position.pixels;
      await tester.drag(scrollable, const Offset(0, -250));
      await pumpFor(tester, const Duration(seconds: 1));
      final saved = offset();
      expect(saved, greaterThan(0));

      // The tab opened the detail view; its header button returns to the overview.
      await tester.tap(find.byKey(const Key('official-fleet-header-expand')));
      await pumpFor(tester, const Duration(seconds: 1));
      expect(page, findsNothing);
      await tester.tap(tab);
      await pumpFor(tester, const Duration(seconds: 1));
      expect(offset(), closeTo(saved, 1));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      owner.dispose();
      primary.dispose();
      menu.dispose();
      await tester.runAsync(host.session.close);
    }
  });

  testWidgets(
    'a reopened menu reprobes activities once on cached fleet verification',
    (tester) async {
      tester.view.physicalSize = const Size(1350, 880);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      host.hasPoll = true;
      final owner = await mountMenu(tester, 1350);
      try {
        final page = owner.content!;
        final tab = find.byKey(const Key('official-fleet-tab-broadcasts'));
        await tester.tap(tab);
        await pumpFor(tester, const Duration(seconds: 2));
        host.activityError = 'activities.unavailable';
        await tester.runAsync(host.invalidateActivities);
        await pumpFor(tester, const Duration(seconds: 1));
        // 0.7.3 keeps the tab when activities are closed.
        expect(tab, findsOneWidget);
        expect(find.byKey(ValueKey('poll-stage:$pollId')), findsNothing);
        expect(host.scopeIntents, [true]);

        menu.fromSnapshot(currentOpening, false, const {});
        primary.retire();
        currentOpening++;
        holdHello = Completer<void>();
        menu.fromSnapshot(currentOpening, true, primary.presentation);
        expect(owner.content, isNull);
        host.activityError = null;
        owner.explicitOpen(() => true);
        holdHello!.complete();
        await pumpFor(tester, const Duration(seconds: 2));

        expect(owner.content, same(page));
        expect(host.scopeIntents.where((value) => value == true), hasLength(2));
        expect(tab, findsOneWidget);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        owner.dispose();
        primary.dispose();
        menu.dispose();
        await tester.runAsync(host.session.close);
      }
    },
  );

  testWidgets(
    'fleet clicks before hello cannot reprobe a new activity generation',
    (tester) async {
      final protocol = ActivityProtocol.of(host.session)
        ..acceptConnection(1)
        ..rememberBlock('activities.unavailable');
      holdHello = Completer<void>();
      final owner = MenuFleetOwner(menu);
      menu.fromSnapshot(opening, true, primary.presentation);
      owner.explicitOpen(() => true);
      owner.attach();
      try {
        protocol.acceptConnection(2);
        holdHello!.complete();
        await pumpFor(tester, const Duration(seconds: 1));
        expect(owner.content, isNotNull);
        expect(host.scopeIntents, isEmpty);
      } finally {
        owner.detach();
        owner.dispose();
        primary.dispose();
        menu.dispose();
        await tester.runAsync(host.session.close);
      }
    },
  );

  for (final (width, layout) in [(1100.0, 'compact'), (760.0, 'stacked')]) {
    final golden = 'goldens/menu-activity-$layout.png';
    restrictedTestWidgets('menu activity uses the $layout golden', (tester) async {
      await loadFonts();
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final owner = await mountMenu(tester, width);
      try {
        await tester.tap(
          find.byKey(const Key('official-fleet-tab-broadcasts')),
        );
        await pumpFor(tester, const Duration(seconds: 2));
        expect(find.byKey(Key('activity-layout-$layout')), findsOneWidget);
        await expectLater(
          find.byKey(const Key('menu-activity-golden')),
          matchesGoldenFile(golden),
        );
      } finally {
        // Same teardown as the other activity cases: closing the session also ends the
        // scope-close request, whose 15 s timeout would otherwise stay pending.
        await tester.pumpWidget(const SizedBox.shrink());
        owner.dispose();
        primary.dispose();
        menu.dispose();
        await tester.runAsync(host.session.close);
      }
    }, kind: 'golden', path: 'test/app/menu_overlay/$golden');
  }

  testWidgets('the client main fleet page reads through the relay, and its '
      'dialogs stay in the panel', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final owner = await mountMenu(tester, 1180);
    expect(find.byType(OfficialFleetPage), findsOneWidget);
    expect(host.seen, contains('officialFleet.getCurrent'));
    expect(find.textContaining("Aster's Wing"), findsWidgets);
    expect(menu.ownProfile?.displayName, 'Aster Lin');
    expect(menu.ownProfile?.email, isNull);
    expect(host.seen, isNot(contains('officialFleet.governanceRole')));

    final page = tester.element(find.byType(OfficialFleetPage));
    unawaited(
      showStarBridgeDialog<void>(
        page,
        builder: (_) => const Text('fleet-dialog'),
      ),
    );
    await pumpFor(tester, const Duration(seconds: 1));
    final dialog = find.text('fleet-dialog');
    expect(dialog, findsOneWidget);
    expect(
      Navigator.of(tester.element(dialog)),
      isNot(same(Navigator.of(tester.element(dialog), rootNavigator: true))),
    );

    // Escape closes the panel's dialog, as in the client.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await pumpFor(tester, const Duration(seconds: 1));
    expect(dialog, findsNothing);
    expect(find.byType(OfficialFleetPage), findsOneWidget);

    // Done in the client only: answered in the menu, a notice in the panel.
    final session = (await tester.runAsync(menu.connect))!;
    Object? failure;
    unawaited(
      session
          .request(
            'account.refreshRsiData',
            payload: const {'schemaVersion': 1},
            accountContext: _owner,
          )
          .then<void>((_) {}, onError: (Object error) => failure = error),
    );
    await pumpFor(tester, const Duration(seconds: 1));
    expect(failure, isNotNull);
    expect(host.seen, isNot(contains('account.refreshRsiData')));
    final notice = find.byKey(const Key('menu-client-only'));
    expect(notice, findsOneWidget);
    expect(find.text('请在客户端里操作'), findsOneWidget);
    expect(
      Navigator.of(tester.element(notice)),
      isNot(same(Navigator.of(tester.element(notice), rootNavigator: true))),
    );
    await tester.tap(find.text('知道了'));
    await pumpFor(tester, const Duration(seconds: 1));
    expect(notice, findsNothing);

    await tester.tap(find.byKey(const Key('official-fleet-tab-broadcasts')));
    await pumpFor(tester, const Duration(seconds: 1));
    expect(find.byKey(const Key('organization-activity-page')), findsOneWidget);
    expect(host.scopeIntents, [true]);
    expect(
      host.seen,
      containsAllInOrder([
        'organizationActivities.setScope',
        'organizationActivities.read',
      ]),
    );
    expect(
      MenuBridgeRelay.communityRequests,
      containsAll([
        'organizationActivities.setScope',
        'organizationActivities.read',
      ]),
    );

    // Hidden: the own profile goes, the page shows loading on return.
    menu.update(opening: opening, wanted: false, enabled: true);
    expect(menu.ownProfile, isNull);
    await tester.pumpWidget(const SizedBox());
    await pumpFor(tester, const Duration(seconds: 1));
    owner.dispose();
    await menu.release();
    await pumpFor(tester, const Duration(seconds: 1));
  });
}
