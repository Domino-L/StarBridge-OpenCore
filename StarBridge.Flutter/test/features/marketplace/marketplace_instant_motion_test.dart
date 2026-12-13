import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_change_text.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_motion_collection.dart';

import 'marketplace_listing_copy_test.dart' show localized;

typedef _Row = ({int id, String value, bool pending, int? replaces});
_Row _row(int id, String value, {bool pending = false, int? replaces}) =>
    (id: id, value: value, pending: pending, replaces: replaces);

class _StateProbe extends StatefulWidget {
  const _StateProbe(this.id);
  final int id;
  @override
  State<_StateProbe> createState() => _StateProbeState();
}

class _StateProbeState extends State<_StateProbe> {
  late final int original = widget.id;
  @override
  Widget build(BuildContext context) => Text('${widget.id} from $original');
}

void main() {
  for (final reduce in [false, true]) {
    for (final suite in [InteractionSuite.standard, InteractionSuite.scan]) {
      testWidgets('listing motion respects reduce=$reduce in ${suite.name}', (
        tester,
      ) async {
        final rows = ValueNotifier<List<_Row>>([_row(1, '99')]);
        addTearDown(rows.dispose);
        await tester.pumpWidget(
          localized(
            StarBridgeInteractionConfiguration(
              suite: suite,
              reduceMotion: reduce,
              child: ValueListenableBuilder(
                valueListenable: rows,
                builder: (context, value, _) => MarketMotionCollection<_Row>(
                  rows: value,
                  identity: (row) => row.id,
                  pending: (row) => row.pending,
                  builder: (context, shown, motion) => Column(
                    children: [
                      for (final row in shown)
                        motion.wrap(
                          row,
                          MarketChangeText(row.value, numeric: true),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const Locale('en'),
          ),
        );
        await tester.pumpAndSettle();
        rows.value = [_row(2, 'Draft', pending: true), _row(1, '100')];
        await tester.pump();
        if (reduce) {
          expect(find.text('100'), findsOneWidget);
        } else {
          expect(find.text('100'), findsNothing);
          expect(find.text('9'), findsNWidgets(2));
          expect(find.text('0'), findsNWidgets(2));
        }
        await tester.pumpAndSettle();
        final preview = find.ancestor(
          of: find.text('Draft'),
          matching: find.byType(Opacity),
        );
        expect(
          tester.widget<Opacity>(preview.first).opacity,
          closeTo(.55, .001),
        );

        rows.value = [_row(1, '99')];
        await tester.pump();
        expect(find.text('Draft'), reduce ? findsNothing : findsOneWidget);
        await tester.pumpAndSettle();
        expect(find.text('Draft'), findsNothing);
        expect(find.text('99'), findsOneWidget);
      });
    }
  }

  testWidgets('six changed rows update without outgoing or rolling digits', (
    tester,
  ) async {
    final rows = ValueNotifier<List<_Row>>([
      for (var i = 0; i < 6; i++) _row(i, '999'),
    ]);
    addTearDown(rows.dispose);
    await tester.pumpWidget(
      localized(
        ValueListenableBuilder(
          valueListenable: rows,
          builder: (context, value, _) => MarketMotionCollection<_Row>(
            rows: value,
            identity: (row) => row.id,
            builder: (context, shown, motion) => Column(
              children: [
                for (final row in shown)
                  motion.wrap(row, MarketChangeText(row.value, numeric: true)),
              ],
            ),
          ),
        ),
        const Locale('en'),
      ),
    );
    await tester.pumpAndSettle();
    rows.value = [for (var i = 3; i < 6; i++) _row(i, '1,000')];
    await tester.pump();
    expect(find.text('1,000'), findsNWidgets(3));
    expect(find.text('999'), findsNothing);
  });

  testWidgets('a rollback and unrelated arrival keep their own row state', (tester) async {
    final rows = ValueNotifier([_row(1, 'Draft', pending: true)]);
    addTearDown(rows.dispose);
    await tester.pumpWidget(localized(
      ValueListenableBuilder(
        valueListenable: rows,
        builder: (context, value, _) => MarketMotionCollection<_Row>(
          rows: value,
          identity: (row) => row.id,
          pending: (row) => row.pending,
          replaces: (row) => row.replaces,
          builder: (context, shown, motion) => Column(children: [
            for (final row in shown) motion.wrap(row, _StateProbe(row.id)),
          ]),
        ),
      ),
      const Locale('en'),
    ));
    await tester.pumpAndSettle();
    rows.value = [_row(2, 'Unrelated')];
    await tester.pump();
    expect(find.text('2 from 2'), findsOneWidget);
    expect(find.text('1 from 1'), findsOneWidget);
    await tester.pumpAndSettle();

    rows.value = [_row(3, 'Draft', pending: true)];
    await tester.pumpAndSettle();
    rows.value = [_row(4, 'Published', replaces: 3)];
    await tester.pump();
    expect(find.text('4 from 3'), findsOneWidget);
    expect(find.text('3 from 3'), findsNothing);
    await tester.pumpAndSettle();
  });

  testWidgets('gap movement excludes scrolling since the previous layout', (tester) async {
    final rows = ValueNotifier([for (var i = 0; i < 10; i++) _row(i, 'Row $i')]);
    final scroll = ScrollController();
    addTearDown(rows.dispose);
    addTearDown(scroll.dispose);
    await tester.pumpWidget(localized(
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          height: 180,
          child: ValueListenableBuilder(
            valueListenable: rows,
            builder: (context, value, _) => MarketMotionCollection<_Row>(
              rows: value,
              identity: (row) => row.id,
              builder: (context, shown, motion) => SingleChildScrollView(
                controller: scroll,
                child: Column(children: [
                  for (final row in shown)
                    motion.wrap(row, SizedBox(height: 40, child: Text(row.value))),
                ]),
              ),
            ),
          ),
        ),
      ),
      const Locale('en'),
    ));
    await tester.pumpAndSettle();
    scroll.jumpTo(55);
    await tester.pump();
    final row = find.text('Row 3');
    final resting = tester.getTopLeft(row).dy;
    rows.value = rows.value.skip(1).toList();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    await tester.pump();
    expect(tester.getTopLeft(row).dy, closeTo(resting, 1));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(row).dy, closeTo(resting - 40, 1));
  });

  testWidgets('digits roll in value direction with units leading tens', (tester) async {
    final value = ValueNotifier('12');
    addTearDown(value.dispose);
    await tester.pumpWidget(localized(
      ValueListenableBuilder(
        valueListenable: value,
        builder: (context, shown, _) => MarketChangeText(shown, numeric: true),
      ),
      const Locale('en'),
    ));
    await tester.pumpAndSettle();
    value.value = '34';
    await tester.pump();
    double y(String digit) => tester.getTopLeft(find.text(digit)).dy;
    final units = y('2'), tens = y('1');
    await tester.pump(const Duration(milliseconds: 10));
    expect(y('2'), lessThan(units));
    expect(y('4'), greaterThan(units));
    expect(y('1'), closeTo(tens, .01));
    await tester.pump(const Duration(milliseconds: 25));
    expect(y('1'), lessThan(tens));
    expect(units - y('2'), greaterThan(tens - y('1')));
    await tester.pumpAndSettle();
    expect(find.text('34'), findsOneWidget);

    value.value = '12';
    await tester.pump();
    final decreasing = y('4');
    await tester.pump(const Duration(milliseconds: 10));
    expect(y('4'), greaterThan(decreasing));
    expect(y('2'), lessThan(decreasing));
    await tester.pumpAndSettle();
    expect(find.text('12'), findsOneWidget);
  });
}
