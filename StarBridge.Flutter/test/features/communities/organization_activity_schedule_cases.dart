part of 'organization_activity_page_test.dart';

void _scheduleCases() {
  testWidgets(
    'without schedule capability the three empty shelves keep their order',
    (tester) async {
      size(tester, const Size(1600, 1000));
      final wire = ActivityWire(eventCapability: false)
        ..organizations = [eventOrganization(events: [])];
      await tester.pumpWidget(
        scopedApp(
          OrganizationActivityPage(
            title: '星海舰桥',
            session: wire.session,
            target: (type: 'COMMUNITY', id: 'Example'),
          ),
          InteractionSuite.standard,
        ),
      );
      await _settle(tester);
      final shelves = [
        for (final id in ['schedule', 'poll'])
          find.byKey(ValueKey('activity-shelf-$id')),
      ];
      for (final (index, label, detail) in [
        (0, '日程', '即将开放'),
        (1, '投票', '没有进行中的投票'),
      ]) {
        final shelf = shelves[index];
        expect(inside(shelf, find.text(label)), findsOneWidget);
        expect(inside(shelf, find.text(detail)), findsOneWidget);
        if (index > 0) {
          expect(
            tester.getTopLeft(shelf).dy,
            greaterThan(tester.getTopLeft(shelves[index - 1]).dy),
          );
        }
      }
      // D204: today's sign is not on this page; the schedule row only shows
      // a note when tapped.
      expect(find.byKey(const Key('activity-shelf-fortune')), findsNothing);
      expect(
        inside(shelves.first, find.byType(ButtonStyleButton)),
        findsNothing,
      );
      for (final key in [
        'activity-calendar',
        'activity-create-event',
        'activity-all-events',
        'activity-event-shelf',
      ]) {
        expect(find.byKey(ValueKey(key)), findsNothing);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(wire.session.close);
    },
  );

  for (final overlay in [false, true]) {
    for (final width in [1600.0, 1100.0, overlay ? 900.0 : 760.0]) {
      testWidgets(
        'event longest inputs stay reachable at $width, overlay=$overlay',
        (tester) async {
          final viewport = Size(width, 900);
          size(tester, viewport);
          const target = (type: 'COMMUNITY', id: 'Example');
          final title = '联合训练' * 50;
          final names = ['组织成员名字' * 10, '曙光', '星云'];
          final wire = ActivityWire(eventCapability: true)
            ..organizations = [
              eventOrganization(
                events: [
                  {
                    ...eventFixture(
                      title: title,
                      response: 'GOING',
                      names: names,
                    ),
                    'location': '活动地点' * 50,
                    'notes': '小队活动备注' * 160,
                  },
                  eventFixture(
                    id: 'second-event',
                    title: '临时训练' * 50,
                    starts: eventNow.add(const Duration(minutes: 20)),
                  ),
                ],
              ),
            ]
            ..readBody = (request) => request.payload['eventHistory'] is Map
                ? {
                    'complete': true,
                    'organizations': [eventOrganization(events: [])],
                  }
                : null;
          wire.other = (request) {
            if (request.name == activityReminderRead) {
              expect(request.payload['kind'], 'event');
              wire.reply(request, {'globalEnabled': true, 'available': true});
            }
          };
          final page = OrganizationActivityPage(
            title: '星海舰桥',
            session: wire.session,
            target: target,
          );
          final navigator = GlobalKey<NavigatorState>();
          final menu = overlay ? menuActivityController(viewport) : null;
          if (menu != null) addTearDown(menu.dispose);
          await tester.pumpWidget(
            scopedApp(
              menu == null ? page : menuActivityOverlay(page, menu, navigator),
              InteractionSuite.standard,
            ),
          );
          await _settle(tester);
          expect(
            find.byKey(const ValueKey('event-stage:second-event')),
            findsOneWidget,
          );
          final shelf = find.byKey(const Key('activity-event-shelf'));
          expect(shelf, findsOneWidget);
          final manualChoice = inside(shelf, find.text(title));
          await reveal(tester, manualChoice);
          expect(manualChoice.hitTestable(), findsOneWidget);
          await tester.tap(manualChoice);
          await _settle(tester);
          expect(
            find.byKey(const ValueKey('event-stage:$eventId')),
            findsOneWidget,
          );
          expect(find.byKey(const Key('activity-calendar')), findsOneWidget);
          expect(find.byKey(const Key('activity-all-events')), findsOneWidget);
          final entry = find.byKey(const Key('activity-all-events'));
          await expectReachable(tester, entry);
          await tester.tap(entry);
          await _settle(tester);
          final allEvents = find.byKey(const Key('activity-all-events-page'));
          expect(allEvents, findsOneWidget);
          expect(find.byType(Dialog), findsNothing);
          expect(
            inside(allEvents, find.textContaining('眼下的事')),
            width < 800 ? findsNothing : findsOneWidget,
          );
          final longRow = inside(
            allEvents,
            find.byKey(const ValueKey('activity-all-events-row:$eventId')),
          );
          await expectPaintedText(tester, longRow, title);
          await expectPaintedText(tester, longRow, '活动地点' * 50);
          if (width >= 800) {
            final currentRow = inside(
              allEvents,
              find.byKey(
                const ValueKey('activity-all-events-current:event:$eventId'),
              ),
            );
            await expectPaintedText(
              tester,
              currentRow,
              title,
              visiblePrefix: '联合训练',
              lineLimit: 2,
            );
          }
          final past = buttonFor(find.text('过去的'));
          await expectReachable(tester, past);
          await tester.tap(past);
          await _settle(tester);
          expect(find.text('还没有过去的活动'), findsOneWidget);
          final month = find.byKey(const Key('activity-event-month'));
          await expectReachable(tester, month);
          await tester.tap(month);
          await _settle(tester);
          expect(find.text('看列表 ›'), findsOneWidget);
          // D535: the month is the r13-10 calendar, not a bare table.
          expect(
            inside(allEvents, find.byKey(const Key('activity-event-calendar'))),
            findsOneWidget,
          );
          final back = find.byKey(const Key('activity-all-events-back'));
          await expectReachable(tester, back);
          await tester.tap(back);
          await _settle(tester);
          expect(allEvents, findsNothing);
          expect(
            find.byKey(const ValueKey('event-stage:$eventId')),
            findsOneWidget,
          );
          await expectReachable(
            tester,
            find.byKey(const Key('activity-event-reminder')),
          );
          final roster = find.byKey(const Key('activity-event-roster'));
          await expectReachable(tester, roster);
          await tester.tap(roster);
          await _settle(tester);
          final dialog = find.byType(AlertDialog);
          for (final name in names) {
            await expectPaintedText(tester, dialog, name);
          }
          await tester.tap(inside(dialog, find.text('关闭')));
          await _settle(tester);
          final create = find.byKey(const Key('activity-create-event'));
          await expectReachable(tester, create);
          await tester.tap(create);
          await _settle(tester);
          final field = find.byKey(const Key('event-compose-title'));
          await expectReachable(tester, field);
          await tester.enterText(field, title);
          await expectReachable(
            tester,
            find.byKey(const Key('event-compose-submit')),
          );
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(wire.session.close);
        },
      );
    }

    for (final gate in [
      'no capability',
      'activities.unavailable',
      'activities.upgradeRequired',
    ]) {
      testWidgets(
        'event controls have no residue after $gate, overlay=$overlay',
        (tester) async {
          final viewport = const Size(1100, 850);
          size(tester, viewport);
          const target = (type: 'COMMUNITY', id: 'Example');
          final capability = gate != 'no capability';
          final wire = ActivityWire(eventCapability: capability)
            ..organizations = [
              eventOrganization(
                polls: [eventPollFixture()],
                events: [
                  eventFixture(response: 'GOING'),
                  eventFixture(
                    id: 'other',
                    title: '备用训练',
                    starts: eventNow.add(const Duration(hours: 4)),
                  ),
                ],
              ),
            ];
          wire.other = (request) {
            if (request.name == activityReminderRead) {
              wire.reply(request, {'enabled': true, 'globalEnabled': true});
            }
          };
          final page = OrganizationActivityPage(
            title: '星海舰桥',
            session: wire.session,
            target: target,
          );
          final navigator = GlobalKey<NavigatorState>();
          final menu = overlay ? menuActivityController(viewport) : null;
          if (menu != null) addTearDown(menu.dispose);
          await tester.pumpWidget(
            scopedApp(
              menu == null ? page : menuActivityOverlay(page, menu, navigator),
              InteractionSuite.standard,
            ),
          );
          await _settle(tester);
          const keys = [
            'event-stage:$eventId',
            'activity-event-shelf',
            'activity-create-event',
            'activity-all-events',
            'activity-calendar',
            'activity-event-reminder',
          ];
          if (capability) {
            for (final key in keys) {
              expect(find.byKey(ValueKey(key)), findsOneWidget);
            }
            final history = find.byKey(const Key('activity-all-polls'));
            await expectReachable(tester, history);
            await tester.tap(history);
            await _settle(tester);
            final poll = inside(
              find.byType(AlertDialog),
              find.byType(ListTile),
            ).first;
            await reveal(tester, poll);
            await tester.tap(poll);
            await _settle(tester);
            expect(
              find.byKey(const Key('activity-event-convert')),
              findsOneWidget,
            );
            wire.readError = gate;
            wire.event(activityInvalidatedEvent, scopeRef: wire.scope);
            await _settle(tester);
          }
          for (final key in [
            ...keys,
            'activity-event-convert',
            'activity-event-converted',
          ]) {
            expect(find.byKey(ValueKey(key)), findsNothing);
          }
          expect(find.text(eventTitle), findsNothing);
          expect(find.text('备用训练'), findsNothing);
          final schedule = find.byKey(const Key('activity-shelf-schedule'));
          if (!capability) {
            expect(inside(schedule, find.byType(Text)), findsNWidgets(2));
            expect(inside(schedule, find.text('日程')), findsOneWidget);
            expect(inside(schedule, find.text('即将开放')), findsOneWidget);
            expect(inside(schedule, find.byType(InkWell)), findsNothing);
            expect(
              inside(schedule, find.byType(ButtonStyleButton)),
              findsNothing,
            );
          } else {
            // A failed read names the reason on the row; nothing to open.
            final failed = find.byKey(
              const ValueKey('activity-shelf-failure-schedule'),
            );
            expect(schedule, findsNothing);
            expect(inside(failed, find.textContaining('没读到：')), findsOne);
            expect(inside(failed, find.byType(InkWell)), findsNothing);
          }
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(wire.session.close);
        },
      );
    }
  }

  testWidgets(
    'rally leads the deck, then a soon event, then a poll due today',
    (tester) async {
      size(tester, const Size(1600, 980));
      const target = (type: 'COMMUNITY', id: 'Example');
      final wire = ActivityWire(eventCapability: true)
        ..organizations = [
          eventOrganization(
            events: [
              eventFixture(starts: eventNow.add(const Duration(minutes: 12))),
            ],
            polls: [
              pollFixture(closesAt: eventNow.add(const Duration(hours: 2))),
            ],
          ),
        ];
      Future<void> mount({Widget? rally}) async {
        await tester.pumpWidget(
          scopedApp(
            OrganizationActivityTime(
              offset: const Duration(hours: 8),
              child: OrganizationActivityPage(
                title: '星海舰桥',
                session: wire.session,
                target: target,
                rally: rally,
              ),
            ),
            InteractionSuite.standard,
          ),
        );
        await _settle(tester);
      }

      await mount(rally: const Text('正在召集'));
      expect(find.text('正在召集'), findsOneWidget);
      expect(find.byKey(const ValueKey('event-stage:$eventId')), findsNothing);
      expect(find.byKey(const Key('activity-event-shelf')), findsOneWidget);
      await mount();
      expect(
        find.byKey(const ValueKey('event-stage:$eventId')),
        findsOneWidget,
      );
      expect(find.textContaining('马上开始'), findsOneWidget);
      wire.organizations = [
        eventOrganization(
          polls: [
            pollFixture(closesAt: eventNow.add(const Duration(hours: 2))),
          ],
        ),
      ];
      wire.event(activityInvalidatedEvent, scopeRef: wire.scope);
      await _settle(tester);
      expect(find.byKey(const ValueKey('event-stage:$eventId')), findsNothing);
      expect(find.byKey(ValueKey('poll-stage:$pollId')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(wire.session.close);
    },
  );

  testWidgets(
    'manual selection keeps full frost with a rally or poll and yields at archive',
    (tester) async {
      size(tester, const Size(1600, 980));
      const target = (type: 'COMMUNITY', id: 'Example');
      final original = eventFixture(title: '稍后的训练');
      final poll = pollFixture(
        closesAt: eventNow.add(const Duration(hours: 8)),
      );
      final wire = ActivityWire(eventCapability: true)
        ..organizations = [
          eventOrganization(events: [original], polls: [poll]),
        ];
      Future<void> mount({Widget? rally}) async {
        await tester.pumpWidget(
          scopedApp(
            OrganizationActivityTime(
              offset: const Duration(hours: 8),
              child: OrganizationActivityPage(
                title: '星海舰桥',
                session: wire.session,
                target: target,
                rally: rally,
              ),
            ),
            InteractionSuite.standard,
          ),
        );
        await _settle(tester);
      }

      await mount(rally: const Text('正在召集'));
      final shelf = find.byKey(const Key('activity-event-shelf'));
      final choice = inside(shelf, find.text('稍后的训练')).first;
      await reveal(tester, choice);
      await tester.tap(choice);
      await _settle(tester);
      expect(find.byKey(const Key('event-stage:$eventId')), findsOneWidget);
      const full = Key('activity-stage-frost-full');
      const half = Key('activity-stage-frost-half');
      expect(find.byKey(full), findsOneWidget);
      expect(find.byKey(half), findsNothing);

      await mount();
      expect(find.byKey(full), findsOneWidget);
      expect(find.byKey(half), findsNothing);

      wire.organizations = [
        eventOrganization(events: [original]),
      ];
      wire.event(activityInvalidatedEvent, scopeRef: wire.scope);
      await _settle(tester);
      expect(find.byKey(half), findsOneWidget);
      expect(find.byKey(full), findsNothing);

      wire.organizations = [
        {
          ...eventOrganization(events: [original], polls: [poll]),
          'serverTime': eventNow
              .add(const Duration(hours: 4))
              .toIso8601String(),
        },
      ];
      wire.event(activityInvalidatedEvent, scopeRef: wire.scope);
      await _settle(tester);
      expect(find.byKey(const Key('event-stage:$eventId')), findsNothing);
      expect(find.byKey(ValueKey('poll-stage:$pollId')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(wire.session.close);
    },
  );
}
