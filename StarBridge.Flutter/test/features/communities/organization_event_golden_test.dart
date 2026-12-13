import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/product_features.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/common/organization_activity_metrics.dart';
import 'package:starbridge_flutter/features/common/organization_activity_page.dart';
import 'package:starbridge_flutter/features/common/organization_activity_reader.dart';
import 'package:starbridge_flutter/features/common/organization_activity_time.dart';
import 'package:starbridge_flutter/features/common/organization_event.dart';
import 'package:starbridge_flutter/features/common/organization_event_compose.dart';
import 'package:starbridge_flutter/features/common/organization_event_shelf.dart';
import 'package:starbridge_flutter/features/common/organization_event_view.dart';
import 'package:starbridge_flutter/features/common/organization_poll.dart';
import 'package:starbridge_flutter/features/common/organization_poll_actions.dart';
import 'package:starbridge_flutter/platform/bridge/activity_protocol.dart';

import '../../_support/restricted_files.dart';
import '../../_support/organization_activity_menu.dart';
import '../../_support/organization_activity_wire.dart';
import '../../_support/organization_event_fixture.dart';
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show loadFonts, size;

const _target = (type: 'COMMUNITY', id: 'Example');
const _boundary = Key('event-golden-boundary');

// 用户 11-23 认可截图，日程 14 张基线都已生成（past 一页在 D56 整页改完后认可）。

