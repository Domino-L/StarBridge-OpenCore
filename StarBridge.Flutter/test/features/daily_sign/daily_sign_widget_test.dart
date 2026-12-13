import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/styles/daily_sign_palette.dart';
import 'package:starbridge_flutter/features/daily_sign/daily_sign_controller.dart';
import 'package:starbridge_flutter/features/daily_sign/daily_sign_home.dart';
import 'package:starbridge_flutter/features/daily_sign/daily_sign_slip.dart';
import 'package:starbridge_flutter/features/daily_sign/daily_sign_wordbook.dart';
import 'package:starbridge_flutter/features/home/home_shelf_data.dart';

import 'daily_sign_fakes.dart';

const tileKey = Key('daily-sign-fixture');

Widget signFixture(
  DailySignHome home,
  Size size, {
  Locale locale = const Locale('en'),
  bool still = false,
  Widget Function(Widget)? carrier,
}) {
  final content = Material(
    child: HomeShelfMotion(
      still: still,
      child: Center(
        child: RepaintBoundary(
          key: tileKey,
          // Home draws the card over a dark scene; match it so light copy reads in captures.
          child: ColoredBox(
            color: const Color(0xFF1C232B),
            child: SizedBox.fromSize(
              size: size,
              child: ValueListenableBuilder(
                valueListenable: home,
                builder: (context, entry, _) {
                  if (entry == null) return const SizedBox.shrink();
                  return InkWell(
                    onTap: entry.card.onOpen,
                    child: entry.card.builder(context),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    ),
  );
  return carrier?.call(content) ??
      MaterialApp(
        locale: locale,
        supportedLocales: const [
          Locale('en'),
          Locale('zh', 'CN'),
          Locale('zh', 'TW'),
        ],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: content,
      );
}

void main() {
  testWithSignWords('full sign displays fields and opens a tagged room', (
    tester,
  ) async {
    final harness = DailySignHarness((request) => fakeReply(sign: fakeSign()));
    await tester.pumpWidget(signFixture(harness.home, const Size(420, 252)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('View full sign ›'));
    await tester.pumpAndSettle();
    expect(
      harness.seen
          .where((frame) => frame.name == 'dailySign.detail')
          .single
          .payload,
      {'schemaVersion': 1, 'signId': 'synthetic-sign'},
    );
    expect(find.text('Full sign'), findsOneWidget);
    expect(find.text('09:00 – 10:00'), findsOneWidget);
    expect(find.text('Today’s ride'), findsOneWidget);
    expect(find.text('100i'), findsOneWidget);
    expect(find.text('42'), findsOneWidget);
    expect(find.text('Do'), findsOneWidget);
    expect(find.text('Avoid'), findsOneWidget);
    expect(find.text('Nickname'), findsOneWidget);
    expect(find.text('Lucky items'), findsOneWidget);
    final display = harness.controller.presentation(2)!;
    expect(find.text(display.description!), findsOneWidget);
    expect(find.text(display.vehicleLine!), findsOneWidget);
    await tester.tap(find.text('Party rooms ›'));
    await tester.pumpAndSettle();
    expect(harness.openedRooms, ['pve_bounty']);
    await tester.runAsync(harness.close);
  });

  for (final blank in [true, false]) {
    testWithSignWords('full sign with blank=$blank and no room tag', (tester) async {
      final harness = DailySignHarness(
        (_) => fakeReply(
          sign: fakeSign(fortune: blank ? 'blank' : 'blessing', withTag: false),
        ),
      );
      await tester.pumpWidget(signFixture(harness.home, const Size(420, 252)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('View full sign ›'));
      await tester.pumpAndSettle();
      expect(find.text('Party rooms ›'), findsNothing);
      expect(find.text('Lucky hour'), blank ? findsNothing : findsOneWidget);
      expect(find.text('Lucky number'), blank ? findsNothing : findsOneWidget);
      expect(find.text('Do'), blank ? findsNothing : findsOneWidget);
      expect(find.text('Anything'), blank ? findsOneWidget : findsNothing);
      if (blank) {
        for (final slip in tester.widgetList<DailySignSlip>(
          find.byType(DailySignSlip),
        )) {
          expect(slip.fortune, isNull);
          expect(slip.edge, 1);
        }
      }
      await tester.runAsync(harness.close);
    });
  }

  testWithSignWords(
    'rarity odds use bridge values and dismiss from button or outside',
    (tester) async {
      final harness = DailySignHarness(
        (request) => request.name == 'dailySign.probabilities'
            ? fakeOdds()
            : fakeReply(),
      );
      await tester.pumpWidget(signFixture(harness.home, const Size(420, 300)));
      await tester.pumpAndSettle();
      for (final dismissFromOutside in [false, true]) {
        await tester.tap(find.text('Rarity odds ›'));
        await tester.pumpAndSettle();
        expect(find.text('Daily sign odds'), findsOneWidget);
        expect(find.text('40%'), findsOneWidget);
        expect(find.text('60%'), findsOneWidget);
        expect(find.text('50%'), findsNWidgets(2));
        if (dismissFromOutside) {
          await tester.tapAt(const Offset(3, 3));
        } else {
          await tester.tap(find.text('Got it'));
        }
        await tester.pumpAndSettle();
        expect(find.text('Daily sign odds'), findsNothing);
      }
      expect(
        harness.seen.where((frame) => frame.name == 'dailySign.probabilities'),
        hasLength(2),
      );
      await tester.runAsync(harness.close);
    },
  );

  testWithSignWords('normal reveal holds drawn false until the engraving finishes', (
    tester,
  ) async {
    final harness = DailySignHarness(
      (request) => request.name == 'dailySign.draw'
          ? fakeReply(sign: fakeSign())
          : fakeReply(),
    );
    await tester.pumpWidget(signFixture(harness.home, const Size(420, 300)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Draw a sign'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 3700));
    expect(harness.controller.phase, DailySignPhase.revealing);
    expect(harness.home.value?.drawn, isFalse);
    await tester.pumpAndSettle();
    expect(harness.home.value?.drawn, isTrue);
    await tester.runAsync(harness.close);
  });

  testWithSignWords(
    'home still scope skips animation with the same committed reply',
    (tester) async {
      final harness = DailySignHarness(
        (request) => request.name == 'dailySign.draw'
            ? fakeReply(sign: fakeSign(performance: 'disconnect-30000'))
            : fakeReply(),
      );
      await tester.pumpWidget(
        signFixture(harness.home, const Size(420, 300), still: true),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Draw a sign'));
      await tester.pump();
      expect(harness.controller.phase, DailySignPhase.shown);
      expect(harness.controller.motion, isNull);
      expect(harness.home.value?.drawn, isTrue);
      await tester.runAsync(harness.close);
    },
  );

  testWithSignWords('without the restricted ship table the full sign stays generic', (
    tester,
  ) async {
    final harness = DailySignHarness(
      (request) => fakeReply(sign: fakeSign()),
      withShips: false,
    );
    try {
      await tester.pumpWidget(signFixture(harness.home, const Size(420, 252)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('View full sign ›'));
      await tester.pumpAndSettle();
      expect(find.text('Full sign'), findsOneWidget);
      expect(find.text('Today’s ride'), findsNothing);
      expect(find.text('100i'), findsNothing);
      expect(find.text('Unavailable'), findsNothing);
      expect(harness.controller.presentation(2)!.vehicleLine, isNull);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(harness.close);
    }
  });

  for (final vehicle in [
    {'state': 'SELECTED', 'shipKey': 'catalog-unknown'},
    {'state': 'PENDING_LOCAL'},
  ]) {
    testWithSignWords('missing ride $vehicle stays out of card and dialog', (
      tester,
    ) async {
      final harness = DailySignHarness(
        (_) => fakeReply(sign: {...fakeSign(), 'vehicle': vehicle}),
      );
      try {
        await tester.pumpWidget(
          signFixture(harness.home, const Size(420, 252)),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Today’s ride'), findsNothing);
        expect(find.textContaining('Unavailable'), findsNothing);
        await tester.tap(find.text('View full sign ›'));
        await tester.pumpAndSettle();
        expect(find.text('Full sign'), findsOneWidget);
        expect(find.textContaining('Today’s ride'), findsNothing);
        expect(find.textContaining('Unavailable'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(harness.close);
      }
    });
  }

  testWithSignWords(
    'spaced lucky item names wrap as whole pieces in card and dialog',
    (tester) async {
      final sign = fakeSign();
      final harness = DailySignHarness(
        (_) => fakeReply(
          sign: {
            ...sign,
            'outcome': {
              ...sign['outcome']! as Map<String, Object?>,
              'itemKeys': ['item.food.002', 'item.food.003'],
            },
          },
        ),
      );
      // Each name stays on one line; the second one starts a new line.
      void checkNames(Finder scope) {
        final line = dailySignItemLine(['Fizzz Cola', 'Flood Energy']);
        final paragraph = tester.renderObject<RenderParagraph>(
          find.descendant(
            of: scope,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is RichText &&
                  widget.text.toPlainText().contains(line),
            ),
          ),
        );
        final plain = paragraph.text.toPlainText();
        double top(String name) {
          // The name as the line holds it: its part between the separators.
          final held = line.split(' · ')[name == 'Fizzz Cola' ? 0 : 1];
          final start = plain.indexOf(held);
          final tops = paragraph
              .getBoxesForSelection(
                TextSelection(
                  baseOffset: start,
                  extentOffset: start + held.length,
                ),
              )
              .map((box) => box.top.round())
              .toSet();
          expect(tops, hasLength(1), reason: name);
          return tops.single.toDouble();
        }

        expect(top('Flood Energy'), greaterThan(top('Fizzz Cola')));
      }

      try {
        await tester.binding.setSurfaceSize(const Size(620, 900));
        await tester.pumpWidget(
          signFixture(harness.home, const Size(420, 300)),
        );
        await tester.pumpAndSettle();
        checkNames(find.byKey(tileKey));
        await tester.tap(find.text('View full sign ›'));
        await tester.pumpAndSettle();
        checkNames(find.byType(Dialog));
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(harness.close);
        await tester.binding.setSurfaceSize(null);
      }
    },
  );

  // D515: the home card also shows today's ride, lucky hour and number.
  testWithSignWords('the drawn card shows the ride, lucky hour and number', (
    tester,
  ) async {
    final harness = DailySignHarness((request) => fakeReply(sign: fakeSign()));
    try {
      await tester.pumpWidget(signFixture(harness.home, const Size(420, 252)));
      await tester.pumpAndSettle();
      expect(find.text('Today’s ride  100i'), findsOneWidget);
      final hour = find.text('Lucky hour  09:00 – 10:00');
      final number = find.text('Lucky number  42');
      expect(hour, findsOneWidget);
      expect(number, findsOneWidget);
      // 12-03: the number is never split from its label. Each item stays on one
      // line; the number item sits beside the hour or moves down whole.
      expect(tester.getSize(number).height, tester.getSize(hour).height);
      final besideHour =
          tester.getTopLeft(number).dy == tester.getTopLeft(hour).dy;
      final belowHour =
          tester.getTopLeft(number).dx == tester.getTopLeft(hour).dx &&
          tester.getTopLeft(number).dy > tester.getTopLeft(hour).dy;
      expect(besideHour || belowHour, isTrue);
      // 12-03: labels use the nickname label's muted colour; values do not.
      for (final label in [
        'Lucky items',
        'Today’s ride',
        'Lucky hour',
        'Lucky number',
      ]) {
        final line = find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              (widget.textSpan?.toPlainText().startsWith('$label  ') ?? false),
        );
        final spans = (tester.widget<Text>(line).textSpan! as TextSpan)
            .children!
            .cast<TextSpan>();
        expect(spans.first.style?.color, DailySignPalette.muted, reason: label);
        expect(spans.last.style?.color, isNull, reason: label);
      }
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(harness.close);
    }
  });

  testWithSignWords('without a ride or hour those lines stay out', (tester) async {
    final sign = fakeSign(withHour: false);
    final harness = DailySignHarness(
      (request) => fakeReply(
        sign: {
          ...sign,
          'vehicle': {'state': 'PENDING_LOCAL'},
          'outcome': {
            ...sign['outcome']! as Map<String, Object?>,
            'luckyNumber': null,
          },
        },
      ),
    );
    try {
      await tester.pumpWidget(signFixture(harness.home, const Size(420, 252)));
      await tester.pumpAndSettle();
      expect(find.textContaining('Today’s ride'), findsNothing);
      expect(find.textContaining('Lucky hour'), findsNothing);
      expect(find.textContaining('Lucky number'), findsNothing);
      expect(find.text('View full sign ›'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(harness.close);
    }
  });
}
