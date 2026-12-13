import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/routing/destination_section.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_page.dart';
import 'package:starbridge_flutter/platform/window/native_viewport_visibility.dart';
import 'package:starbridge_flutter/platform/bridge/activity_protocol.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

import '../../_support/organization_activity_wire.dart';
import '../../_support/notification_popup_actions.dart';

import 'package:starbridge_flutter/app/social_windows/social_window_codec.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;

void main() {
  test(
    'inbox discards the entire read from a replaced activity connection',
    () async {
      final wire = ActivityWire(eventCapability: true);
      wire.session.acceptHostCapabilities([
        ...wire.session.hostCapabilities,
        'notificationInbox.read',
      ]);
      final protocol = ActivityProtocol.of(wire.session)..acceptConnection(1);
      final held = Completer<BridgeEnvelope>();
      wire.other = (request) {
        if (request.name == 'notificationInbox.read') held.complete(request);
      };
      final inbox = NotificationInboxController(wire.session);
      addTearDown(() async {
        inbox.dispose();
        await wire.session.close();
      });

      final reading = inbox.refresh();
      final request = await held.future;
      protocol.acceptConnection(2);
      final now = DateTime.utc(2030);
      final schedule = InboxItem(
        'a' * 32,
        'activities',
        'normal',
        '旧日程',
        '',
        now,
        false,
        'organization_activities',
        '',
        true,
        'COMMUNITY:demo',
        'EventCreated',
      );
      final system = InboxItem(
        'b' * 32,
        'system',
        'normal',
        '旧系统消息',
        '',
        now,
        false,
        '',
        '',
        true,
      );
      final old = {
        'unreadCount': 2,
        'items': [encodeInbox(schedule), encodeInbox(system)],
      };
      wire.reply(request, old);
      expect(await reading, isFalse);
      expect(inbox.items, isEmpty);
      expect(inbox.unread.value, 0);
      expect(inbox.busy, isFalse);

      wire.other = (request) {
        if (request.name == 'notificationInbox.read') {
          wire.reply(request, {
            'unreadCount': 1,
            'items': [encodeInbox(schedule)],
          });
        }
      };
      expect(await inbox.refresh(), isTrue);
      expect(inbox.items.single.reference, schedule.reference);
      expect(inbox.unread.value, 1);
    },
  );

  for (final capability in [false, true]) {
    test(
      'daily schedule notices are scoped to the event capability: $capability',
      () async {
        final wire = ActivityWire(eventCapability: capability);
        wire.session.acceptHostCapabilities([
          ...wire.session.hostCapabilities,
          'notificationInbox.read',
          activityResolveNotice,
        ]);
        final references = <String, String>{
          'EventCreated': 'a' * 32,
          'EventRescheduled': 'b' * 32,
          'EventCancelled': 'c' * 32,
        };
        wire.other = (request) {
          if (request.name == 'notificationInbox.read') {
            wire.reply(request, {
              'unreadCount': 3,
              'items': [
                for (final entry in references.entries)
                  encodeInbox(
                    InboxItem(
                      entry.value,
                      'activities',
                      'normal',
                      entry.key,
                      '',
                      DateTime.utc(2030),
                      false,
                      'organization_activities',
                      '',
                      true,
                      'COMMUNITY:demo',
                      entry.key,
                    ),
                  ),
              ],
            });
          } else if (request.name == activityResolveNotice) {
            wire.reply(request, {
              'status': 'available',
              'scopeType': 'COMMUNITY',
              'scopeId': 'demo',
              'eventId': 'event',
            });
          }
        };
        final inbox = NotificationInboxController(wire.session);
        addTearDown(() async {
          inbox.dispose();
          await wire.session.close();
        });
        expect(await inbox.refresh(), isTrue);
        expect(inbox.items, hasLength(capability ? 3 : 0));
        expect(
          (await inbox.resolveActivity(references.values.first))?['eventId'],
          capability ? 'event' : null,
        );
        if (capability) {
          wire.session.acceptHostCapabilities(
            wire.session.hostCapabilities.where(
              (name) => name != activityEventsCapability,
            ),
          );
          await pumpEventQueue();
          expect(inbox.items, isEmpty);
        }
      },
    );
  }

  test(
    'activity target uses the first colon and only known organization types',
    () {
      expect(destinationSection(activityInboxRoute('COMMUNITY:demo:42')!), (
        '/communities',
        'activities:demo:42',
      ));
      expect(destinationSection(activityInboxRoute('OFFICIAL_FLEET:42')!), (
        '/fleet',
        'activities:42',
      ));
      expect(activityInboxRoute('UNKNOWN:demo'), isNull);
      expect(activityInboxRoute('COMMUNITY:'), isNull);
    },
  );

  test('wire route carries only the selected inbox reference', () {
    final uri = Uri.parse(
      activityInboxRoute('COMMUNITY:demo', reference: 'a' * 32)!,
    );
    expect(uri.queryParameters, {
      'section': 'activities:demo',
      'notice': 'a' * 32,
    });
  });

  test('inbox sends the selected reference to the host and hides activities on closure', () async {
    final wire = ActivityWire();
    wire.session.acceptHostCapabilities([
      ...wire.session.hostCapabilities,
      'notificationInbox.read',
      activityResolveNotice,
    ]);
    final reference = 'a' * 32;
    Map<String, Object?> item(String ref, String category, String target) => {
      'reference': ref,
      'category': category,
      'priority': 'normal',
      'title': 'Fixture',
      'body': '',
      'createdAt': '2030-01-01T00:00:00Z',
      'read': false,
      'isAvailable': true,
      'actionTarget': target,
      'actionLabel': '',
      'actionEntityId': 'COMMUNITY:demo',
    };
    wire.other = (request) {
      if (request.name == 'notificationInbox.read') {
        wire.reply(request, {
          'unreadCount': 2,
          'items': [
            item(reference, 'activities', 'organization_activities'),
            item('b' * 32, 'system', ''),
          ],
        });
      } else if (request.name == activityResolveNotice) {
        wire.reply(request, {
          'status': 'available',
          'scopeType': 'COMMUNITY',
          'scopeId': 'demo',
          'pollId': 'fixture',
        });
      }
    };
    final inbox = NotificationInboxController(wire.session);
    expect(await inbox.refresh(), isTrue);
    expect((await inbox.resolveActivity(reference))?['pollId'], 'fixture');
    expect(wire.requests.last.name, activityResolveNotice);
    expect(wire.requests.last.payload, {
      'schemaVersion': 1,
      'reference': reference,
    });
    ActivityProtocol.of(wire.session).rememberBlock('activities.unavailable');
    expect(inbox.items.single.category, 'system');
    expect(inbox.unread.value, 1);
    expect(await inbox.resolveActivity(reference), isNull);
    inbox.dispose();
    await wire.session.close();
  });

  testWidgets(
    'activity filter resets to all types on closure and stays hidden after sign-out',
    (tester) async {
      // Categories share the window select with unread/action views.
      size(tester, const Size(800, 950));
      final wire = ActivityWire()..connectionGeneration = 1;
      wire.session.acceptHostCapabilities([
        ...wire.session.hostCapabilities,
        'notificationInbox.read',
      ]);
      final items = [
        InboxItem(
          'a' * 32,
          'activities',
          'normal',
          'Activity fixture',
          'Body',
          DateTime(2026),
          true,
          'organization_activities',
          '',
          true,
          'COMMUNITY:demo',
        ),
        InboxItem(
          'b' * 32,
          'system',
          'normal',
          'System fixture',
          'Body',
          DateTime(2026),
          true,
          '',
          '',
          true,
        ),
      ];
      wire.other = (request) {
        if (request.name == 'notificationInbox.read') {
          wire.reply(request, {
            'unreadCount': 0,
            'items': items.map(encodeInbox).toList(),
          });
        }
      };
      final inbox = NotificationInboxController(wire.session);
      addTearDown(inbox.dispose);
      await tester.pumpWidget(
        scopedApp(
          NativeViewportScope(
            active: false,
            child: NotificationInboxPage(controller: inbox),
          ),
          InteractionSuite.standard,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('活动'), findsWidgets); // row label (and its action)
      await selectNotificationView(tester, 'cat:activities');
      expect(find.text('Activity fixture'), findsOneWidget);
      expect(find.text('System fixture'), findsNothing);
      final protocol = ActivityProtocol.of(wire.session);
      protocol.rememberBlock('activities.unavailable');
      await tester.pumpAndSettle();
      expect(find.text('System fixture'), findsOneWidget);
      expect(find.text('Activity fixture'), findsNothing);
      expect(find.text('全部'), findsOneWidget);
      await tester.tap(find.byKey(const Key('notification-popup-filter')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey<Object>((
            'notification-popup-filter',
            'cat:activities',
          )),
        ),
        findsNothing,
      );
      await tester.tap(
        find.byKey(
          const ValueKey<Object>(('notification-popup-filter', 'all')),
        ),
      );
      await tester.pumpAndSettle();
      wire.accountState = 'signedOut';
      wire.event('account.changed', generation: 2);
      await tester.pumpAndSettle();
      expect(inbox.activitiesVisible, isFalse);
      expect(inbox.items, isEmpty);
      expect(find.text('Activity fixture'), findsNothing);
      await tester.tap(find.byKey(const Key('notification-popup-filter')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey<Object>((
            'notification-popup-filter',
            'cat:activities',
          )),
        ),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(wire.session.close);
    },
  );
}
