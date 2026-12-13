import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/organization_activity_strings_en.dart';
import 'package:starbridge_flutter/app/localization/organization_activity_strings_zh_cn.dart';
import 'package:starbridge_flutter/app/localization/organization_activity_strings_zh_tw.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/common/organization_activity_copy.dart';
import 'package:starbridge_flutter/features/common/organization_activity_page.dart';
import 'package:starbridge_flutter/features/common/organization_activity_person.dart';
import 'package:starbridge_flutter/features/common/organization_activity_reader.dart';
import 'package:starbridge_flutter/features/common/organization_activity_source.dart';
import 'package:starbridge_flutter/features/common/organization_activity_strings.dart';
import 'package:starbridge_flutter/features/common/organization_event_compose_fields.dart';
import 'package:starbridge_flutter/features/common/organization_poll.dart';
import 'package:starbridge_flutter/features/common/organization_poll_actions.dart';
import 'package:starbridge_flutter/features/common/organization_poll_compose.dart';
import 'package:starbridge_flutter/features/communities/community_announcements_copy.dart';
import 'package:starbridge_flutter/shared/date_field.dart';

import '../../_support/official_fleet_motion_helpers.dart' as test_app show app;
import '../../_support/organization_activity_wire.dart';
import '../../_support/organization_event_fixture.dart';
import '../../_support/organization_poll_fixture.dart';
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;

const _commonFiles = [
  'organization_activity_time.dart',
  'organization_activity_person.dart',
  'organization_announcement_related_days.dart',
  'organization_announcement_related_days_field.dart',
  'organization_event.dart',
  'organization_event_calendar.dart',
  'organization_event_compose.dart',
  'organization_event_compose_fields.dart',
  'organization_event_form_fields.dart',
  'organization_event_history.dart',
  'organization_event_history_rows.dart',
  'organization_event_preview.dart',
  'organization_event_reminder.dart',
  'organization_event_shelf.dart',
  'organization_event_view.dart',
  'organization_poll_compose.dart',
  'organization_poll_compose_rows.dart',
  'organization_poll_view.dart',
  'organization_poll_actions.dart',
  'organization_poll_band_layout.dart',
  'organization_poll_history.dart',
  'organization_poll_feedback.dart',
  'organization_poll_tiles.dart',
  'organization_poll_compose_pickers.dart',
  'organization_poll_tile_details.dart',
  'organization_poll.dart',
  'organization_activity_all_events.dart',
  'organization_activity_page.dart',
  'organization_activity_directory.dart',
  'organization_activity_read_notice.dart',
  'organization_activity_layout.dart',
];

final _placeholder = RegExp(r'\{([a-zA-Z][a-zA-Z0-9]*)\}');
final _han = RegExp(r'\p{Script=Han}', unicode: true);
const _pollTrackGroups = {'类型', '怎么选', '结果显示', '截止'};

Set<String> _arguments(String template) =>
    _placeholder.allMatches(template).map((match) => match[1]!).toSet();

// Match quoted tokens before comments so // and /* inside strings are kept.
final _stringOrComment = RegExp(
  r"'{3}[\s\S]*?'{3}|"
  r'"{3}[\s\S]*?"{3}|'
  r"'(?:\\.|[^'\\\r\n])*'|"
  r'"(?:\\.|[^"\\\r\n])*"|'
  r'//[^\r\n]*|/\*[\s\S]*?\*/',
);

String _withoutComments(String source) =>
    source.replaceAllMapped(_stringOrComment, (match) {
      final token = match[0]!;
      return token.startsWith('/')
          ? token.replaceAll(RegExp(r'[^\r\n]'), ' ')
          : token;
    });

