import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_tooltip.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/common/organization_activity_reader.dart';
import 'package:starbridge_flutter/features/common/organization_activity_source.dart';
import 'package:starbridge_flutter/features/common/organization_event.dart';
import 'package:starbridge_flutter/features/common/organization_event_shelf.dart';
import 'package:starbridge_flutter/features/common/organization_event_view.dart';
import 'package:starbridge_flutter/features/common/organization_poll.dart';
import 'package:starbridge_flutter/features/common/organization_poll_actions.dart';
import 'package:starbridge_flutter/features/common/organization_poll_view.dart';
import 'package:starbridge_flutter/features/common/user_interaction.dart';
import 'package:starbridge_flutter/features/common/user_profile_page.dart';

import '../../_support/organization_activity_wire.dart';
import '../../_support/organization_event_fixture.dart';
import '../../_support/organization_poll_fixture.dart';
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;
import 'community_visitor_profile_test.dart' show VisitorPort;

const _scope = 'officialFleet:7';
final _author = 'a0' * 32;
final _cancelledBy = 'f9' * 32;
const _authorName = '日程和投票发起人';
const _cancelledByName = '取消人';
const _pollTitle = '周末活动投票';

const _relayReason = '这条来自旧服务，暂时无法查看资料';

Color? _textColor(InlineSpan span, String name, [Color? inherited]) {
  if (span is! TextSpan) return null;
  final color = span.style?.color ?? inherited;
  if (span.text?.contains(name) == true) return color;
  for (final child in span.children ?? const <InlineSpan>[]) {
    final found = _textColor(child, name, color);
    if (found != null) return found;
  }
  return null;
}

