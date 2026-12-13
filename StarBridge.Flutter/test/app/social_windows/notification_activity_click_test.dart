import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_pane.dart';
import 'package:starbridge_flutter/design_system/controls/semantic_action_style.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_codec.dart';
import 'package:starbridge_flutter/platform/bridge/activity_protocol.dart';
import 'package:starbridge_flutter/platform/bridge/activity_scope_handoff.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_app.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/features/communities/communities_page.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';
import 'package:starbridge_flutter/features/official_fleet/bridge_official_fleet_adapter.dart';
import 'package:starbridge_flutter/features/official_fleet/bridge_official_fleet_communication_adapter.dart';
import 'package:starbridge_flutter/features/official_fleet/in_memory_official_fleet_adapter.dart';
import 'package:starbridge_flutter/features/official_fleet/in_memory_official_fleet_members_adapter.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_models.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_page.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_workspace.dart';
import 'package:starbridge_flutter/features/settings/organization_notification_leave_guard.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

import 'package:starbridge_flutter/features/communities/bridge_communities.dart';

import '../../_support/organization_activity_wire.dart';
import '../../_support/organization_event_fixture.dart';
import '../../_support/organization_poll_fixture.dart';
import '../../design_system/interaction/snack_bar_test_support.dart';
import '../../features/communities/community_workspace_test.dart'
    show workspacePayload;
import '../../features/communities/community_announcements_test.dart'
    show announcementAuthor, announcementPage, announcementRow;
import '../shell_test.dart' show shellHint;
import 'social_window_test.dart' show native;