void main() {
  const simplified = Locale('zh', 'CN');
  const traditional = Locale('zh', 'TW');
  const hant = Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant');
  const english = Locale('en');

  testWidgets('wire member placeholders stay plain even with a profile ref', (
    tester,
  ) async {
    final poll = OrganizationPoll.fromWire({
      ...pollFixture(),
      'authorDisplayName': activityWireMemberPlaceholder,
      'authorRef': 'a' * 64,
    }, profileSourceRef: 'officialFleet:7');
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            for (final source in [
              OrganizationActivitySource.native,
              OrganizationActivitySource.relay,
            ]) {
              final span = localizedActivityPerson(
                context,
                'activity.poll.authorLine',
                poll.authorName,
                reference: poll.authorRef,
                sourceRef: poll.profileSourceRef,
                activitySource: source,
                style: const TextStyle(),
              );
              expect(span, isA<TextSpan>());
              expect((span as TextSpan).children, isNull);
              expect(span.toPlainText(), ' · By Member · ');
            }
            return const SizedBox.shrink();
          },
        ),
      ),
    );
  });

  test('all three activity tables have matching keys and placeholders', () {
    const cn = simplifiedOrganizationActivityStrings;
    const tw = traditionalOrganizationActivityStrings;
    const en = englishOrganizationActivityStrings;
    expect(tw.keys.toSet(), cn.keys.toSet());
    expect(en.keys.toSet(), cn.keys.toSet());
    final simplifiedOnly = RegExp(r'[这说时发设报删选请后还没开关么个们结门读认项务场动]');
    for (final key in cn.keys) {
      final values = [cn[key]!, tw[key]!, en[key]!];
      for (final value in values) {
        expect(value.trim(), isNotEmpty, reason: key);
        expect(_arguments(value), _arguments(values.first), reason: key);
      }
      expect(simplifiedOnly.hasMatch(tw[key]!), isFalse, reason: key);
      expect(_han.hasMatch(en[key]!), isFalse, reason: key);
    }
  });

  test('activity and announcement tuples have three nonempty translations', () {
    for (final table in [
      organizationActivityCopy,
      communityAnnouncementsCopy,
    ]) {
      for (final MapEntry(key: key, value: (cn, tw, en)) in table.entries) {
        for (final value in [cn, tw, en]) {
          expect(value.trim(), isNotEmpty, reason: key);
        }
      }
    }
  });

  test('localized activity source has no remaining Chinese literals', () {
    for (final path in [
      for (final name in _commonFiles) 'lib/features/common/$name',
      'lib/features/communities/community_activity_permissions_editor.dart',
    ]) {
      final lines = _withoutComments(File(path).readAsStringSync()).split('\n');
      final matches = [
        for (final (index, line) in lines.indexed)
          if (_han.hasMatch(line) &&
              !(path.endsWith('/organization_poll_compose.dart') &&
                  _pollTrackGroups.any((group) => line.trim() == "'$group',")))
            '${index + 1}: ${line.trim()}',
      ];
      expect(matches, isEmpty, reason: path);
    }
  });

  test('activity strings resolve locale, placeholders and vote plurals', () {
    for (final (locale, create, member) in [
      (simplified, '发起投票', '成员'),
      (traditional, '發起投票', '成員'),
      (hant, '發起投票', '成員'),
      (english, 'Start a poll', 'Member'),
      (null, '发起投票', '成员'),
    ]) {
      expect(activityString(locale, 'activity.poll.create'), create);
      expect(activityString(locale, 'activity.common.member'), member);
      expect(pollDisplayName('  ', locale), member);
      expect(pollDisplayName('成员', locale), member);
      expect(pollDisplayName(' 成员 ', locale), ' 成员 ');
    }
    expect(
      activityString(english, 'activity.poll.votes', {'count': 1}),
      '1 vote',
    );
    expect(
      activityString(english, 'activity.poll.votes', {'count': 2}),
      '2 votes',
    );
    expect(
      activityString(english, 'activity.poll.votes', {'count': 0}),
      '0 votes',
    );
    expect(
      activityString(hant, 'activity.event.heading', {
        'author': 'A',
        'count': 1,
      }),
      '日程 · A 發起 · 本週 1 場',
    );
    final option = PollOption.fromWire({
      'optionId': 'slot',
      'voteCount': 2,
      'voterDisplayNames': [null, '成员'],
    });
    expect(
      eventComposePollLabel(option, names: true, locale: english),
      contains('Member, Member'),
    );
    expect(
      eventComposePollLabel(option, names: true, locale: hant),
      contains('成員、成員'),
    );
  });

  testWidgets('poll tracks and validation survive a locale change', (
    tester,
  ) async {
    final wire = ActivityWire();
    final reader =
        OrganizationActivityReader(wire.session, (
            type: 'COMMUNITY',
            id: 'Example',
          ))
          ..status = OrganizationActivityStatus.ready
          ..canCreatePoll = true;
    final actions = PollActions(reader);
    size(tester, const Size(1600, 1000));
    Widget app(Locale locale) => scopedApp(
      Builder(
        builder: (context) => Localizations.override(
          context: context,
          locale: locale,
          child: OrganizationPollCompose(
            organization: 'Example',
            actions: actions,
          ),
        ),
      ),
      InteractionSuite.standard,
    );

    try {
      await tester.pumpWidget(app(simplified));
      await tester.pumpAndSettle();
      final keys = [
        for (final group in _pollTrackGroups) ...[
          ValueKey('poll-compose-track-$group'),
          for (final option in group == '截止' ? [0, 1, 2, 3, 4] : [false, true])
            ValueKey('poll-compose-$group-$option'),
        ],
      ];
      final elements = [
        for (final key in keys) tester.element(find.byKey(key)),
      ];
      expect(tester.state<FormState>(find.byType(Form)).validate(), isFalse);
      await tester.pumpAndSettle();
      const titleError = 'activity.compose.titleRequired';
      expect(find.text(activityString(simplified, titleError)), findsOneWidget);

      await tester.pumpWidget(app(english));
      await tester.pumpAndSettle();
      for (final (index, key) in keys.indexed) {
        expect(tester.element(find.byKey(key)), same(elements[index]));
      }
      expect(
        find.text(activityString(english, 'activity.poll.type')),
        findsOneWidget,
      );
      expect(find.text(activityString(english, titleError)), findsOneWidget);
      expect(find.text(activityString(simplified, titleError)), findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      actions.dispose();
      reader.dispose();
      await tester.runAsync(wire.session.close);
    }
  });

  testWidgets('English date range uses the singular for one day', (
    tester,
  ) async {
    final day = DateTime(2030, 1, 2);
    await tester.pumpWidget(
      test_app.app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showStarBridgeDateRangePicker(
              context,
              first: day,
              last: DateTime(2030, 1, 3),
              maxDays: 2,
              initial: DateTimeRange(start: day, end: day),
            ),
            child: const Text('Open'),
          ),
        ),
        suite: InteractionSuite.standard,
        locale: english,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final status = find.byKey(const Key('date-picker-status'));
    expect(tester.widget<Text>(status).data, endsWith(' · 1 day'));
    await tester.tap(find.byKey(const Key('date-picker-day:2030-1-2')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('date-picker-day:2030-1-3')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(status).data, endsWith(' · 2 days'));
  });

  testWidgets(
    'English and Traditional Chinese activity cards open without overflow',
    (tester) async {
      size(tester, const Size(1600, 1000));
      const eventTitle = 'Event card';
      const pollTitle = 'Poll card';
      for (final (locale, eventText, pollText) in [
        (english, 'Schedule · By Member', 'By Member'),
        (traditional, '日程 · 成員 發起', '成員 發起'),
      ]) {
        final wire = ActivityWire(eventCapability: true)
          ..organizations = [
            eventOrganization(
              events: [
                {...eventFixture(title: eventTitle), 'authorDisplayName': '成员'},
              ],
              polls: [
                {
                  ...pollFixture(
                    // A voted poll stays in the shelf while the event opens first.
                    voted: true,
                    closesAt: eventNow.add(const Duration(hours: 3)),
                  ),
                  'title': pollTitle,
                  'authorDisplayName': '成员',
                },
              ],
            ),
          ];
        try {
          await tester.pumpWidget(
            scopedApp(
              Builder(
                builder: (context) => Localizations.override(
                  context: context,
                  locale: locale,
                  child: OrganizationActivityPage(
                    title: 'Example',
                    session: wire.session,
                    target: (type: 'COMMUNITY', id: 'Example'),
                  ),
                ),
              ),
              InteractionSuite.standard,
            ),
          );
          // Allow localization, the activity read and deck transitions to render.
          Future<void> settle() async {
            for (var i = 0; i < 10; i++) {
              await tester.pump(const Duration(milliseconds: 50));
            }
          }

          await settle();
          for (final (shelf, title, stage, localizedText) in [
            ('poll-shelf:$pollId', pollTitle, 'poll-stage:$pollId', pollText),
            (
              'activity-event-shelf',
              eventTitle,
              'event-stage:$eventId',
              eventText,
            ),
          ]) {
            final card = find.byKey(ValueKey(stage));
            expect(card, findsNothing);
            final entry = find.descendant(
              of: find.byKey(ValueKey(shelf)),
              matching: find.text(title),
            );
            expect(entry.hitTestable(), findsOneWidget);
            await tester.tap(entry);
            await settle();
            expect(card, findsOneWidget);
            expect(
              find.descendant(
                of: card,
                matching: find.textContaining(
                  localizedText,
                  findRichText: true,
                ),
              ),
              findsOneWidget,
            );
            expect(tester.takeException(), isNull);
          }
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(wire.session.close);
        }
      }
    },
  );
}
