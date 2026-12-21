import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/common/organization_poll.dart';
import 'package:starbridge_flutter/features/common/organization_poll_view.dart';
import 'package:starbridge_flutter/features/common/organization_activity_reader.dart';
import 'package:starbridge_flutter/features/common/organization_poll_actions.dart';
import 'package:starbridge_flutter/features/common/organization_poll_history.dart';
import 'package:starbridge_flutter/features/common/organization_activity_page.dart';
import 'package:starbridge_flutter/platform/bridge/activity_protocol.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';

import '../../_support/organization_activity_wire.dart';
import '../../_support/organization_poll_fixture.dart';
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

void main() {
  testWidgets('stage and shelf use local deadline labels', (tester) async {
    final now = DateTime(2030, 1, 7, 12, 4);
    for (final (minutes, label) in [
      (30, '还剩 30 分钟'),
      (180, '今天 15:04 截止'),
      (1620, '明天 15:04 截止'),
      (3060, '周三 15:04 截止'),
    ]) {
      final poll = OrganizationPoll.fromWire(
        pollFixture(closesAt: now.add(Duration(minutes: minutes))),
      );
      for (final shelf in [false, true]) {
        await tester.pumpWidget(
          scopedApp(
            SingleChildScrollView(
              child: OrganizationPollView(poll: poll, now: now, shelf: shelf),
            ),
            InteractionSuite.standard,
          ),
        );
        await tester.pumpAndSettle();
        final deadline = find.textContaining(label);
        expect(deadline, findsOneWidget);
        final colors = tester.element(deadline).tokens.colors;
        final text = tester.widget<Text>(deadline).textSpan! as TextSpan;
        final spans = text.children!.whereType<TextSpan>();
        final closing = spans.singleWhere((part) => part.text == label);
        expect(
          closing.style!.color,
          minutes < 60 ? colors.warning : colors.textSecondary,
        );
      }
    }
  });

  final viewerOffset = DateTime(2030, 1, 9).timeZoneOffset;
  final authorOffset = viewerOffset == const Duration(hours: 14)
      ? const Duration(hours: -10)
      : const Duration(hours: 14);
  for (final (name, now, closes, expected, warning, sourceOffset) in [
    (
      'at exactly 60 minutes',
      DateTime(2030, 1, 9, 12, 4),
      DateTime(2030, 1, 9, 13, 4),
      '今天 13:04 截止',
      false,
      null,
    ),
    (
      'less than an hour across local midnight',
      DateTime(2030, 1, 9, 23, 40),
      DateTime(2030, 1, 10, 0, 10),
      '还剩 30 分钟',
      true,
      null,
    ),
    (
      'from local Sunday to Monday',
      DateTime(2030, 1, 6, 22, 30),
      DateTime(2030, 1, 7, 0, 30),
      '明天 00:30 截止',
      false,
      null,
    ),
    (
      'with different viewer and author UTC offsets',
      DateTime(2030, 1, 9, 23, 30),
      DateTime(2030, 1, 10, 2, 30),
      '明天 02:30 截止',
      false,
      authorOffset,
    ),
  ]) {
    testWidgets('stage and shelf show the deadline $name', (tester) async {
      final fixture = pollFixture(
        closesAt: closes,
        schedule: sourceOffset != null,
      );
      if (sourceOffset != null) {
        final authorWallClock = closes
            .toUtc()
            .add(sourceOffset)
            .toIso8601String()
            .replaceFirst('Z', '');
        fixture['closesAt'] = '$authorWallClock${pollOffset(sourceOffset)}';
        for (final option
            in fixture['options']! as List<Map<String, Object?>>) {
          option['timeZone'] = pollOffset(sourceOffset);
        }
      }
      final poll = OrganizationPoll.fromWire(fixture);
      expect(poll.closesAt, closes.toUtc());
      for (final shelf in [false, true]) {
        await tester.pumpWidget(
          scopedApp(
            SingleChildScrollView(
              child: OrganizationPollView(poll: poll, now: now, shelf: shelf),
            ),
            InteractionSuite.standard,
          ),
        );
        await tester.pumpAndSettle();
        final deadline = find.textContaining(expected);
        expect(deadline, findsOneWidget);
        final colors = tester.element(deadline).tokens.colors;
        final text = tester.widget<Text>(deadline).textSpan! as TextSpan;
        final closing = text.children!.whereType<TextSpan>().singleWhere(
          (part) => part.text == expected,
        );
        expect(
          closing.style!.color,
          warning ? colors.warning : colors.textSecondary,
        );
      }
    });
  }

  testWidgets(
    'queued ballot readback keeps manual retry disabled until its own reply',
    (tester) async {
      const target = (type: 'COMMUNITY', id: 'Example');
      final wire = ActivityWire()
        ..connectionGeneration = 1
        ..organizations = [
          pollOrganization(target.type, target.id, [pollFixture()]),
        ];
      wire.other = (request) {
        if (request.name == activityPollBallot) {
          wire.reply(request, {
            'operationId': 'readback-fixture',
          }, error: 'ACTIVITY_WRITE_RESULT_UNKNOWN');
        }
      };
      tester.view.physicalSize = const Size(1450, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        scopedApp(
          OrganizationActivityPage(
            title: 'Fixture',
            session: wire.session,
            target: target,
          ),
          InteractionSuite.standard,
        ),
      );
      await tester.pumpAndSettle();
      wire.hold = true;
      wire.event(activityInvalidatedEvent, scopeRef: wire.scope);
      await tester.pump();
      final background = wire.reads.last;
      await tester.tap(find.byKey(const ValueKey('poll-vote:option-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(OutlinedButton, '刷新'));
      await tester.pumpAndSettle();
      final retry = find.widgetWithText(OutlinedButton, '重试上次提交');
      expect(wire.reads.last, same(background));
      expect(retry, findsNothing);
      wire.finish(background);
      await tester.pump();
      expect(wire.reads.last, isNot(same(background)));
      expect(retry, findsNothing);
      wire.finish(wire.reads.last);
      await tester.pumpAndSettle();
      expect(tester.widget<OutlinedButton>(retry).onPressed, isNotNull);
      expect(
        wire.requests.where((request) => request.name == activityPollBallot),
        hasLength(1),
      );
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(wire.session.close);
    },
  );

  testWidgets('stale-scope ballot readback needs a fresh check before retry', (
    tester,
  ) async {
    const target = (type: 'COMMUNITY', id: 'Example');
    const operation = 'stale-scope-readback-fixture';
    final wire = ActivityWire()
      ..connectionGeneration = 1
      ..organizations = [
        pollOrganization(target.type, target.id, [pollFixture()]),
      ];
    wire.other = (request) {
      if (request.name == activityPollBallot) {
        wire.reply(request, {
          'operationId': operation,
        }, error: 'ACTIVITY_WRITE_RESULT_UNKNOWN');
      }
    };
    tester.view.physicalSize = const Size(1450, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      scopedApp(
        OrganizationActivityPage(
          title: 'Fixture',
          session: wire.session,
          target: target,
        ),
        InteractionSuite.standard,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('poll-vote:option-0')));
    await tester.pumpAndSettle();

    final refresh = find.widgetWithText(OutlinedButton, '刷新');
    final retry = find.widgetWithText(OutlinedButton, '重试上次提交');
    wire.hold = true;
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    final oldRead = wire.reads.last;
    wire.finish(oldRead, error: 'activities.staleScope');
    await tester.pumpAndSettle();
    final recoveredRead = wire.reads.last;
    expect(
      recoveredRead.payload['scopeRef'],
      isNot(oldRead.payload['scopeRef']),
    );
    wire.finish(recoveredRead);
    await tester.pumpAndSettle();
    expect(retry, findsNothing);

    await tester.tap(refresh);
    await tester.pumpAndSettle();
    final check = wire.reads.last;
    expect(check, isNot(same(recoveredRead)));
    expect(check.payload['scopeRef'], recoveredRead.payload['scopeRef']);
    expect(retry, findsNothing);
    wire.finish(check);
    await tester.pumpAndSettle();
    expect(tester.widget<OutlinedButton>(retry).onPressed, isNotNull);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    final ballots = wire.requests.where(
      (request) => request.name == activityPollBallot,
    );
    expect(ballots, hasLength(2));
    expect(ballots.last.payload['operationId'], operation);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(wire.session.close);
  });

  testWidgets(
    'closed history allows only authorized deletion and shows incomplete names',
    (tester) async {
      const target = (type: 'COMMUNITY', id: 'Example');
      final fixture = pollFixture(closed: true, names: true);
      (fixture['options'] as List<Map<String, Object?>>)
              .first['voterAccountsComplete'] =
          false;
      final other = {
        ...fixture,
        'pollId': 'uneditable',
        'title': 'Historical fixture',
        'canDelete': false,
      };
      final wire = ActivityWire()
        ..organizations = [
          pollOrganization(target.type, target.id, [fixture, other]),
        ];
      final reader = OrganizationActivityReader(wire.session, target)
        ..setActive(true);
      final actions = PollActions(reader);
      await tester.pumpWidget(
        scopedApp(
          OrganizationPollHistory(reader: reader, actions: actions),
          InteractionSuite.standard,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Historical fixture'));
      await tester.pumpAndSettle();
      expect(find.text('删除'), findsNothing);
      await tester.tap(find.text('返回列表'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(fixture['title'] as String));
      await tester.pumpAndSettle();
      expect(find.textContaining('还在读取…'), findsOneWidget);
      expect(find.textContaining('等 5 人'), findsOneWidget);
      expect(find.text('投给它'), findsNothing);
      expect(find.text('提前结束'), findsNothing);
      final delete = find.widgetWithText(OutlinedButton, '删除');
      expect(delete, findsOneWidget);
      expect(
        tester.getTopLeft(delete).dy,
        lessThan(
          tester
              .getTopLeft(find.byKey(const ValueKey('poll-option:option-0')))
              .dy,
        ),
      );
      wire.other = (request) {
        if (request.name == activityPollDelete) {
          wire.organizations = [
            pollOrganization(target.type, target.id, [other]),
          ];
          wire.reply(request, {
            'activities': {
              'complete': true,
              'organizations': wire.organizations,
            },
          });
        }
      };
      await tester.ensureVisible(delete);
      await tester.tap(delete);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(OutlinedButton, '删除投票').last);
      await tester.pumpAndSettle();
      expect(
        wire.requests.where((request) => request.name == activityPollDelete),
        hasLength(1),
      );
      expect(find.text(fixture['title'] as String), findsNothing);
      await tester.pumpWidget(const SizedBox());
      actions.dispose();
      reader.dispose();
      await tester.runAsync(wire.session.close);
    },
  );
  for (final multiple in [false, true]) {
    testWidgets(
      '${multiple ? 'multiple edit' : 'single replacement'} submits only the selected ballot',
      (tester) async {
        const target = (type: 'COMMUNITY', id: 'Example');
        final wire = ActivityWire()
          ..organizations = [
            pollOrganization(target.type, target.id, [
              pollFixture(voted: true, multiple: multiple),
            ]),
          ];
        BridgeEnvelope? pending;
        wire.other = (request) {
          if (request.name == activityPollBallot) pending = request;
        };
        tester.view.physicalSize = const Size(1450, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          scopedApp(
            OrganizationActivityPage(
              title: 'Fixture',
              session: wire.session,
              target: target,
            ),
            InteractionSuite.standard,
          ),
        );
        await tester.pumpAndSettle();
        if (multiple) {
          await tester.tap(find.text('改选'));
          await tester.pumpAndSettle();
          await tester.tap(find.byType(Checkbox).first);
          await tester.pumpAndSettle();
          await tester.tap(find.text('确定'));
        } else {
          await tester.tap(find.byKey(const ValueKey('poll-vote:option-0')));
        }
        await tester.pumpAndSettle();
        expect(pending?.payload['command'], {
          'pollId': pollId,
          'expectedBallotRevision': 1,
          'optionIds': [if (multiple) 'option-1', 'option-0'],
        });
        if (multiple) {
          expect(
            tester
                .widget<TextButton>(find.widgetWithText(TextButton, '确定'))
                .onPressed,
            isNull,
          );
        } else {
          expect(find.text('提交中…'), findsWidgets);
        }
        wire.reply(pending!, {
          'receipt': {},
          'activities': {
            'complete': true,
            'organizations': [
              pollOrganization(target.type, target.id, [
                {
                  ...pollFixture(voted: true, multiple: multiple),
                  'ballotRevision': 2,
                  'viewerOptionIds': ['option-0', if (multiple) 'option-1'],
                },
              ]),
            ],
          },
        });
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('poll-selected:option-0')),
          findsOneWidget,
        );
        expect(
          wire.requests.where((request) => request.name == activityPollBallot),
          hasLength(1),
        );
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() => wire.session.close());
      },
    );
  }
}