void main() {
  setUpAll(loadFonts);
  final mode = menuOverlayEnabled ? 'menu-enabled' : 'menu-disabled';
  for (final scene in [
    'stage',
    'soon',
    'states',
    'shelf',
    'compose',
    'convert',
    'past',
  ]) {
    final name = 'sched-$scene-$mode';
    final path = 'goldens/$name.png';
    restrictedTestWidgets(name, (tester) async {
      final wire = ActivityWire(eventCapability: true)
        ..organizations = [
          eventOrganization(
            events: [
              eventFixture(
                response: scene == 'soon' ? 'GOING' : null,
                starts: scene == 'soon'
                    ? eventNow.add(const Duration(minutes: 12))
                    : null,
              ),
            ],
          ),
        ];
      wire.other = (request) {
        if (request.name == activityReminderRead) {
          wire.reply(request, {
            'enabled': true,
            'available': true,
            'globalEnabled': true,
            'remindedAt': eventNow
                .subtract(const Duration(minutes: 18))
                .toIso8601String(),
          });
        }
      };
      wire.readBody = (request) => request.payload.containsKey('eventHistory')
          ? {
              'complete': true,
              'organizations': [
                eventOrganization(
                  events: [
                    eventFixture(
                      id: 'p1',
                      title: '先遣训练',
                      starts: eventNow.subtract(const Duration(days: 1)),
                    ),
                    eventFixture(
                      id: 'p2',
                      title: '运输护航',
                      starts: eventNow.subtract(const Duration(days: 2)),
                      shifted: true,
                    ),
                    eventFixture(
                      id: 'p3',
                      title: '新人带飞',
                      starts: eventNow.subtract(const Duration(days: 9)),
                      cancelled: true,
                    ),
                  ],
                ),
              ],
            }
          : null;
      final reader = OrganizationActivityReader(wire.session, _target);
      final actions = PollActions(reader);
      final fixtures = [
        eventFixture(going: 12),
        eventFixture(closes: eventNow, response: 'GOING'),
        eventFixture(cancelled: true),
        eventFixture(shifted: true, response: 'GOING'),
        eventFixture(starts: eventNow.subtract(const Duration(minutes: 8))),
        eventFixture(response: 'GOING'),
      ].map(OrganizationEvent.fromWire).toList();
      // The compose scene shows both dialogs side by side at their real widths
      // (1152 and 1203 at the 1600 px scale), so it needs a wider canvas.
      final viewport = Size(
        scene == 'compose' ? 2500 : 1600,
        scene == 'states' ? 1280 : 1000,
      );
      size(tester, viewport);
      final menu = menuOverlayEnabled ? menuActivityController(viewport) : null;
      try {
        if (const ['compose', 'convert', 'states', 'shelf'].contains(scene)) {
          // The reader lives in the fake test zone: awaiting refresh() inside
          // runAsync never completes, so real waits and frames alternate.
          reader.setActive(true);
          for (
            var i = 0;
            i < 100 && reader.status != OrganizationActivityStatus.ready;
            i++
          ) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump();
          }
          expect(reader.status, OrganizationActivityStatus.ready);
        }
        final Widget content = switch (scene) {
          'compose' => Row(
            children: [
              Expanded(
                child: OrganizationEventCompose(
                  organizationName: '星海舰桥',
                  reader: reader,
                  actions: actions,
                ),
              ),
              Expanded(
                child: OrganizationEventCompose(
                  organizationName: '星海舰桥',
                  reader: reader,
                  actions: actions,
                  original: reader.events.first,
                ),
              ),
            ],
          ),
          'convert' => OrganizationEventCompose(
            organizationName: '星海舰桥',
            reader: reader,
            actions: actions,
            poll: OrganizationPoll.fromWire(eventPollFixture()),
          ),
          'states' || 'shelf' => GridView.count(
            crossAxisCount: scene == 'shelf' ? 2 : 3,
            childAspectRatio: scene == 'shelf' ? 2.1 : 1.1,
            children: [
              for (final (index, event) in fixtures.indexed)
                OrganizationActivityTime(
                  offset: Duration(hours: index == 5 ? 9 : 8),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: SingleChildScrollView(
                      child: scene == 'shelf'
                          ? OrganizationEventShelf(
                              events: [
                                event,
                                OrganizationEvent.fromWire(
                                  eventFixture(id: 'later1', title: '运输护航'),
                                ),
                                OrganizationEvent.fromWire(
                                  eventFixture(id: 'later2', title: '新人带飞'),
                                ),
                              ],
                              now: eventNow,
                              weekCount: 3,
                              actions: actions,
                              open: (_) {},
                            )
                          : OrganizationEventView(
                              event: event,
                              now: eventNow,
                              weekCount: 3,
                              reader: reader,
                              actions: actions,
                            ),
                    ),
                  ),
                ),
            ],
          ),
          _ => OrganizationActivityPage(
            title: '星海舰桥',
            session: wire.session,
            target: _target,
          ),
        };
        final page = OrganizationActivityTime(
          offset: const Duration(hours: 8),
          child: ActivityMetrics(width: 1600, child: content),
        );
        await tester.pumpWidget(
          scopedApp(
            RepaintBoundary(
              key: _boundary,
              child: menu == null
                  ? page
                  : menuActivityOverlay(
                      page,
                      menu,
                      GlobalKey<NavigatorState>(),
                    ),
            ),
            InteractionSuite.standard,
            reduce: true,
          ),
        );
        await _settleFrames(tester);
        final Finder frame;
        if (scene == 'past') {
          await tester.tap(find.byKey(const Key('activity-calendar')));
          await _settleFrames(tester);
          await tester.tap(find.byKey(const Key('activity-event-past')));
          await _settleFrames(tester);
          frame = find.byKey(_boundary);
        } else {
          frame = find.byKey(_boundary);
        }
        // Generating the reviewed baselines writes them; otherwise a missing
        // image must fail instead of being created silently.
        if (!autoUpdateGoldenFiles) {
          expect(
            File('test/features/communities/$path').existsSync(),
            isTrue,
            reason: 'Missing reviewed baseline: $path',
          );
        }
        expect(tester.takeException(), isNull);
        await expectLater(frame, matchesGoldenFile(path));
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        menu?.dispose();
        actions.dispose();
        reader.dispose();
        await tester.runAsync(wire.session.close);
      }
    }, kind: 'golden', path: 'test/features/communities/$path');
  }
}

// Scenes with a focused field or a live countdown never settle, so frames are
// pumped for a fixed time instead of pumpAndSettle.
Future<void> _settleFrames(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
