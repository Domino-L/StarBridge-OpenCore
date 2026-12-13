import 'dart:async';

import 'menu_retry_page_cases.dart';
import 'menu_read_timers.dart';

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:starbridge_flutter/features/common/organization_activity_reader.dart';
import 'package:starbridge_flutter/platform/bridge/activity_protocol.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_communities_page.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_overlay_theme.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_page_relay.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/communities/communities_page.dart';
import 'package:starbridge_flutter/features/communities/community_shortcuts.dart';
import 'package:starbridge_flutter/features/onboarding/connection_mode_port.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_connection.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';
import 'package:starbridge_flutter/platform/window/menu_bridge_relay.dart';

import '../../_support/organization_poll_fixture.dart';
import '../../features/communities/community_workspace_test.dart'
    show workspacePayload;
import '../../features/communities/community_announcements_test.dart'
    show announcementAuthor, announcementPage, announcementRow;

part 'menu_communities_retry_cases.dart';

const _primary = MethodChannel('test/org-primary');
const _surface = MethodChannel('test/org-surface');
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
        'communities.read',
        'communities.workspace',
        'communities.announcements',
        'communities.announcementDetail',
        activityScopeMethod,
        activityReadMethod,
      });
    pair.host.incoming.listen(_answer);
  }
  late final BridgeConnection connection;
  late final BridgeClientSession session;
  final seen = <String>[];
  final scopeIntents = <Object?>[];
  String? activityError;
  String? accountError;
  Completer<void>? accountReady;
  String accountState = 'signedIn';
  String? directoryError;
  bool directoryErrorRetryable = false;
  String? directoryNext;
  final expiredCursors = <String>{};
  String? heldDirectoryQuery;
  bool malformedDirectory = false;
  final directoryContexts = <BridgeAccountContext?>[];
  final directoryViews = <Object?>[];
  int sequence = 0;
  Future<void> signal(String name, {int generation = 3}) async {
    await connection.send(
      BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'event',
        name: name,
        sessionGeneration: generation,
        sequence: ++sequence,
        payload: {'schemaVersion': 1, 'scopeRef': 'example-scope'},
      ),
    );
  }

  Future<void> _answer(BridgeEnvelope request) async {
    seen.add(request.name);
    if (request.name == 'account.getCurrent') await accountReady?.future;
    if (request.name == 'communities.read') {
      directoryContexts.add(request.accountContext);
      directoryViews.add(request.payload['view']);
      if (heldDirectoryQuery == request.payload['query']) return;
    }
    if (request.name == activityScopeMethod &&
        !request.payload.containsKey('scopeRef')) {
      scopeIntents.add(request.payload['openIntent']);
    }
    final payload = switch (request.name) {
      'account.getCurrent' => {
        'schemaVersion': 1,
        'state': accountState,
        'displayName': 'Aster Lin',
      },
      'communities.read' => {
        'schemaVersion': 1,
        'view': request.payload['view'],
        'query': request.payload['query'],
        'totalCount': 1,
        'next': directoryNext,
        'items': [
          {
            'targetRef': 'a' * 32,
            'organizationRef': 'b' * 32,
            'name': 'Organization A',
            'relationship': 'member',
            'joinMode': 'direct',
            'actions': malformedDirectory ? false : <String>[],
            'accountId': 'private-account-fixture',
            'memberId': 'private-member-fixture',
            'userId': 'private-user-fixture',
            'email': 'private@example.invalid',
            'description': '',
            'language': '',
            'activeTime': '',
          },
        ],
      },
      'communities.workspace' => workspacePayload(),
      'communities.announcements' => {
        ...announcementPage(),
        'canManage': false,
        'current': {
          ...announcementRow(),
          'author': announcementAuthor(hasAvatar: false),
          'editor': announcementAuthor(hasAvatar: false),
        },
      },
      activityScopeMethod => {
        'schemaVersion': 1,
        if (request.payload.containsKey('scopeRef'))
          'closed': true
        else
          'scopeRef': 'example-scope',
      },
      activityReadMethod => {
        'schemaVersion': 1,
        'complete': true,
        'organizations': [
          pollOrganization('COMMUNITY', 'ORG_A', [pollFixture()]),
        ],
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
          'officialRankValue': 4,
          'profile': null,
        },
        'freshness': 'live',
        'resourceVersion': 11,
        'observedAtUtc': '2026-09-01T12:00:00Z',
      },
      _ => null,
    };
    final error = switch (request.name) {
      'account.getCurrent' => accountError,
      activityReadMethod => activityError,
      'communities.read' =>
        expiredCursors.contains(request.payload['after'])
            ? 'communities.refreshRequired'
            : directoryError,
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
        status: payload == null || error != null ? 'error' : 'ok',
        error: payload == null || error != null
            ? BridgeErrorBody(
                code: error ?? 'test.unanswered',
                message: 'Fixture',
                retryable:
                    error == 'account.credential_temporarily_unavailable' ||
                    request.name == 'communities.read' &&
                        directoryErrorRetryable,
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
  late List<Map<String, Object?>> directoryReplies;
  late List<BridgeEnvelope> directoryRequests;
  late List<BridgeEnvelope> directoryResults;
  late Future<void> Function()? beforeDirectory;
  late bool holdBootstrapEvent;
  late bool dropDirectoryReply;
  const opening = 9;

  setUp(() {
    host = _Host();
    menu = MenuPageRelay(_surface);
    directoryReplies = [];
    directoryRequests = [];
    directoryResults = [];
    beforeDirectory = null;
    holdBootstrapEvent = false;
    dropDirectoryReply = false;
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
      if (call.method == 'bridgeEvent') {
        final arguments = call.arguments as Map;
        final message = jsonDecode(arguments['payload'] as String) as Map;
        final envelope = message['envelope'] as Map?;
        if (!holdBootstrapEvent ||
            envelope?['name'] != 'bootstrap.invalidated') {
          menu.accept(arguments);
        }
      }
      return null;
    });
    messenger.setMockMethodCallHandler(_surface, (call) async {
      final arguments = call.arguments as Map;
      if (arguments['action'] == 'request') {
        final request = BridgeEnvelope.fromJson(
          jsonDecode(arguments['payload'] as String) as Map<String, Object?>,
        );
        if (request.name == 'communities.read') {
          directoryRequests.add(request);
          await beforeDirectory?.call();
        }
      }
      final reply = await primary.handle(
        call.arguments,
        opening: opening,
        isCurrent: () => true,
      );
      if (arguments['action'] == 'request' && reply is String) {
        final envelope = BridgeEnvelope.fromJson(
          jsonDecode(reply) as Map<String, Object?>,
        );
        if (envelope.name == 'communities.read') {
          directoryResults.add(envelope);
          if (envelope.status == 'ok') {
            if (dropDirectoryReply) return null;
            directoryReplies.add(envelope.payload);
          }
        }
      }
      return reply;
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

  Future<MenuCommunitiesOwner> mountPage(
    WidgetTester tester,
    double width,
  ) async {
    tester.view.physicalSize = const Size(1920, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    menu.update(opening: opening, wanted: true, enabled: true);
    final owner = MenuCommunitiesOwner(menu);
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
            height: 1060,
            // Like the menu surface: hidden menu = TickerMode off.
            child: ListenableBuilder(
              listenable: menu,
              builder: (_, _) => TickerMode(
                enabled: menu.active,
                child: MenuCommunitiesPage(owner: owner),
              ),
            ),
          ),
        ),
      ),
    );
    return owner;
  }

  Future<void> unmountPage(
    WidgetTester tester,
    MenuCommunitiesOwner owner,
  ) async {
    menu.update(opening: opening, wanted: false, enabled: true);
    await tester.pumpWidget(const SizedBox());
    await pumpFor(tester, const Duration(seconds: 1));
    owner.dispose();
    await menu.release();
    await pumpFor(tester, const Duration(seconds: 1));
    primary.dispose();
    menu.dispose();
    await tester.runAsync(host.session.close);
  }

  testWidgets(
    'directory waits for account context and parses the filtered reply',
    (tester) async {
      final ready = host.accountReady = Completer<void>();
      final owner = await mountPage(tester, 1460);
      try {
        await pumpFor(tester, const Duration(milliseconds: 500));
        expect(host.seen, contains('account.getCurrent'));
        expect(host.directoryContexts, isEmpty);
        expect(find.text('暂时无法读取社区组织，请检查连接后重试。'), findsNothing);

        ready.complete();
        await pumpFor(tester, const Duration(seconds: 1));
        final model = owner.content!.module;
        expect(host.directoryContexts, isNotEmpty);
        expect(
          host.directoryContexts.map((c) => c?.toJson()),
          everyElement(_owner.toJson()),
        );
        expect(
          directoryReplies.where((reply) => reply['view'] == 'discover'),
          hasLength(1),
        );
        expect(model.directory?.items.single.name, 'Organization A');
        expect(model.joined.single.name, 'Organization A');
        for (final reply in directoryReplies) {
          final row = (reply['items'] as List).single as Map;
          for (final key in ['accountId', 'memberId', 'userId', 'email']) {
            expect(row, isNot(contains(key)));
          }
        }
      } finally {
        if (!ready.isCompleted) ready.complete();
        await unmountPage(tester, owner);
      }
    },
  );

  for (final code in [
    'bridge.mode_changing',
    'bridge.timeout',
    'bridge.account_context_required',
    'bridge.disconnected',
  ]) {
    testWidgets('directory and shortcuts retry $code without a user action', (
      tester,
    ) async {
      dropDirectoryReply = code == 'bridge.disconnected';
      host.directoryError = dropDirectoryReply ? null : code;
      final owner = await mountPage(tester, 1460);
      try {
        await pumpFor(tester, const Duration(milliseconds: 500));
        final model = owner.content!.module;
        expect(model.error, 'readTransient');
        expect(model.joinedError, 'readTransient');
        expect(find.text('暂时无法同步组织，请稍后重试。'), findsWidgets);
        expect(find.text('暂时无法读取社区组织，请检查连接后重试。'), findsNothing);
        final failedReads = host.directoryContexts.length;
        expect(failedReads, greaterThanOrEqualTo(2));

        host.directoryError = null;
        dropDirectoryReply = false;
        await pumpFor(tester, const Duration(seconds: 3));
        expect(host.directoryContexts, hasLength(failedReads + 2));
        expect(model.directory?.items.single.name, 'Organization A');
        expect(model.joined.single.name, 'Organization A');
        expect(model.error, isNull);
        expect(model.joinedError, isNull);
      } finally {
        await unmountPage(tester, owner);
      }
    });
  }

  for (final reason in ['account timeout', 'missing capability']) {
    testWidgets('directory and joined recover after $reason', (tester) async {
      final capabilities = host.session.hostCapabilities.toSet();
      if (reason == 'account timeout') {
        host.accountError = 'bridge.timeout';
      } else {
        host.session.acceptHostCapabilities(
          capabilities.difference({'communities.read'}),
        );
      }
      final owner = await mountPage(tester, 1460);
      try {
        await pumpFor(tester, const Duration(milliseconds: 500));
        final model = owner.content!.module;
        expect(model.error, 'readTransient');
        expect(model.joinedError, 'readTransient');
        expect(host.directoryContexts, isEmpty);
        host.accountError = null;
        host.session.acceptHostCapabilities(capabilities);
        if (reason == 'missing capability') {
          menu.accept({
            'opening': opening,
            'payload': jsonEncode({
              'kind': 'state',
              'generation': 3,
              'online': true,
              'capabilities': capabilities.toList(),
            }),
          });
        }
        await pumpFor(tester, const Duration(seconds: 1));
        expect(host.directoryContexts, isEmpty);
        await pumpFor(tester, const Duration(seconds: 2));
        expect(model.directory?.items.single.name, 'Organization A');
        expect(model.joined.single.name, 'Organization A');
        expect(model.error, isNull);
        expect(model.joinedError, isNull);
      } finally {
        await unmountPage(tester, owner);
      }
    });
  }

  _organizationRetryCases(
    () => host,
    () => menu,
    mountPage,
    unmountPage,
    pumpFor,
    opening,
  );
  // R2 P1-1: a retryable communities.unavailable (Host 503 or one HTTP
  // timeout on the legacy discovery read) backs off and recovers in the menu.
  testWidgets('a retryable communities.unavailable backs off and recovers', (
    tester,
  ) async {
    host.directoryError = 'communities.unavailable';
    host.directoryErrorRetryable = true;
    final owner = await mountPage(tester, 1460);
    try {
      await pumpFor(tester, const Duration(milliseconds: 500));
      final model = owner.content!.module;
      expect(model.error, 'readTransient');
      expect(find.text('暂时无法读取社区组织，请检查连接后重试。'), findsNothing);

      host.directoryError = null;
      host.directoryErrorRetryable = false;
      await pumpFor(tester, const Duration(seconds: 3));
      expect(model.directory?.items.single.name, 'Organization A');
      expect(model.error, isNull);
    } finally {
      await unmountPage(tester, owner);
    }
  });

  // R2 P1-2: an expired page cursor answers refreshRequired. The same cursor
  // is never sent again; the menu restarts from the first page.
  testWidgets('an expired page cursor is never resent and page one reloads', (
    tester,
  ) async {
    host.directoryNext = 'cursor-expired';
    final owner = await mountPage(tester, 1460);
    try {
      await pumpFor(tester, const Duration(milliseconds: 500));
      final model = owner.content!.module;
      expect(model.directory?.next, 'cursor-expired');
      host.expiredCursors.add('cursor-expired');
      final before = directoryRequests.length;

      unawaited(model.next());
      await pumpFor(tester, const Duration(seconds: 40));

      final after = directoryRequests
          .skip(before)
          .map((request) => request.payload['after'])
          .toList();
      expect(after.where((cursor) => cursor == 'cursor-expired'), hasLength(1));
      expect(after.first, 'cursor-expired');
      expect(after.skip(1), isNotEmpty);
      expect(after.skip(1), everyElement(isNull));
      expect(model.directory?.items.single.name, 'Organization A');
      expect(model.error, isNull);
    } finally {
      await unmountPage(tester, owner);
    }
  });

  for (final accountStatus in [true, false]) {
    testWidgets(
      accountStatus
          ? 'a temporarily unavailable account snapshot backs off and recovers'
          : 'a temporarily unavailable Host credential backs off and recovers',
      (tester) async {
        if (accountStatus) {
          host.accountState = 'credentialTemporarilyUnavailable';
        } else {
          host.directoryError = 'account.credential_temporarily_unavailable';
        }
        final owner = await mountPage(tester, 1460);
        try {
          await pumpFor(tester, const Duration(milliseconds: 500));
          final model = owner.content!.module;
          expect(model.error, 'readTransient');
          expect(model.joinedError, 'readTransient');
          expect(find.text('暂时无法同步组织，请稍后重试。'), findsWidgets);
          expect(find.text('暂时无法读取社区组织，请检查连接后重试。'), findsNothing);
          final failedReads = host.directoryContexts.length;
          if (accountStatus) expect(failedReads, 0);

          host.accountState = 'signedIn';
          host.directoryError = null;
          await pumpFor(tester, const Duration(seconds: 1));
          expect(host.directoryContexts, hasLength(failedReads));
          await pumpFor(tester, const Duration(seconds: 2));
          expect(model.directory?.items.single.name, 'Organization A');
          expect(model.joined.single.name, 'Organization A');
          expect(model.error, isNull);
          expect(model.joinedError, isNull);
        } finally {
          await unmountPage(tester, owner);
        }
      },
    );
  }

  testWidgets('real relay context mismatch rereads the account immediately', (
    tester,
  ) async {
    final owner = await mountPage(tester, 1460);
    try {
      await pumpFor(tester, const Duration(milliseconds: 500));
      final model = owner.content!.module;
      final start = host.seen.length;
      final revision = menu.contextRevision;
      final firstRequest = directoryRequests.length;
      // Between the menu's account read and its directory read, the primary
      // forgets its owner mappings; the menu never sees the event, so the
      // directory read still carries the old (now unknown) owner token.
      holdBootstrapEvent = true;
      beforeDirectory = () async {
        beforeDirectory = null;
        final delivered = host.session.events.firstWhere(
          (event) => event.name == 'bootstrap.invalidated',
        );
        await host.signal('bootstrap.invalidated');
        await delivered;
        await Future<void>.microtask(() {});
      };
      unawaited(model.refresh(newQuery: 'context-mismatch'));
      await pumpFor(tester, const Duration(milliseconds: 500));

      final requests = directoryRequests.skip(firstRequest).toList();
      expect(requests, hasLength(2));
      expect(requests.map((request) => request.sessionGeneration), [3, 3]);
      expect(
        requests.first.accountContext?.subject,
        isNot(requests.last.accountContext?.subject),
      );
      final results = directoryResults.skip(firstRequest).toList();
      expect(results.map((result) => result.status), ['error', 'ok']);
      expect(results.first.error?.code, 'communities.refreshRequired');
      expect(menu.contextRevision, revision);
      expect(
        host.seen
            .skip(start)
            .where(
              (name) =>
                  name == 'account.getCurrent' || name == 'communities.read',
            ),
        ['account.getCurrent', 'account.getCurrent', 'communities.read'],
      );
      expect(model.directory?.items.single.name, 'Organization A');
      expect(model.error, isNull);
    } finally {
      await unmountPage(tester, owner);
    }
  });

  for (final scenario in ['visible', 'hidden', 'generation changed']) {
    testWidgets('real relay cancellation with page $scenario', (tester) async {
      const query = 'cancelled-directory';
      final owner = await mountPage(tester, 1460);
      try {
        await pumpFor(tester, const Duration(milliseconds: 500));
        final model = owner.content!.module;
        host.heldDirectoryQuery = query;
        unawaited(model.refresh(newQuery: query));
        await pumpFor(tester, const Duration(milliseconds: 500));
        final request = directoryRequests.singleWhere(
          (request) => request.payload['query'] == query,
        );
        expect(model.busy, isTrue);
        final revision = menu.contextRevision;
        switch (scenario) {
          case 'visible':
            await primary.handle(
              {
                'action': 'cancel',
                'opening': opening,
                'payload': request.correlationId,
              },
              opening: opening,
              isCurrent: () => true,
            );
          case 'hidden':
            menu.update(opening: opening, wanted: false, enabled: true);
            primary.retire();
          case 'generation changed':
            await host.signal('account.changed', generation: 4);
        }
        await pumpFor(tester, const Duration(milliseconds: 500));
        expect(
          directoryResults
              .singleWhere(
                (result) => result.correlationId == request.correlationId,
              )
              .status,
          'cancelled',
        );
        expect(
          menu.contextRevision,
          scenario == 'generation changed' ? greaterThan(revision) : revision,
        );
        if (scenario == 'visible') {
          expect(model.error, 'readTransient');
        } else {
          expect(model.error, isNot('readTransient'));
          expect(model.joinedError, isNot('readTransient'));
        }

        host.heldDirectoryQuery = null;
        await pumpFor(tester, const Duration(seconds: 3));
        expect(
          directoryRequests.where(
            (request) => request.payload['query'] == query,
          ),
          hasLength(scenario == 'visible' ? 2 : 1),
        );
        if (scenario == 'visible') {
          expect(model.directory?.items.single.name, 'Organization A');
          expect(model.error, isNull);
        }
      } finally {
        await unmountPage(tester, owner);
      }
    });
  }

  testWidgets(
    'a malformed directory shows invalid data and does not retry it',
    (tester) async {
      host.malformedDirectory = true;
      final owner = await mountPage(tester, 1460);
      try {
        await pumpFor(tester, const Duration(milliseconds: 500));
        final model = owner.content!.module;
        expect(model.error, 'dataInvalid');
        expect(model.joinedError, 'dataInvalid');
        expect(find.text('未能读取有效的组织资料，请重试。'), findsOneWidget);
        final failedReads = host.directoryContexts.length;
        await pumpFor(tester, const Duration(seconds: 3));
        expect(host.directoryContexts, hasLength(failedReads));
      } finally {
        await unmountPage(tester, owner);
      }
    },
  );

  for (final (width, iconOnly) in const [(1460.0, false), (1180.0, true)]) {
    testWidgets('the client organization page and its left list mount through '
        'the relay at $width wide', (tester) async {
      final owner = await mountPage(tester, width);
      await pumpFor(tester, const Duration(seconds: 2));
      try {
        expect(find.byType(CommunitiesPage), findsOneWidget);
        expect(
          tester
              .widget<CommunityShortcuts>(find.byType(CommunityShortcuts))
              .iconOnly,
          iconOnly,
        );
        expect(
          host.seen.where((name) => name.startsWith('communities.')),
          isNotEmpty,
        );
        expect(tester.takeException(), isNull);
        if (!iconOnly) {
          final shortcut = find.byKey(
            ValueKey('community-shortcut-${'b' * 32}'),
          );
          await tester.tap(shortcut);
          await pumpFor(tester, const Duration(seconds: 1));
          final activity = find.byKey(
            const ValueKey('official-fleet-tab-broadcasts'),
          );
          await tester.tap(activity);
          await pumpFor(tester, const Duration(seconds: 1));
          expect(host.scopeIntents, [true]);
          expect(find.byKey(ValueKey('poll-stage:$pollId')), findsOneWidget);
          host.activityError = 'activities.unavailable';
          await tester.runAsync(() => host.signal(activityInvalidatedEvent));
          await pumpFor(tester, const Duration(seconds: 1));
          // D204: the same activity page stays, headed by the organisation.
          final section = find.byKey(const Key('organization-activity-page'));
          expect(section, findsOneWidget);
          expect(
            find.descendant(of: section, matching: find.text('Announcement')),
            findsOneWidget,
          );
          expect(find.byKey(ValueKey('poll-stage:$pollId')), findsNothing);
          final activityCalls = host.seen
              .where(
                (name) =>
                    name == activityScopeMethod || name == activityReadMethod,
              )
              .length;
          await tester.runAsync(() => host.signal(activityConnectionEvent));
          await pumpFor(tester, const Duration(seconds: 1));
          expect(
            host.seen.where(
              (name) =>
                  name == activityScopeMethod || name == activityReadMethod,
            ),
            hasLength(activityCalls),
          );
          host.activityError = null;
          await tester.tap(shortcut);
          await pumpFor(tester, const Duration(seconds: 1));
          expect(
            host.scopeIntents.where((intent) => intent == true),
            hasLength(2),
          );
          expect(find.byKey(ValueKey('poll-stage:$pollId')), findsOneWidget);
        }
      } finally {
        await unmountPage(tester, owner);
      }
    });
  }
}