void main() {
  testWidgets(
    'Windows inbox without activities hides activity rows and keeps ordinary rows',
    (tester) async {
      tester.view.physicalSize = const Size(2140, 960);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const primary = MethodChannel('starbridge/notifications-primary');
      const surface = MethodChannel('starbridge/notifications-surface');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      Object? snapshot;
      final marked = <String>[];
      messenger.setMockMethodCallHandler(primary, (call) async {
        if (call.method == 'show') {
          snapshot = call.arguments;
          return true;
        }
        return null;
      });
      messenger.setMockMethodCallHandler(surface, (call) async {
        if (call.method == 'ready') return snapshot;
        if (call.method != 'rpc') return null;
        final arguments = call.arguments as Map;
        if (arguments['op'] == 'markRead') {
          marked.addAll((arguments['refs'] as List).cast<String>());
        }
        return native(primary.name, 'rpc', arguments);
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(primary, null);
        messenger.setMockMethodCallHandler(surface, null);
      });

      // No activity bridge: activities are closed, like 0.7.3.
      final composition = _compositionFor(null);
      final activity = 'a' * 32, ordinary = 'b' * 32;
      composition.notificationInbox
        ..ready = true
        ..items = [
          InboxItem(
            activity,
            'activities',
            'normal',
            'Fixture activity',
            'Body',
            DateTime(2026),
            true,
            'organization_activities',
            '',
            true,
            'COMMUNITY:ORG_A',
          ),
          InboxItem(
            ordinary,
            'system',
            'normal',
            'Ordinary fixture',
            'Body',
            DateTime(2026),
            false,
            // D574: friend requests are records without actions; use a kind
            // the inbox owns.
            'fleet_applications',
            '',
            true,
          ),
        ];
      final showPopup = ValueNotifier(false);
      addTearDown(showPopup.dispose);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Row(
            children: [
              Expanded(child: StarBridgeApp(composition: composition)),
              ValueListenableBuilder(
                valueListenable: showPopup,
                builder: (_, show, _) => show
                    ? const SizedBox(
                        width: 560,
                        child: SocialWindowApp(kind: 'notifications'),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(shellHint('通知'));
      await tester.pumpAndSettle();
      expect(snapshot, isNotNull);
      showPopup.value = true;
      await tester.pumpAndSettle();
      await native(surface.name, 'viewportActive', true);
      await tester.pumpAndSettle();

      final popup = find.byType(SocialWindowApp);
      expect(
        find.descendant(of: popup, matching: find.text('Ordinary fixture')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: popup, matching: find.text('Fixture activity')),
        findsNothing,
      );
      expect(
        find.byKey(ValueKey(('notification-destination', activity))),
        findsNothing,
      );
      // BUILD128: the detached window's related-page action sends the read receipt.
      marked.clear();
      await tester.tap(
        find.byKey(ValueKey(('notification-destination', ordinary))),
      );
      await tester.pumpAndSettle();
      expect(marked, contains(ordinary));
      await tester.pumpWidget(const SizedBox.shrink());
      // Foundation debug variables are checked before tear-downs run.
      debugDefaultTargetPlatformOverride = null;
    },
  );
  testWidgets(
    'fleet closure restores the old announcement and only a sidebar click reprobes',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final wire = _fleetActivityWire();
      final composition = _compositionFor(wire);
      await tester.pumpWidget(StarBridgeApp(composition: composition));
      await tester.pumpAndSettle();
      await tester.tap(_sidebar('主舰队'));
      await tester.pumpAndSettle();
      final tab = find.byKey(const Key('official-fleet-tab-broadcasts'));
      await tester.tap(tab.first);
      await tester.pumpAndSettle();
      expect(
        wire.registrations.single.payload,
        containsPair('openIntent', true),
      );
      // D204: closed activities keep the same page; its poll and schedule
      // rows say "temporarily unavailable" instead of the old 0.7.3 heading.
      // A closed service has no reader, so this is the real reason here.
      final legacy = find.byKey(const Key('organization-activity-page'));
      expect(
        find.descendant(of: legacy, matching: find.text('暂时不可用')),
        findsNothing,
      );
      wire.readError = 'activities.unavailable';
      wire.event(activityInvalidatedEvent, scopeRef: wire.scope);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: legacy, matching: find.text('暂时不可用')),
        findsWidgets,
      );
      expect(
        find.descendant(of: legacy, matching: find.text('Announcement')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('activity-create-poll')), findsNothing);
      final before = (
        wire.registrations.length,
        wire.reads.length,
        wire.closes.length,
      );
      wire.connectionGeneration = 2;
      wire.event(activityConnectionEvent);
      await tester.pumpAndSettle();
      expect((
        wire.registrations.length,
        wire.reads.length,
        wire.closes.length,
      ), before);
      wire.readError = null;
      await tester.tap(_sidebar('主舰队'));
      await tester.pumpAndSettle();
      expect(
        wire.registrations.where((r) => r.payload['openIntent'] == true),
        hasLength(2),
      );
      expect(ActivityProtocol.of(wire.session).visible, isTrue);
      expect(
        find.descendant(of: legacy, matching: find.text('暂时不可用')),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(wire.session.close);
    },
  );
  for (final (kind, target, returnViaSidebar, unavailable, eventNotice, past)
      in [
        ('fleet', 'OFFICIAL_FLEET:7', false, null, null, false),
        ('community', 'COMMUNITY:ORG_A', false, null, null, false),
        ('fleet', 'OFFICIAL_FLEET:7', true, null, null, false),
        ('fleet', 'OFFICIAL_FLEET:7', false, 'pollUnavailable', null, false),
        // A throttled click names the throttle, not invisibility.
        ('fleet', 'OFFICIAL_FLEET:7', false, 'readBudgetExceeded', null, false),
        for (final notice in [
          'EventCreated',
          'EventRescheduled',
          'EventCancelled',
        ])
          ('community', 'COMMUNITY:ORG_A', false, null, notice, false),
        // A past schedule is not in the main list: the host's resolved row
        // opens it.
        ('community', 'COMMUNITY:ORG_A', false, null, 'EventCancelled', true),
      ]) {
    testWidgets(
      unavailable != null
          ? 'Windows inbox $unavailable poll shows a four-second error readout'
          : returnViaSidebar
          ? 'Windows inbox activity does not reopen on a fleet sidebar return'
          : 'Windows inbox click opens $kind ${past ? 'past ' : ''}${eventNotice ?? 'activity'} only after confirmation',
      (tester) async {
        tester.view.physicalSize = const Size(2140, 960);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        const primary = MethodChannel('starbridge/notifications-primary');
        const surface = MethodChannel('starbridge/notifications-surface');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        Object? snapshot;
        final requests = <String>[];
        messenger.setMockMethodCallHandler(primary, (call) async {
          if (call.method == 'show') {
            snapshot = call.arguments;
            return true;
          }
          return null;
        });
        messenger.setMockMethodCallHandler(surface, (call) async {
          if (call.method == 'ready') return snapshot;
          if (call.method != 'rpc') return null;
          final args = call.arguments as Map;
          if (args['op'] == 'navigate') requests.add(args['route'] as String);
          return native(primary.name, 'rpc', args);
        });
        addTearDown(() {
          messenger.setMockMethodCallHandler(primary, null);
          messenger.setMockMethodCallHandler(surface, null);
        });

        // Both variants use the open path: a fake activity bridge with capabilities.
        final wire = kind == 'fleet'
            ? _fleetActivityWire(unavailable: unavailable)
            : _communityActivityWire(eventNotice: eventNotice, past: past);
        addTearDown(wire.session.close);
        final composition = _compositionFor(
          wire,
          community: kind == 'community',
        );
        final reference = 'a' * 32;
        composition.notificationInbox
          ..ready = true
          ..items = [
            InboxItem(
              reference,
              'activities',
              'normal',
              'Fixture activity',
              'Body',
              DateTime(2026),
              true,
              'organization_activities',
              '',
              true,
              target,
              eventNotice,
            ),
          ];
        final showPopup = ValueNotifier(false);
        addTearDown(showPopup.dispose);
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Row(
              children: [
                Expanded(child: StarBridgeApp(composition: composition)),
                ValueListenableBuilder(
                  valueListenable: showPopup,
                  builder: (_, show, _) => show
                      ? const SizedBox(
                          width: 560,
                          child: SocialWindowApp(kind: 'notifications'),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(_sidebar('主舰队'));
        await tester.pumpAndSettle();
        expect(find.byType(OfficialFleetPage), findsOneWidget);
        await tester.tap(shellHint('通知'));
        await tester.pumpAndSettle();
        expect(snapshot, isNotNull);
        showPopup.value = true;
        await tester.pumpAndSettle();
        await native(surface.name, 'viewportActive', true);
        await tester.pumpAndSettle();

        var allow = false;
        var confirmations = 0;
        Completer<bool>? pendingConfirmation;
        final unregister = registerOrganizationNotificationLeaveGuard(() async {
          confirmations++;
          return pendingConfirmation?.future ?? allow;
        });
        addTearDown(unregister);
        final destination = find.byKey(
          ValueKey(('notification-destination', reference)),
        );
        final stage = find.byKey(const Key('organization-activity-page'));
        expect(destination, findsOneWidget);
        await tester.ensureVisible(destination);
        if (unavailable != null) {
          await tester.tap(destination);
          await tester.pumpAndSettle();
          expect(
            find.text(
              unavailable == 'pollUnavailable' ? '这个投票已不可见' : '读取太频繁，请稍后再试',
            ),
            findsOneWidget,
          );
          await expectTimedReadout(tester, tone: ActionTone.danger);
          expect(confirmations, 0);
          await tester.pumpWidget(const SizedBox.shrink());
          debugDefaultTargetPlatformOverride = null;
          return;
        }
        await tester.tap(destination);
        await tester.pumpAndSettle();
        expect(confirmations, 1);
        expect(find.byType(OfficialFleetPage), findsOneWidget);
        expect(stage, findsNothing);
        expect(find.byType(CommunitiesPage), findsNothing);

        if (!returnViaSidebar) {
          pendingConfirmation = Completer<bool>();
          await tester.tap(destination);
          await tester.pumpAndSettle();
          wire.connectionGeneration = 2;
          wire.event(activityConnectionEvent);
          await tester.pumpAndSettle();
          pendingConfirmation.complete(true);
          pendingConfirmation = null;
          await tester.pumpAndSettle();
          expect(stage, findsNothing);
          expect(wire.registrations, isEmpty);
        }
        allow = true;
        await tester.tap(destination);
        await tester.pumpAndSettle();
        expect(confirmations, !returnViaSidebar ? 3 : 2);
        expect(
          requests.every(
            (route) => Uri.parse(route).queryParameters['notice'] == reference,
          ),
          isTrue,
        );
        expect(requests, [
          startsWith(kind == 'fleet' ? '/fleet?' : '/communities?'),
          if (!returnViaSidebar)
            startsWith(kind == 'fleet' ? '/fleet?' : '/communities?'),
          startsWith(kind == 'fleet' ? '/fleet?' : '/communities?'),
        ]);
        showPopup.value = false;
        await tester.pumpAndSettle();
        expect(stage, findsOneWidget);
        expect(
          find.byType(kind == 'fleet' ? OfficialFleetPage : CommunitiesPage),
          findsOneWidget,
        );
        expect(
          wire.currentTarget,
          kind == 'fleet'
              ? (type: 'OFFICIAL_FLEET', id: '7')
              : (type: 'COMMUNITY', id: 'ORG_A'),
        );
        expect(wire.reads, isNotEmpty);
        expect(
          wire.registrations.single.payload,
          containsPair('openIntent', true),
        );
        if (eventNotice != null) {
          expect(
            find.byKey(const ValueKey('event-stage:$eventId')),
            findsOneWidget,
          );
          expect(wire.reads.last.payload['eventId'], eventId);
        } else if (kind == 'fleet') {
          expect(
            find.descendant(of: stage, matching: find.text('Announcement')),
            findsWidgets,
          );
        } else {
          // The bell row opened the poll the notice names, not the default
          // (first active) poll of the organization.
          expect(
            find.byKey(const ValueKey('poll-stage:$_namedPollId')),
            findsOneWidget,
          );
          expect(find.byKey(ValueKey('poll-stage:$pollId')), findsNothing);
        }
        if (returnViaSidebar) {
          final workspace = find.byType(OfficialFleetWorkspace);
          await tester.tap(find.byKey(const Key('official-fleet-tab-members')));
          await tester.pumpAndSettle();
          expect(
            tester.widget<OfficialFleetWorkspace>(workspace).section,
            OfficialFleetWorkspaceSection.members,
          );
          expect(stage, findsNothing);

          await tester.tap(_sidebar('社区组织'));
          await tester.pumpAndSettle();
          expect(find.byType(OfficialFleetPage), findsNothing);
          await tester.tap(_sidebar('主舰队'));
          await tester.pumpAndSettle();
          expect(
            tester.widget<OfficialFleetWorkspace>(workspace).section,
            OfficialFleetWorkspaceSection.members,
          );
          expect(stage, findsNothing);
        }
        await tester.pumpWidget(const SizedBox.shrink());
        // Foundation debug variables are checked before tear-downs run.
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }
}

AppComposition _compositionFor(ActivityWire? wire, {bool community = false}) {
  final windowChrome = InMemoryWindowChrome();
  final account = InMemoryAccountAdapter.forReview(AccountReviewState.signedIn);
  if (wire != null && community) {
    return AppComposition.forTest(
      windowChrome: windowChrome,
      accountPort: account,
      officialFleetPort: InMemoryOfficialFleetAdapter.forReview(signedIn: true),
      communitiesPortFactory: () => BridgeCommunities(wire.session),
      inboxSession: wire.session,
      officialFleetMembersPort: InMemoryOfficialFleetMembersAdapter.forReview(),
    );
  }
  if (wire == null) {
    return AppComposition.forShellReview(
      windowChrome: windowChrome,
      accountPort: account,
      officialFleetPort: InMemoryOfficialFleetAdapter.forReview(signedIn: true),
    );
  }
  return AppComposition.forTest(
    windowChrome: windowChrome,
    accountPort: account,
    officialFleetPort: BridgeOfficialFleetAdapter(wire.session),
    inboxSession: wire.session,
    officialFleetMembersPort: InMemoryOfficialFleetMembersAdapter.forReview(),
    officialFleetCommunicationFactory: (sourceRef) =>
        createOfficialFleetCommunicationAdapter(wire.session, sourceRef),
  );
}

ActivityWire _fleetActivityWire({String? unavailable}) {
  final wire = ActivityWire()..connectionGeneration = 1;
  const communication = 'officialFleet.communication';
  wire.session.acceptHostCapabilities([
    ...wire.session.hostCapabilities,
    communication,
    'notificationInbox.read',
    activityResolveNotice,
  ]);
  wire.other = (request) {
    if (request.name == 'bridge.cancel') return;
    final payload = switch ((request.name, request.payload['action'])) {
      ('notificationInbox.read', _) => <String, Object?>{
        'items': [
          encodeInbox(
            InboxItem(
              'a' * 32,
              'activities',
              'normal',
              'Fixture activity',
              'Body',
              DateTime(2026),
              true,
              'organization_activities',
              '',
              true,
              'OFFICIAL_FLEET:7',
            ),
          ),
          encodeInbox(
            InboxItem(
              'b' * 32,
              'system',
              'normal',
              'Ordinary fixture',
              'Body',
              DateTime(2026),
              true,
              '',
              '',
              true,
            ),
          ),
        ],
        'unreadCount': 0,
      },
      (activityResolveNotice, _) => <String, Object?>{
        'status': unavailable ?? 'available',
        'scopeType': 'OFFICIAL_FLEET',
        'scopeId': '7',
      },
      ('officialFleet.getCurrent', _) => <String, Object?>{
        'state': 'member',
        'fleet': {
          'sourceRef': 'officialFleet:7',
          'sid': 'ASTER',
          'name': "Aster's Wing",
        },
        'freshness': 'live',
        'observedAtUtc': '2026-09-01T12:00:00Z',
      },
      ('officialFleet.communication', 'open') => <String, Object?>{
        'sourceRef': 'officialFleet:7',
        'targetRef': 'a' * 32,
        'name': "Aster's Wing",
        'announcementsAvailable': true,
        'chatAvailable': false,
        'chatSendAvailable': false,
        'readReceiptsAvailable': false,
      },
      ('officialFleet.communication', 'announcements') => <String, Object?>{
        ...announcementPage(),
        'canManage': false,
        'current': {
          ...announcementRow(),
          'author': announcementAuthor(hasAvatar: false),
          'editor': announcementAuthor(hasAvatar: false),
        },
      },
      _ => throw StateError('Unexpected request ${request.name}'),
    };
    wire.reply(request, payload);
  };
  return wire;
}

/// The wide shell shows sidebar labels as text; tooltips exist only when the
/// sidebar is collapsed to icons.
// The page sits before the sidebar in the shell's Stack, so look inside it.
Finder _sidebar(String label) => find
    .descendant(
      of: find.byType(StarBridgeNavigationPane),
      matching: find.text(label),
    )
    .hitTestable()
    .first;

const _namedPollId = 'bbbbbbbb-2222-4222-8222-bbbbbbbbbbbb';

ActivityWire _communityActivityWire({String? eventNotice, bool past = false}) {
  final row = eventFixture(
    shifted: eventNotice == 'EventRescheduled',
    cancelled: eventNotice == 'EventCancelled',
  );
  final wire = ActivityWire(eventCapability: eventNotice != null)
    ..connectionGeneration = 1
    ..organizations = [
      // Two active polls: the default (first active) one and the one the
      // notice names, so the click proves it follows the notice.
      if (eventNotice != null)
        {
          ...eventOrganization(events: [if (!past) row]),
          'scopeId': 'ORG_A',
        }
      else
        pollOrganization('COMMUNITY', 'ORG_A', [
          pollFixture(closesAt: DateTime.now().add(const Duration(hours: 1))),
          {
            ...pollFixture(
              closesAt: DateTime.now().add(const Duration(hours: 3)),
            ),
            'pollId': _namedPollId,
            'title': '通知指定的那场',
          },
        ]),
    ];
  wire.session.acceptHostCapabilities([
    ...wire.session.hostCapabilities,
    'communities.read',
    'communities.workspace',
    'communities.announcements',
    'notificationInbox.read',
    activityResolveNotice,
  ]);
  wire.other = (request) {
    final payload = switch (request.name) {
      'notificationInbox.read' => <String, Object?>{
        'items': [
          encodeInbox(
            InboxItem(
              'a' * 32,
              'activities',
              'normal',
              'Fixture activity',
              'Body',
              DateTime(2026),
              true,
              'organization_activities',
              '',
              true,
              'COMMUNITY:ORG_A',
              eventNotice,
            ),
          ),
        ],
        'unreadCount': 0,
      },
      activityResolveNotice => <String, Object?>{
        'status': 'available',
        'scopeType': 'COMMUNITY',
        'scopeId': 'ORG_A',
        if (eventNotice == null) 'pollId': _namedPollId else 'eventId': eventId,
        if (past) 'event': row,
      },
      'communities.read' => <String, Object?>{
        'schemaVersion': 1,
        'view': request.payload['view'],
        'query': request.payload['query'],
        'totalCount': 1,
        'next': null,
        'items': [
          {
            'targetRef': 'a' * 32,
            'organizationRef': 'b' * 32,
            'name': 'Organization A',
            'relationship': 'member',
            'joinMode': 'direct',
            'actions': <String>[],
            'description': '',
            'language': '',
            'activeTime': '',
          },
        ],
      },
      'communities.workspace' => workspacePayload(),
      'communities.announcements' => <String, Object?>{
        ...announcementPage(),
        'canManage': false,
        'current': {
          ...announcementRow(),
          'author': announcementAuthor(hasAvatar: false),
          'editor': announcementAuthor(hasAvatar: false),
        },
      },
      // Other community reads stay unanswered; this test only follows the activity path.
      _ => null,
    };
    if (payload != null) wire.reply(request, {'schemaVersion': 1, ...payload});
  };
  return wire;
}
