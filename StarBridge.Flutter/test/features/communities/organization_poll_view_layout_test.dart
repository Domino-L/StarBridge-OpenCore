import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/common/organization_activity_layout.dart';
import 'package:starbridge_flutter/features/common/organization_activity_metrics.dart';
import 'package:starbridge_flutter/features/common/organization_holo.dart';
import 'package:starbridge_flutter/features/common/organization_poll.dart';
import 'package:starbridge_flutter/features/common/organization_poll_band_layout.dart';
import 'package:starbridge_flutter/features/common/organization_poll_tiles.dart';
import 'package:starbridge_flutter/features/common/organization_poll_view.dart';
import 'package:starbridge_flutter/features/common/organization_activity_reader.dart';
import 'package:starbridge_flutter/features/common/organization_poll_actions.dart';

import 'package:starbridge_flutter/features/common/organization_activity_page.dart';
import 'package:starbridge_flutter/platform/bridge/activity_protocol.dart';

import '../../_support/official_fleet_motion_helpers.dart' show loadFonts;
import '../../_support/organization_activity_wire.dart';
import '../../_support/organization_poll_fixture.dart';
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

void main() {
  for (final count in [2, 3, 4, 5, 6]) {
    testWidgets(
      'stage splits a 730 pixel region across $count bands on the deck edge',
      (tester) async {
        tester.view.physicalSize = const Size(1600, 1220);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final wire = ActivityWire();
        final reader = OrganizationActivityReader(wire.session, const (
          type: 'COMMUNITY',
          id: 'Example',
        ));
        final actions = PollActions(reader);
        await tester.pumpWidget(
          scopedApp(
            OrganizationActivityLayout(
              title: 'Fixture',
              art: null,
              clearStage: false,
              stageOwnsScroll: true,
              stage: OrganizationPollView(
                poll: samplePoll(count: count, voted: true),
                now: DateTime.now(),
                actions: actions,
              ),
              shelves: const [],
              directory: (_) => const SizedBox(),
            ),
            InteractionSuite.standard,
          ),
        );
        await tester.pumpAndSettle();
        final bands = [
          for (var i = 0; i < count; i++)
            tester.getRect(find.byKey(ValueKey('poll-option:option-$i'))),
        ];
        expect(
          bands.map((band) => band.height),
          everyElement(closeTo(730 / count, .01)),
        );
        expect(bands.map((band) => band.left).toSet(), hasLength(1));
        final stage = find.byKey(ValueKey('poll-stage:$pollId'));
        final clip = find
            .ancestor(of: stage, matching: find.byType(ClipPath))
            .first;
        final clipRect = tester.getRect(clip);
        final path = tester
            .widget<ClipPath>(clip)
            .clipper!
            .getClip(clipRect.size);
        for (final band in bands) {
          final endpoint =
              band.topRight - clipRect.topLeft + const Offset(0, .1);
          expect(path.contains(endpoint - const Offset(1, 0)), isTrue);
          expect(path.contains(endpoint + const Offset(1, 0)), isFalse);
        }
        expect(
          bands.first.top -
              tester.getTopLeft(find.byType(OrganizationActivityLayout)).dy,
          closeTo(320, .5),
        );
        expect(
          bands.first.top - tester.getBottomLeft(find.text('周末打哪个？')).dy,
          // r13 leaves 58.4 preview px below the title line box: 74.7 logical (x1.28).
          inInclusiveRange(70, 80),
        );
        expect(
          tester.getTopLeft(find.text('提前结束')).dy,
          lessThan(bands.first.top),
        );
        expect(
          find.textContaining('9 人已投', findRichText: true),
          findsOneWidget,
        );
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(
          find.byKey(const ValueKey('poll-clear:option-0')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('poll-clear:option-1')), findsNothing);
        await tester.pumpWidget(const SizedBox());
        actions.dispose();
        reader.dispose();
        await tester.runAsync(wire.session.close);
      },
    );
  }

  const disabled = {WidgetState.disabled};
  final leadingButton = find.byKey(const ValueKey('poll-vote:option-0'));

  testWidgets('eligible leader has an enabled solid white vote button', (
    tester,
  ) async {
    await _pumpStage(tester, pollFixture(voted: true));
    final button = tester.widget<FilledButton>(leadingButton);
    final colors = tester.element(leadingButton).tokens.colors;
    expect(button.onPressed, isNotNull);
    expect(button.style!.shape!.resolve({}), isA<OrganizationHoloBorder>());
    expect(button.style!.backgroundColor!.resolve({}), colors.textPrimary);
    expect(button.style!.side!.resolve({}), BorderSide.none);
  });

  testWidgets('already voted keeps a white outline and is disabled', (
    tester,
  ) async {
    await _pumpStage(tester, pollFixture(voted: true, tie: true));
    final finder = find.byKey(const ValueKey('poll-vote:option-1'));
    final button = tester.widget<OutlinedButton>(finder);
    final colors = tester.element(finder).tokens.colors;
    expect(find.widgetWithText(OutlinedButton, '已投'), findsOneWidget);
    expect(button.onPressed, isNull);
    expect(
      button.style!.backgroundColor!.resolve(disabled),
      Colors.transparent,
    );
    expect(
      button.style!.foregroundColor!.resolve(disabled),
      colors.textPrimary,
    );
    expect(
      button.style!.side!.resolve(disabled)!.color,
      colors.textPrimary.withValues(alpha: .58),
    );
  });

  for (final state in ['submitting', 'uncertain', 'without permission']) {
    testWidgets('leading vote uses disabled tokens when $state', (
      tester,
    ) async {
      await _pumpStage(
        tester,
        {...pollFixture(voted: true), 'canVote': state != 'without permission'},
        busy: state == 'submitting',
        error: state == 'uncertain' ? 'ACTIVITY_WRITE_RESULT_UNKNOWN' : null,
      );
      final button = tester.widget<OutlinedButton>(leadingButton);
      final colors = tester.element(leadingButton).tokens.colors;
      expect(button.onPressed, isNull);
      expect(
        button.style!.backgroundColor!.resolve(disabled),
        Colors.transparent,
      );
      expect(
        button.style!.foregroundColor!.resolve(disabled),
        colors.textDisabled,
      );
      expect(
        button.style!.side!.resolve(disabled),
        organizationHoloButton(tester.element(leadingButton)).side!
            .resolve(disabled),
      );
    });
  }

  testWidgets('shorter deck scales the whole band region evenly', (
    tester,
  ) async {
    await _pumpStage(
      tester,
      pollFixture(count: 6, voted: true),
      size: const Size(1400, 590),
    );
    final scrollable = find.descendant(
      of: find.byKey(ValueKey('poll-stage:$pollId')),
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(scrollable).position;
    final heights = <double>[];
    final tops = <double>[];
    for (var i = 0; i < 6; i++) {
      final band = find.byKey(ValueKey('poll-option:option-$i'));
      await tester.scrollUntilVisible(band, 60, scrollable: scrollable);
      // scrollUntilVisible returns before the frame that moves the bands.
      await tester.pump();
      heights.add(tester.getSize(band).height);
      tops.add(tester.getRect(band).top + position.pixels);
    }
    expect(heights, everyElement(closeTo(heights.first, .01)));
    for (var i = 1; i < tops.length; i++) {
      expect(
        tops[i] - tops[i - 1],
        closeTo(heights.first, .5),
        reason: "band $i",
      );
    }
    expect(tops.last + heights.last - tops.first, lessThan(570));
    expect(heights.first, greaterThan(44));
  });

  testWidgets('compact deck keeps end action tappable with long metadata', (
    tester,
  ) async {
    final fixture = pollFixture(voted: true);
    (fixture['options']! as List<Map<String, Object?>>)[1]['label'] =
        '已经选择的很长的活动选项' * 12;
    await _pumpStage(
      tester,
      {...fixture, 'authorDisplayName': '组织投票发起人的长名字' * 12},
      size: const Size(820, 700),
      textScale: 1.4,
    );
    final end = find.byKey(const ValueKey('poll-manage:$activityPollEnd'));
    final delete = find.byKey(
      const ValueKey('poll-manage:$activityPollDelete'),
    );
    final stage = find.byKey(ValueKey('poll-stage:$pollId'));
    final deck = ActivityPollDeck.maybeOf(tester.element(stage))!;
    final origin = tester.getTopLeft(stage);
    for (final action in [end, delete]) {
      final bottomRight = tester.getBottomRight(action) - origin;
      expect(bottomRight.dx, lessThan(deck.edgeAt(bottomRight.dy)));
      expect(action.hitTestable(), findsOneWidget);
    }
    await tester.tap(end);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
  });

  testWidgets(
    'short deck keeps write notices inside the edge and refresh tappable',
    (tester) async {
      const target = (type: 'COMMUNITY', id: 'Example');
      const title = '周末组织活动\n请选择出发时间';
      const messages = {
        'ACTIVITY_BALLOT_REVISION_CONFLICT':
            '这个投票刚被改过，已经换成最新的结果；你刚才的选择没有保存，请再选一次。',
        'ACTIVITY_WRITE_RESULT_UNKNOWN': '不确定有没有保存成功，请刷新确认',
      };
      final wire = ActivityWire()
        ..connectionGeneration = 1
        ..organizations = [
          pollOrganization(target.type, target.id, [
            {...pollFixture(count: 2, voted: true), 'title': title},
          ]),
        ];
      tester.view.physicalSize = const Size(820, 480);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(() => tester.runAsync(wire.session.close));
      await tester.pumpWidget(
        scopedApp(
          Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(1.4)),
              child: OrganizationActivityPage(
                title: 'Fixture',
                session: wire.session,
                target: target,
              ),
            ),
          ),
          InteractionSuite.standard,
        ),
      );
      await tester.pumpAndSettle();
      // The stage poll keeps a GlobalKey across layouts (FIX2), so find it by type.
      final stage = find.byType(OrganizationPollView);
      final deck = ActivityPollDeck.maybeOf(tester.element(stage))!;
      final origin = tester.getTopLeft(stage);
      void expectInside(Offset point) {
        final local = point - origin;
        expect(local.dy, inInclusiveRange(0, deck.height));
        expect(local.dx, lessThan(deck.edgeAt(local.dy)));
      }

      final poll = tester.widget<OrganizationPollView>(stage);
      final notice = find.byKey(const Key('poll-write-notice'));
      final refresh = find.widgetWithText(OutlinedButton, '刷新');
      for (final entry in messages.entries) {
        wire.other = (request) {
          if (request.name == activityPollBallot) {
            wire.reply(request, const {}, error: entry.key);
          }
        };
        final submit = poll.actions!.submit(
          activityPollBallot,
          poll.poll.ballot({'option-0'}),
        );
        await tester.pumpAndSettle();
        expect(await submit, isFalse);
        expect(notice, findsOneWidget);
        expectInside(tester.getBottomRight(notice));
        final message = find.text(entry.value);
        final paragraph = tester.renderObject<RenderParagraph>(message);
        final lines = paragraph.getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: entry.value.length),
        );
        expect(lines, isNotEmpty);
        for (final line in lines) {
          expectInside(paragraph.localToGlobal(line.toRect().bottomRight));
        }
      }

      expectInside(tester.getBottomRight(refresh));
      expect(refresh.hitTestable(), findsOneWidget);
      final readsBeforeRefresh = wire.reads.length;
      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(wire.reads, hasLength(readsBeforeRefresh + 1));
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'shelf shows name, count, voter names and a text action in order',
    (tester) async {
      await tester.pumpWidget(
        scopedApp(
          SingleChildScrollView(
            child: OrganizationPollView(
              poll: samplePoll(count: 6, names: true),
              now: DateTime.now(),
              shelf: true,
            ),
          ),
          InteractionSuite.standard,
        ),
      );
      await tester.pumpAndSettle();
      final card = find.byKey(const ValueKey('poll-option:option-0'));
      Finder inside(Finder matching) =>
          find.descendant(of: card, matching: matching);
      final title = inside(find.text('战术打击群', findRichText: true));
      final count = inside(find.textContaining('票 · 领先', findRichText: true));
      final names = inside(find.byKey(const ValueKey('poll-names:option-0')));
      final vote = inside(find.widgetWithText(TextButton, '投给它'));
      expect(
        tester.getTopLeft(title).dy,
        lessThan(tester.getTopLeft(count).dy),
      );
      expect(
        tester.getTopLeft(count).dy,
        lessThan(tester.getTopLeft(names).dy),
      );
      expect(
        tester.getTopLeft(vote).dx,
        greaterThan(tester.getTopLeft(count).dx),
      );
    },
  );

  testWidgets('narrow shelf shows one leading option and opens the stage', (
    tester,
  ) async {
    var opened = false;
    await tester.pumpWidget(
      scopedApp(
        Align(
          child: SizedBox(
            width: 310,
            child: OrganizationPollView(
              poll: samplePoll(count: 6),
              now: DateTime.now(),
              shelf: true,
              open: () => opened = true,
            ),
          ),
        ),
        InteractionSuite.standard,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('poll-option:option-1')), findsNothing);
    await tester.tap(find.text('还有 5 个选项 · 点开看'));
    expect(opened, isTrue);
  });

  testWidgets(
    'six shelf options use three columns only when the whole grid fits',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final poll = samplePoll(count: 6, names: true);
      var opened = 0;
      for (final (height, shelfWidth, fits) in [
        (1450.0, 750.0, true),
        (760.0, 750.0, false),
        (1450.0, 430.0, false),
      ]) {
        tester.view.physicalSize = Size(1600, height);
        await tester.pumpWidget(
          scopedApp(
            OrganizationActivityLayout(
              title: 'Fixture',
              art: null,
              clearStage: false,
              stage: const SizedBox(),
              shelves: [
                SizedBox(
                  width: shelfWidth,
                  child: OrganizationPollView(
                    poll: poll,
                    now: DateTime.now(),
                    shelf: true,
                    open: () => opened++,
                  ),
                ),
                const SizedBox(),
                const SizedBox(),
              ],
              directory: (_) => const SizedBox(),
            ),
            InteractionSuite.standard,
          ),
        );
        await tester.pumpAndSettle();
        Finder option(int index) =>
            find.byKey(ValueKey('poll-option:option-$index'));
        expect(option(0), findsOneWidget);
        final fallback = find.text('还有 5 个选项 · 点开看');
        if (fits) {
          final tiles = [for (var i = 0; i < 6; i++) tester.getRect(option(i))];
          expect(tiles.map((tile) => tile.top).toSet(), hasLength(2));
          expect(tiles.map((tile) => tile.left).toSet(), hasLength(3));
          expect(
            tiles.take(3).map((tile) => tile.top),
            everyElement(tiles[0].top),
          );
          expect(
            tiles.skip(3).map((tile) => tile.top),
            everyElement(tiles[3].top),
          );
          expect(fallback, findsNothing);
        } else {
          for (var i = 1; i < 6; i++) {
            expect(option(i), findsNothing);
          }
          await tester.ensureVisible(fallback);
          await tester.pumpAndSettle();
          expect(fallback.hitTestable(), findsOneWidget);
          await tester.tap(fallback);
        }
        expect(tester.takeException(), isNull);
      }
      expect(opened, 2);
    },
  );

  testWidgets('tie clears both panes and counts-only has no names', (
    tester,
  ) async {
    await tester.pumpWidget(
      scopedApp(
        SingleChildScrollView(
          child: OrganizationPollView(
            poll: samplePoll(tie: true, voted: true),
            now: DateTime.now(),
          ),
        ),
        InteractionSuite.standard,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('poll-clear:option-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('poll-clear:option-1')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('poll-selected:option-1')),
      findsOneWidget,
    );
    expect(find.textContaining('你投了', findRichText: true), findsWidgets);
    expect(find.byKey(const ValueKey('poll-names:option-0')), findsNothing);
  });

  testWidgets('zero votes never clear a pane and settled vote is read-only', (
    tester,
  ) async {
    await tester.pumpWidget(
      scopedApp(
        SingleChildScrollView(
          child: OrganizationPollView(
            poll: samplePoll(zero: true, closed: true),
            now: DateTime.now(),
            readOnly: true,
          ),
        ),
        InteractionSuite.standard,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('还没有人投'), findsOneWidget);
    expect(find.byKey(const ValueKey('poll-clear:option-0')), findsNothing);
    expect(find.text('投给它'), findsNothing);
    expect(find.text('已结束'), findsNWidgets(2));
  });

  group('760px stage measures the long option and controls together', () {
    setUpAll(loadFonts);
    for (final (bandWidth, stacked) in const [
      (220.0, null),
      (190.0, true),
      (420.0, false),
    ]) {
      testWidgets('band width $bandWidth', (tester) async {
        tester.view.physicalSize = const Size(760, 890);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final fixture = pollFixture(count: 6, names: true);
        final rows = fixture['options']! as List<Map<String, Object?>>;
        final label = '一二三四五六七八九十' * 4;
        rows.first['label'] = label;
        rows.first['voteCount'] = 128;
        final option = OrganizationPoll.fromWire(fixture).options.first;
        const inset = 24.0;
        const fontSize = 24.0;
        const numberSize = 56.0;
        const minNumberSize = 36.0;
        late double minimum;
        await tester.pumpWidget(
          scopedApp(
            Center(
              child: Builder(
                builder: (context) {
                  minimum = pollBandMinHeight(
                    context,
                    options: [option],
                    standing: (_) => '领先',
                    selected: (_) => false,
                    editing: false,
                    names: true,
                    fontSize: fontSize,
                    numberSize: numberSize,
                    minNumberSize: minNumberSize,
                    width:
                        bandWidth -
                        inset -
                        ActivityMetrics.of(context)(ActivityPx.stageRight),
                    contentInset: inset,
                  );
                  return SizedBox(
                    width: bandWidth,
                    height: minimum,
                    child: PollTile(
                      option: option,
                      height: minimum,
                      edgeAt: null,
                      compact: false,
                      halfHeight: false,
                      first: true,
                      contentInset: inset,
                      fontSize: fontSize,
                      numberSize: numberSize,
                      minNumberSize: minNumberSize,
                      standing: '领先',
                      selected: false,
                      uncertain: false,
                      status: '提交中…',
                      onVote: null,
                      editing: null,
                      onEdit: null,
                      names: true,
                      onNames: () {},
                      background: null,
                    ),
                  );
                },
              ),
            ),
            InteractionSuite.standard,
          ),
        );

        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final tile = find.byType(PollTile);
        final title = find.descendant(
          of: tile,
          matching: find.text(label, findRichText: true),
        );
        final count = find.descendant(
          of: tile,
          matching: find.text('128 票 · 领先', findRichText: true),
        );
        final button = find.descendant(
          of: tile,
          matching: find.byKey(ValueKey('poll-vote:${option.id}')),
        );
        for (final control in [title, count, button]) {
          expect(control, findsOneWidget);
        }
        final titleBounds = tester.getRect(title);
        final countBounds = tester.getRect(count);
        final controlsBounds = countBounds.expandToInclude(
          tester.getRect(button),
        );
        if (stacked != null) {
          if (stacked) {
            expect(
              controlsBounds.top,
              greaterThanOrEqualTo(titleBounds.bottom),
            );
          } else {
            expect(countBounds.left, greaterThanOrEqualTo(titleBounds.right));
            expect(controlsBounds.top, lessThan(titleBounds.bottom));
          }
        }
        final content = titleBounds.expandToInclude(controlsBounds);
        final bounds = tester.getRect(tile);
        expect(content.height, lessThanOrEqualTo(minimum));
        expect(content.top, greaterThanOrEqualTo(bounds.top));
        expect(content.bottom, lessThanOrEqualTo(bounds.bottom));
      });
    }
  });
}

Future<void> _pumpStage(
  WidgetTester tester,
  Map<String, Object?> fixture, {
  Size size = const Size(1450, 900),
  double textScale = 1,
  bool busy = false,
  String? error,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final wire = ActivityWire();
  final reader = OrganizationActivityReader(wire.session, const (
    type: 'COMMUNITY',
    id: 'Example',
  ));
  final actions = PollActions(reader)
    ..busy = busy
    ..error = error;
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    actions.dispose();
    reader.dispose();
    await tester.runAsync(wire.session.close);
  });
  await tester.pumpWidget(
    scopedApp(
      Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: OrganizationActivityLayout(
            title: 'Fixture',
            art: null,
            clearStage: false,
            stageOwnsScroll: true,
            stage: OrganizationPollView(
              poll: OrganizationPoll.fromWire(fixture),
              now: DateTime.now(),
              actions: actions,
            ),
            shelves: const [],
            directory: (_) => const SizedBox(),
          ),
        ),
      ),
      InteractionSuite.standard,
    ),
  );
  await tester.pumpAndSettle();
}