void main() {
  test('relay profile explanation is localized in all three languages', () {
    final translations = {
      Locale('zh', 'CN'): _relayReason,
      Locale('zh', 'TW'): '這則來自舊服務，暫時無法查看資料',
      Locale('en', 'US'):
          "This comes from an older service; the profile can't be opened yet.",
    };
    for (final entry in translations.entries) {
      expect(
        AppStrings.resolve(entry.key).text('profile.visitor.relayActivity'),
        entry.value,
      );
    }
  });

  test(
    'activity reads use each response source and accept older hosts',
    () async {
      const fleet = (type: 'OFFICIAL_FLEET', id: '7');
      final wire = ActivityWire(eventCapability: true)
        ..readBody = (request) {
          final fields = request.payload;
          return {
            'complete': true,
            'features': ['events'],
            if (fields.containsKey('pollHistory'))
              'activitySource': 'native'
            else if (fields.containsKey('eventHistory'))
              'activitySource': 7
            else if (!fields.containsKey('eventGoingPage'))
              'activitySource': 'relay',
            'organizations': [
              {
                ...eventOrganization(polls: [pollFixture()]),
                'scopeType': fleet.type,
                'scopeId': fleet.id,
                // Only the response envelope supplies the source.
                'activitySource': 'relay',
              },
            ],
          };
        };
      final reader = OrganizationActivityReader(wire.session, fleet)
        ..setActive(true);
      addTearDown(() async {
        reader.dispose();
        await wire.session.close();
      });
      await pumpEventQueue();

      expect(
        reader.polls.polls.single.activitySource,
        OrganizationActivitySource.relay,
      );
      expect(
        reader.events.single.activitySource,
        OrganizationActivitySource.relay,
      );
      expect(
        (await reader.history(const {})).polls.single.activitySource,
        OrganizationActivitySource.native,
      );
      expect(
        (await reader.eventHistory()).events.single.activitySource,
        OrganizationActivitySource.unknown,
      );
      expect(
        (await reader.eventGoingPage(eventId, 'next'))?.activitySource,
        OrganizationActivitySource.unknown,
      );
      expect(
        OrganizationActivitySource.fromWire('Native'),
        OrganizationActivitySource.unknown,
      );
    },
  );
  test('activity rows accept only 64 lowercase hexadecimal profile refs', () {
    final eventRow = eventFixture();
    final pollRow = pollFixture();
    for (final row in [eventRow, pollRow]) {
      row['authorRef'] = _author;
      row['cancelledByRef'] = _cancelledBy;
    }
    final event = OrganizationEvent.fromWire(eventRow);
    final poll = OrganizationPoll.fromWire(pollRow);
    expect((event.authorRef, event.cancelledByRef), (_author, _cancelledBy));
    expect((poll.authorRef, poll.cancelledByRef), (_author, null));

    for (final invalid in [
      null,
      7,
      '',
      'a' * 63,
      'a' * 65,
      'G' * 64,
      'A' * 64,
      'g' * 64,
      '${'a' * 63}\n',
      '$_author\n',
    ]) {
      final event = OrganizationEvent.fromWire({
        ...eventRow,
        'authorRef': invalid,
        'cancelledByRef': invalid,
      });
      final poll = OrganizationPoll.fromWire({
        ...pollRow,
        'authorRef': invalid,
        'cancelledByRef': invalid,
      });
      expect((event.authorRef, event.cancelledByRef), (null, null));
      expect((poll.authorRef, poll.cancelledByRef), (null, null));
    }
    final oldEvent = OrganizationEvent.fromWire(eventFixture());
    final oldPoll = OrganizationPoll.fromWire(pollFixture());
    expect((oldEvent.authorRef, oldEvent.cancelledByRef), (null, null));
    expect((oldPoll.authorRef, oldPoll.cancelledByRef), (null, null));
  });

  for (final surface in [
    'poll',
    'ended poll',
    'event stage',
    'event shelf',
    'cancelled event',
  ]) {
    testWidgets('$surface name clicks open only linked fleet profiles', (
      tester,
    ) async {
      size(tester, const Size(1200, 900));
      final wire = ActivityWire(eventCapability: true);
      final reader = OrganizationActivityReader(wire.session, (
        type: 'OFFICIAL_FLEET',
        id: '7',
      ));
      final actions = PollActions(reader);
      final port = VisitorPort();
      addTearDown(() async {
        actions.dispose();
        reader.dispose();
        await port.close();
        await wire.session.close();
      });

      final opened = <Map<String, Object?>>[];
      final navigation = UserPageNavigation()
        ..open = (context, builder, _) async {
          final page = builder(context) as UserProfilePage;
          opened.add(page.target.payload);
        };
      var cardOpens = 0;
      void openCard() => cardOpens++;
      final ended = surface == 'ended poll';
      final isPoll = surface == 'poll' || ended;
      final cancelled =
          surface == 'cancelled event' || surface == 'event shelf';

      Future<void> show({
        required bool linked,
        String? source = 'native',
      }) async {
        final poll = PollPage.fromWire(
          {
            'polls': [
              {
                ...pollFixture(
                  closesAt: eventNow.add(const Duration(hours: 2)),
                ),
                'title': _pollTitle,
                'authorDisplayName': _authorName,
                if (linked) 'authorRef': _author,
                if (ended) ...{
                  'status': 'ENDED',
                  'endedByDisplayName': _cancelledByName,
                },
              },
            ],
          },
          profileSourceRef: _scope,
          activitySource: source,
        ).polls.single;
        final event = OrganizationEventPage.fromWire(
          {
            'events': [
              {
                ...eventFixture(cancelled: cancelled),
                'authorDisplayName': _authorName,
                if (cancelled) 'cancelledByDisplayName': _cancelledByName,
                if (linked) 'authorRef': _author,
                if (linked && cancelled) 'cancelledByRef': _cancelledBy,
              },
            ],
          },
          profileSourceRef: _scope,
          activitySource: source,
        ).events.single;
        final view = switch (surface) {
          'poll' || 'ended poll' => OrganizationPollView(
            poll: poll,
            now: eventNow,
            shelf: true,
            open: openCard,
          ),
          'event shelf' => OrganizationEventShelf(
            events: [event],
            now: eventNow,
            weekCount: 1,
            actions: actions,
            open: (_) => openCard(),
          ),
          _ => OrganizationEventView(
            event: event,
            now: eventNow,
            reader: reader,
            actions: actions,
            open: openCard,
          ),
        };
        await tester.pumpWidget(
          scopedApp(
            UserInteractionScope(
              port: port,
              navigation: navigation,
              child: SingleChildScrollView(
                child: surface == 'event shelf'
                    ? view
                    : InkWell(onTap: openCard, child: view),
              ),
            ),
            InteractionSuite.standard,
            reduce: true,
          ),
        );
        await tester.pumpAndSettle();
      }

      final names = [
        if (surface != 'cancelled event') (_authorName, _author),
        if (cancelled || ended) (_cancelledByName, _cancelledBy),
      ];
      final linkedNames = ended ? [(_authorName, _author)] : names;
      final anchors = find.byKey(const Key('user-avatar-menu-anchor'));
      final title = find.text(isPoll ? _pollTitle : eventTitle);

      await show(linked: true);
      expect(anchors, findsNWidgets(linkedNames.length));
      if (ended) {
        expect(
          find.textContaining('已结束 · $_cancelledByName 提前结束'),
          findsOneWidget,
        );
        expect(find.text(_cancelledByName), findsNothing);
      }
      for (final (name, _) in linkedNames) {
        await tester.tap(find.text(name));
        await tester.pumpAndSettle();
      }
      expect(opened, [
        for (final (_, reference) in linkedNames)
          {
            'source': 'officialFleet',
            'reference': reference,
            'contextRef': _scope,
            'query': '',
          },
      ]);
      expect(cardOpens, 0);
      await tester.tap(title);
      await tester.pumpAndSettle();
      expect(cardOpens, 1);

      await show(linked: false);
      expect(anchors, findsNothing);
      for (final (name, _) in names) {
        expect(find.textContaining(name), findsOneWidget);
      }
      await tester.tap(title);
      await tester.pumpAndSettle();
      expect(opened, hasLength(linkedNames.length));
      expect(cardOpens, 2);

      void expectPlainNames() {
        expect(anchors, findsNothing);
        for (final (name, _) in names) {
          final label = find.textContaining(name);
          expect(label, findsOneWidget);
          final richText = find.descendant(
            of: label,
            matching: find.byType(RichText),
          );
          final context = tester.element(richText);
          final color = _textColor(
            tester.widget<RichText>(richText).text,
            name,
          );
          expect(color, isNotNull);
          expect(color, isNot(context.tokens.colors.textDisabled));
        }
      }

      expectPlainNames();
      await show(linked: true, source: null);
      expectPlainNames();

      for (final linked in [false, true]) {
        await show(linked: linked, source: 'relay');
        expect(anchors, findsNothing);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        for (final (name, _) in names) {
          final label = find.text(name);
          expect(label, findsOneWidget);
          final context = tester.element(label);
          expect(
            tester.widget<Text>(label).style?.color,
            context.tokens.colors.textDisabled,
          );
          final tooltip = find.ancestor(
            of: label,
            matching: find.byType(StarBridgeTooltip),
          );
          expect(
            tester.widget<StarBridgeTooltip>(tooltip).message,
            _relayReason,
          );
          await mouse.moveTo(tester.getCenter(label));
          await tester.pump(const Duration(milliseconds: 450));
          await tester.pumpAndSettle();
          expect(find.text(_relayReason), findsOneWidget);
          await tester.tap(label);
          await tester.pumpAndSettle();
          expect(opened, hasLength(linkedNames.length));
          expect(cardOpens, 2);
        }
        await mouse.removePointer();
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
