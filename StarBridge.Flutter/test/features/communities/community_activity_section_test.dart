import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/communities/community_holo_workspace.dart';
import 'package:starbridge_flutter/features/communities/community_workspace_copy.dart';
import 'package:starbridge_flutter/features/common/organization_activity_layout.dart';
import 'package:starbridge_flutter/features/common/organization_activity_metrics.dart';
import 'package:starbridge_flutter/features/common/organization_activity_reader.dart';

import 'package:starbridge_flutter/platform/bridge/activity_protocol.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

import '../../_support/organization_event_fixture.dart';
import '../../_support/organization_poll_fixture.dart';
import 'community_announcements_test.dart'
    show announcementAuthor, announcementPage, announcementRow;
import '../friends/social_layout_test.dart' show size;
import 'bridge_communities_test.dart' show CommunityHarness;
import 'community_workspace_test.dart' show workspacePayload;
import 'community_workspace_view_test.dart' show host;

void main() {
  testWidgets('the community activity tab sends one explicit opening', (
    tester,
  ) async {
    size(tester, const Size(1400, 900));
    final wire = CommunityHarness(
      capabilities: [
        'communities.workspace',
        activityEventsCapability,
        activityScopeMethod,
        activityReadMethod,
      ],
      responses: {
        'communities.workspace': workspacePayload(),
        activityScopeMethod: {'schemaVersion': 1, 'scopeRef': 'fixture'},
        activityReadMethod: {
          'schemaVersion': 1,
          'complete': true,
          'features': ['events'],
          'organizations': [
            {
              ...eventOrganization(
                events: [],
                polls: [
                  pollFixture(closesAt: eventNow.add(const Duration(hours: 2))),
                ],
              ),
              'scopeId': 'ORG_A',
            },
          ],
        },
      },
    );
    await tester.pumpWidget(host(wire.adapter, const Locale('zh', 'CN')));
    await tester.pumpAndSettle();
    expect(
      wire.requests.where((request) => request.name == activityScopeMethod),
      isEmpty,
    );
    await tester.tap(find.byKey(const ValueKey('community-section-broadcast')));
    await tester.pumpAndSettle();
    final opening = wire.requests.singleWhere(
      (request) =>
          request.name == activityScopeMethod &&
          !request.payload.containsKey('scopeRef'),
    );
    expect(opening.payload, containsPair('openIntent', true));
    expect(find.byKey(ValueKey('poll-stage:$pollId')), findsOneWidget);
    final activity = find.byType(OrganizationActivityLayout);
    final layout = tester.getRect(activity);
    final calendar = tester.getRect(find.byKey(const Key('activity-calendar')));
    final inset = ActivityMetrics.forWidth(layout.width)(
      ActivityPx.headingInset,
    );
    expect(
      find.descendant(of: activity, matching: find.text('Organization A')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: activity,
        matching: find.textContaining('Members only details'),
      ),
      findsNothing,
    );
    expect(calendar.right, closeTo(layout.right - inset, 0.1));
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(wire.close);
  });

  testWidgets('community announcement recovers from a silent host', (
    tester,
  ) async {
    size(tester, const Size(1400, 900));
    const method = 'communities.announcements';
    final wire = CommunityHarness(
      capabilities: const [
        'communities.workspace',
        'communities.announcements',
        'communities.announcementDetail',
      ],
      holdNames: const {method},
      responses: {
        'communities.workspace': workspacePayload(),
        method: {
          ...announcementPage(),
          'current': {
            ...announcementRow(),
            'author': announcementAuthor(hasAvatar: false),
            'editor': announcementAuthor(hasAvatar: false),
          },
        },
      },
    );
    await tester.pumpWidget(host(wire.adapter, const Locale('zh', 'CN')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('community-section-broadcast')));
    await tester.pumpAndSettle();
    final loading = find.text('正在读取公告…');
    final error = find.byKey(const Key('activity-announcement-read-error'));
    final refresh = find.byKey(const Key('announcement-entry-refresh'));
    final requests = wire.requests.where((request) => request.name == method);
    // The bridge starts the announcement timeout after the account reply.
    expect(requests, hasLength(1));
    expect(loading, findsOneWidget);

    await tester.pump(const Duration(seconds: 14));
    expect(loading, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1100));
    await tester.pump();
    expect(loading, findsNothing);
    expect(error, findsOneWidget);
    expect(refresh, findsOneWidget);

    await tester.pump(const Duration(seconds: 6));
    expect(requests, hasLength(2));
    expect(error, findsOneWidget);
    expect(refresh, findsOneWidget);
    expect(loading, findsNothing);

    await wire.reply(requests.last);
    // The background reply lands after the account read; give it one frame.
    await tester.pump(const Duration(milliseconds: 100));
    expect(error, findsNothing);
    expect(refresh, findsNothing);
    expect(find.text('Announcement'), findsOneWidget);

    // A later failed poll exposes the manual refresh again.
    await tester.pump(const Duration(seconds: 10));
    expect(requests, hasLength(3));
    expect(loading, findsNothing);
    expect(find.text('Announcement'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 15100));
    await tester.pump();
    expect(error, findsOneWidget);
    await tester.tap(refresh);
    await tester.pump();
    expect(requests, hasLength(4));
    expect(loading, findsOneWidget);
    expect(error, findsNothing);
    await wire.reply(requests.last);
    await tester.pump();
    expect(loading, findsNothing);
    expect(find.text('Announcement'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(wire.close);
  });

  for (final reason in [
    'activities.unavailable',
    'activities.upgradeRequired',
    'missing capability',
  ]) {
    testWidgets(
      'real community keeps the activity page with placeholders on $reason and sends no activity reads',
      (tester) async {
        size(tester, const Size(1400, 900));
        final errors = <String, String>{};
        final wire = CommunityHarness(
          capabilities: [
            'communities.workspace',
            'communities.announcements',
            'communities.announcementDetail',
            activityScopeMethod,
            activityReadMethod,
          ],
          responses: {
            'communities.workspace': workspacePayload(),
            'communities.announcements': {
              ...announcementPage(),
              'canManage': false,
              'current': {
                ...announcementRow(),
                'author': announcementAuthor(hasAvatar: false),
                'editor': announcementAuthor(hasAvatar: false),
              },
            },
            activityScopeMethod: {'schemaVersion': 1, 'scopeRef': 'fixture'},
            activityReadMethod: {
              'schemaVersion': 1,
              'complete': true,
              'organizations': [
                pollOrganization('COMMUNITY', 'ORG_A', [pollFixture()]),
              ],
            },
          },
          errors: errors,
        );
        await tester.pumpWidget(host(wire.adapter, const Locale('zh', 'CN')));
        await tester.pumpAndSettle();
        final tab = find.byKey(const ValueKey('community-section-broadcast'));
        await tester.tap(tab);
        await tester.pumpAndSettle();
        expect(find.byKey(ValueKey('poll-stage:$pollId')), findsOneWidget);
        expect(
          wire.requests
              .firstWhere((r) => r.name == activityScopeMethod)
              .payload['openIntent'],
          isTrue,
        );
        if (reason == 'missing capability') {
          wire.session.acceptHostCapabilities([
            'communities.workspace',
            'communities.announcements',
            'communities.announcementDetail',
          ]);
        } else {
          errors[activityReadMethod] = reason;
          await wire.connection.send(
            const BridgeEnvelope(
              protocolVersion: 1,
              messageType: 'event',
              name: activityInvalidatedEvent,
              sessionGeneration: 4,
              sequence: 1,
              payload: {'schemaVersion': 1, 'scopeRef': 'fixture'},
            ),
          );
        }
        await tester.pumpAndSettle();
        final section = find.byKey(const Key('organization-activity-page'));
        expect(
          find.descendant(of: section, matching: find.text('Organization A')),
          findsOneWidget,
        );
        if (reason == 'missing capability') {
          // D204: without the activity methods the poll and schedule rows
          // say "coming soon"; there is no today's-sign row.
          for (final row in ['schedule', 'poll']) {
            expect(
              find.descendant(
                of: find.byKey(ValueKey('activity-shelf-$row')),
                matching: find.text('即将开放'),
              ),
              findsOneWidget,
            );
          }
          expect(find.byKey(const Key('activity-shelf-fortune')), findsNothing);
        } else {
          // Blocked rather than not offered: rows say "unavailable" and
          // promise nothing about a server update.
          for (final row in ['schedule', 'poll']) {
            expect(
              find.descendant(
                of: find.byKey(ValueKey('activity-shelf-$row')),
                matching: find.text('暂时不可用'),
              ),
              findsOneWidget,
            );
          }
        }
        expect(
          find.descendant(of: section, matching: find.text('Announcement')),
          findsOneWidget,
        );
        expect(find.byKey(ValueKey('poll-stage:$pollId')), findsNothing);
        final requests = wire.requests
            .where(
              (r) =>
                  r.name == activityScopeMethod || r.name == activityReadMethod,
            )
            .length;
        await wire.connection.send(
          const BridgeEnvelope(
            protocolVersion: 1,
            messageType: 'event',
            name: activityConnectionEvent,
            sessionGeneration: 4,
            sequence: 2,
            payload: {'schemaVersion': 1, 'connectionGeneration': 2},
          ),
        );
        await tester.pumpAndSettle();
        expect(
          wire.requests.where(
            (r) =>
                r.name == activityScopeMethod || r.name == activityReadMethod,
          ),
          hasLength(requests),
        );
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(wire.close);
      },
    );
  }

  test('the activity section opens only when announcements really exist', () {
    // 0.7.3: without announcements the tab stays and is disabled (not removed).
    expect(
      communityWorkspaceSections(
        chat: true,
        ships: true,
        manage: false,
      )['broadcast'],
      isFalse,
    );
    expect(
      communityWorkspaceSections(
        chat: true,
        ships: true,
        manage: false,
        announcements: true,
      )['broadcast'],
      isTrue,
    );
  });

  for (final (locale, tab, title) in const [
    (Locale('zh', 'CN'), '活动', '组织活动'),
    (Locale('zh', 'TW'), '活動', '組織活動'),
    (Locale('en'), 'Activity', 'Organization activity'),
  ]) {
    testWidgets('names read correctly in $locale', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          supportedLocales: AppStrings.supportedLocales,
          localizationsDelegates: const [
            AppStringsDelegate(),
            ...GlobalMaterialLocalizations.delegates,
          ],
          home: Builder(
            builder: (context) {
              expect(workspaceText(context, 'section.broadcast'), tab);
              expect(workspaceText(context, 'activity.title'), title);
              final strings = AppStrings.of(context);
              expect(strings.text('officialFleet.tab.broadcasts'), tab);
              expect(
                strings.text('officialFleet.activity.title'),
                locale.languageCode == 'en'
                    ? 'Fleet activity'
                    : locale.countryCode == 'TW'
                    ? '艦隊活動'
                    : '舰队活动',
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );
    });
  }
}
