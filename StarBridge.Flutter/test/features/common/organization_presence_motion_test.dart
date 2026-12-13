import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/common/organization_member_board.dart';
import 'package:starbridge_flutter/features/common/organization_presence_flash.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

// 0.7.4 TODO 42 (StarBridge-DesignPreviews/OrgPresenceMotion/说明.md, user
// 11-20 "可以"): member rows light only on a real change of the visible
// state; first entry, page/filter/search, visible refresh and batches land
// directly; reduced motion and the standard suite never move.

OrganizationMemberEntry _row(
  String reference,
  OrganizationMemberPresence presence, {
  String server = 'EU',
  String location = 'Area18',
}) => OrganizationMemberEntry(
  reference: reference,
  identity: Text(reference),
  role: 'Member',
  presence: presence,
  runtime: MemberRuntimeCells(
    server: MemberRuntimeCell.value(server),
    ship: MemberRuntimeCell.value('Cutlass'),
    location: MemberRuntimeCell.value(location),
  ),
);

final _search = TextEditingController();

Widget _board(
  List<OrganizationMemberEntry> rows, {
  int page = 1,
  bool refreshing = false,
  bool? visibleRefresh,
  bool unkeyedRows = false,
}) => Scaffold(
  body: SingleChildScrollView(
    child: SizedBox(
      width: 1200,
      child: OrganizationMemberBoard(
        rows: rows,
        searchController: _search,
        onSearch: (_) {},
        namespace: 'motion',
        roleLabel: 'Role',
        columns: const OrganizationMemberColumns.all(),
        pagination: OrganizationMemberPagination(page: page),
        refreshing: refreshing,
        visibleRefresh: visibleRefresh,
        // A custom row without a key, as a future page might write it.
        rowBuilder: unkeyedRows
            ? (entry, columns, role, actions) => OrganizationMemberRow(
                entry: entry,
                columns: columns,
                roleLabel: role,
                showActions: actions,
              )
            : null,
      ),
    ),
  ),
);

Widget _hideable(Widget board, {required bool ticking}) =>
    TickerMode(enabled: ticking, child: board);

bool _anyLit(WidgetTester tester) => tester
    .stateList(find.byType(OrganizationPresenceFlash))
    .any((state) => (state as dynamic).lit as bool);

Finder _rolling(String reference) => find.descendant(
  of: find.byKey(ValueKey('member-row-$reference')),
  matching: find.byType(FractionalTranslation),
);

Future<void> _pump(
  WidgetTester tester,
  Widget board, {
  InteractionSuite suite = InteractionSuite.rail,
  bool reduce = false,
}) async {
  tester.view.physicalSize = const Size(1400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(scopedApp(board, suite, reduce: reduce));
}

Finder _flash(String reference) => find.descendant(
  of: find.byKey(ValueKey('member-row-$reference')),
  matching: find.byType(OrganizationPresenceFlash),
);

bool _lit(WidgetTester tester, String reference) =>
    (tester.state(_flash(reference)) as dynamic).lit as bool;

void main() {
  final calm = [
    _row('a', OrganizationMemberPresence.online),
    _row('b', OrganizationMemberPresence.offline),
    _row('c', OrganizationMemberPresence.away),
    _row('d', OrganizationMemberPresence.inGame),
  ];

  testWidgets('first entry shows values without any light', (tester) async {
    await _pump(tester, _board(calm));
    await tester.pump();
    for (final r in ['a', 'b', 'c', 'd']) {
      expect(_lit(tester, r), isFalse, reason: r);
    }
  });

  for (final suite in [
    InteractionSuite.rail,
    InteractionSuite.scan,
    InteractionSuite.glow,
  ]) {
    testWidgets('$suite: one real change lights only that row, in the new '
        'state colour, and the row never moves or resizes', (tester) async {
      await _pump(tester, _board(calm), suite: suite);
      await tester.pumpAndSettle();
      final before = tester.getRect(find.byKey(const ValueKey('member-row-a')));
      final next = [...calm]
        ..[0] = _row('a', OrganizationMemberPresence.inGame);
      await _pump(tester, _board(next), suite: suite);
      await tester.pump(const Duration(milliseconds: 100));
      expect(_lit(tester, 'a'), isTrue);
      for (final r in ['b', 'c', 'd']) {
        expect(_lit(tester, r), isFalse, reason: r);
      }
      final context = tester.element(_flash('a'));
      expect(
        tester.widget<OrganizationPresenceFlash>(_flash('a')).color,
        context.tokens.colors.success,
      );
      expect(
        tester.getRect(find.byKey(const ValueKey('member-row-a'))),
        before,
      );
      await tester.pumpAndSettle();
      expect(_lit(tester, 'a'), isFalse, reason: 'the light ends');
    });
  }

  testWidgets('a background sync without a change lights nothing', (
    tester,
  ) async {
    await _pump(tester, _board(calm));
    await tester.pumpAndSettle();
    await _pump(tester, _board([...calm]));
    await tester.pump(const Duration(milliseconds: 50));
    for (final r in ['a', 'b', 'c', 'd']) {
      expect(_lit(tester, r), isFalse, reason: r);
    }
  });

  testWidgets('a change in the server cell of a player in game lights it', (
    tester,
  ) async {
    await _pump(tester, _board(calm));
    await tester.pumpAndSettle();
    final next = [...calm]
      ..[3] = _row('d', OrganizationMemberPresence.inGame, server: 'US');
    await _pump(tester, _board(next));
    await tester.pump(const Duration(milliseconds: 50));
    expect(_lit(tester, 'd'), isTrue);
  });

  testWidgets('more than three changed rows land without row light', (
    tester,
  ) async {
    await _pump(tester, _board(calm));
    await tester.pumpAndSettle();
    final next = [
      _row('a', OrganizationMemberPresence.offline),
      _row('b', OrganizationMemberPresence.online),
      _row('c', OrganizationMemberPresence.inGame),
      _row('d', OrganizationMemberPresence.away),
    ];
    await _pump(tester, _board(next));
    await tester.pump(const Duration(milliseconds: 50));
    for (final r in ['a', 'b', 'c', 'd']) {
      expect(_lit(tester, r), isFalse, reason: r);
    }
  });

  testWidgets('another page shows values directly', (tester) async {
    await _pump(tester, _board(calm));
    await tester.pumpAndSettle();
    final next = [...calm]..[0] = _row('a', OrganizationMemberPresence.inGame);
    await _pump(tester, _board(next, page: 2));
    await tester.pump(const Duration(milliseconds: 50));
    expect(_lit(tester, 'a'), isFalse);
  });

  testWidgets('values arriving with a visible refresh land without light; a '
      'background read that only sets refreshing still lights', (tester) async {
    await _pump(tester, _board(calm, refreshing: true, visibleRefresh: true));
    await tester.pumpAndSettle();
    var next = [...calm]..[0] = _row('a', OrganizationMemberPresence.inGame);
    await _pump(tester, _board(next));
    await tester.pump(const Duration(milliseconds: 50));
    expect(_lit(tester, 'a'), isFalse, reason: 'visible refresh');
    await tester.pumpAndSettle();
    await _pump(tester, _board(next, refreshing: true, visibleRefresh: false));
    await tester.pump();
    next = [...next]..[1] = _row('b', OrganizationMemberPresence.online);
    await _pump(tester, _board(next));
    await tester.pump(const Duration(milliseconds: 50));
    expect(_lit(tester, 'b'), isTrue, reason: 'background read');
  });

  testWidgets('invisible and offline look exactly the same', (tester) async {
    Future<Color> offlineColour(OrganizationMemberPresence leaving) async {
      await _pump(tester, _board(calm));
      await tester.pumpAndSettle();
      final next = [...calm]..[0] = _row('a', leaving);
      await _pump(tester, _board(next));
      await tester.pump(const Duration(milliseconds: 50));
      expect(_lit(tester, 'a'), isTrue);
      final colour = tester
          .widget<OrganizationPresenceFlash>(_flash('a'))
          .color;
      await tester.pumpWidget(const SizedBox());
      return colour;
    }

    // Invisibility arrives as offline or unknown; both look offline.
    final offline = await offlineColour(OrganizationMemberPresence.offline);
    final unknown = await offlineColour(OrganizationMemberPresence.unknown);
    expect(unknown, offline);
  });

  for (final (suite, reduce) in [
    (InteractionSuite.standard, false),
    (InteractionSuite.rail, true),
  ]) {
    testWidgets('$suite reduce=$reduce: values swap with no light', (
      tester,
    ) async {
      await _pump(tester, _board(calm), suite: suite, reduce: reduce);
      await tester.pumpAndSettle();
      final next = [...calm]
        ..[0] = _row('a', OrganizationMemberPresence.inGame);
      await _pump(tester, _board(next), suite: suite, reduce: reduce);
      await tester.pump(const Duration(milliseconds: 50));
      expect(_lit(tester, 'a'), isFalse);
    });
  }

  // R1 P1-1: a row state reused for another member never replays.
  testWidgets('a custom row without a key, only reordered after its light, '
      'does not light again', (tester) async {
    final start = [
      _row('a', OrganizationMemberPresence.online),
      _row('b', OrganizationMemberPresence.offline),
    ];
    await _pump(tester, _board(start, unkeyedRows: true));
    await tester.pumpAndSettle();
    final changed = [_row('a', OrganizationMemberPresence.inGame), start[1]];
    await _pump(tester, _board(changed, unkeyedRows: true));
    await tester.pump(const Duration(milliseconds: 50));
    expect(_anyLit(tester), isTrue);
    await tester.pumpAndSettle();
    expect(_anyLit(tester), isFalse);
    await _pump(tester, _board(changed.reversed.toList(), unkeyedRows: true));
    await tester.pump(const Duration(milliseconds: 50));
    expect(_anyLit(tester), isFalse, reason: 'reorder only');
  });

  // R1 P1-2: the whole visible refresh lands statically and ends any light.
  testWidgets('changes during a visible refresh land without light and end '
      'a light still playing; so does its end', (tester) async {
    await _pump(tester, _board(calm));
    await tester.pumpAndSettle();
    var next = [...calm]..[0] = _row('a', OrganizationMemberPresence.inGame);
    await _pump(tester, _board(next));
    await tester.pump(const Duration(milliseconds: 100));
    expect(_lit(tester, 'a'), isTrue);
    next = [...next]..[1] = _row('b', OrganizationMemberPresence.online);
    await _pump(tester, _board(next, refreshing: true));
    await tester.pump(const Duration(milliseconds: 16));
    expect(_lit(tester, 'a'), isFalse, reason: 'cleared');
    expect(_lit(tester, 'b'), isFalse, reason: 'during refresh');
    next = [...next]..[2] = _row('c', OrganizationMemberPresence.online);
    await _pump(tester, _board(next));
    await tester.pump(const Duration(milliseconds: 16));
    expect(_anyLit(tester), isFalse, reason: 'refresh end');
    expect(_rolling('c'), findsNothing);
  });

  testWidgets('more than three changes end a light still playing', (
    tester,
  ) async {
    await _pump(tester, _board(calm));
    await tester.pumpAndSettle();
    final one = [...calm]..[0] = _row('a', OrganizationMemberPresence.inGame);
    await _pump(tester, _board(one));
    await tester.pump(const Duration(milliseconds: 100));
    expect(_lit(tester, 'a'), isTrue);
    final four = [
      _row('a', OrganizationMemberPresence.offline),
      _row('b', OrganizationMemberPresence.online),
      _row('c', OrganizationMemberPresence.inGame),
      _row('d', OrganizationMemberPresence.away),
    ];
    await _pump(tester, _board(four));
    await tester.pump(const Duration(milliseconds: 16));
    expect(_anyLit(tester), isFalse);
    expect(_rolling('a'), findsNothing);
  });

  // R1 P1-3: hidden or reduced mid-light shows only the latest values.
  testWidgets('a page hidden mid-light shows only the latest values when it '
      'comes back', (tester) async {
    await _pump(tester, _hideable(_board(calm), ticking: true));
    await tester.pumpAndSettle();
    final next = [...calm]..[0] = _row('a', OrganizationMemberPresence.inGame);
    await _pump(tester, _hideable(_board(next), ticking: true));
    await tester.pump(const Duration(milliseconds: 60));
    expect(_lit(tester, 'a'), isTrue);
    expect(_rolling('a'), findsWidgets);
    await _pump(tester, _hideable(_board(next), ticking: false));
    await tester.pump();
    await _pump(tester, _hideable(_board(next), ticking: true));
    await tester.pump();
    expect(_lit(tester, 'a'), isFalse);
    expect(_rolling('a'), findsNothing);
    await tester.pump(const Duration(milliseconds: 300));
    expect(_lit(tester, 'a'), isFalse);
  });

  testWidgets('reduced motion switched on mid-light ends it at once', (
    tester,
  ) async {
    await _pump(tester, _board(calm));
    await tester.pumpAndSettle();
    final next = [...calm]..[0] = _row('a', OrganizationMemberPresence.inGame);
    await _pump(tester, _board(next));
    await tester.pump(const Duration(milliseconds: 60));
    expect(_lit(tester, 'a'), isTrue);
    await _pump(tester, _board(next), reduce: true);
    await tester.pump();
    expect(_lit(tester, 'a'), isFalse);
    expect(_rolling('a'), findsNothing);
  });

  // R1 P1-4: one copy of the latest value for screen readers on every frame.
  testWidgets('rail roll keeps exactly one latest value in semantics', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, _board(calm));
    await tester.pumpAndSettle();
    final next = [...calm]
      ..[3] = _row('d', OrganizationMemberPresence.inGame, server: 'US');
    await _pump(tester, _board(next));
    await tester.pump();
    expect(_rolling('d'), findsWidgets, reason: 'rolling');
    // The semantics tree actually published to screen readers (after
    // clipping), not the render objects' own configuration (R2 P1-1).
    final us = find.semantics.byLabel(RegExp(r'\bUS\b'));
    final eu = find.semantics.byLabel(RegExp(r'\bEU\b'));
    expect(us, findsOne, reason: 'first frame');
    expect(eu, findsNothing);
    await tester.pump(const Duration(milliseconds: 120));
    expect(us, findsOne, reason: 'mid roll');
    expect(eu, findsNothing);
    await tester.pumpAndSettle();
    expect(us, findsOne, reason: 'end');
    semantics.dispose();
  });

  // R2 P1-3: a longer new value that wraps makes the row taller because of
  // the data itself; the roll adds no movement of its own, so every frame
  // matches the standard suite, which swaps values with no motion.
  testWidgets('rail row height and the next row match the standard suite on '
      'every frame when a longer value wraps', (tester) async {
    const long =
        'Port Tressler orbital station above microTech, Stanton system, '
        'docking ring hangar 04, far side of the habitation deck';
    final next = [...calm]
      ..[0] = _row('a', OrganizationMemberPresence.inGame, location: long);
    Future<List<Rect>> rects() async => [
      tester.getRect(find.byKey(const ValueKey('member-row-a'))),
      tester.getRect(find.byKey(const ValueKey('member-row-b'))),
    ];
    Future<List<List<Rect>>> frames(InteractionSuite suite) async {
      await _pump(tester, _board(calm), suite: suite);
      await tester.pumpAndSettle();
      final out = [await rects()];
      await _pump(tester, _board(next), suite: suite);
      await tester.pump();
      out.add(await rects());
      await tester.pump(const Duration(milliseconds: 120));
      out.add(await rects());
      await tester.pumpAndSettle();
      out.add(await rects());
      await tester.pumpWidget(const SizedBox());
      // Measured from where the list started before the change: the suites
      // style the board's toolbar differently, so the whole list may sit a
      // few pixels apart before anything changes.
      final origin = Offset(0, -out.first.first.top);
      return [
        for (final frame in out) [for (final r in frame) r.shift(origin)],
      ];
    }

    final standard = await frames(InteractionSuite.standard);
    final rail = await frames(InteractionSuite.rail);
    expect(
      standard[1][0].height,
      greaterThan(standard[0][0].height),
      reason: 'the long value really wraps',
    );
    expect(rail, standard);
  });

  // R2 P1-2: cell texts arrive translated; a language switch alone is not a
  // change of the member's state.
  testWidgets('switching the language with unchanged member data lights '
      'nothing; a real change afterwards still lights', (tester) async {
    Widget localized(Locale locale, {String region = 'eu'}) => Builder(
      builder: (outer) => Localizations.override(
        context: outer,
        locale: locale,
        child: Builder(
          builder: (inner) {
            final zh = Localizations.localeOf(inner).languageCode == 'zh';
            final server = switch (region) {
              'eu' => zh ? '欧服' : 'Europe',
              _ => zh ? '美服' : 'America',
            };
            return _board([
              ...calm.take(3),
              _row('d', OrganizationMemberPresence.inGame, server: server),
            ]);
          },
        ),
      ),
    );
    await _pump(tester, localized(const Locale('en', 'US')));
    await tester.pumpAndSettle();
    expect(find.text('Europe'), findsOneWidget);
    await _pump(tester, localized(const Locale('zh', 'CN')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('欧服'), findsOneWidget, reason: 'language switched');
    expect(_anyLit(tester), isFalse);
    expect(_rolling('d'), findsNothing);
    await tester.pumpAndSettle();
    await _pump(tester, localized(const Locale('zh', 'CN'), region: 'us'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(_lit(tester, 'd'), isTrue, reason: 'real change');
    await tester.pumpAndSettle();
  });

  group('counter mark overlay', () {
    Widget counter(int value, {required bool overlay}) => Scaffold(
      body: Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SuiteCounter(
              value: value,
              coalesceDataUpdates: true,
              markerOverlay: overlay,
            ),
            const Text('online', key: ValueKey('label')),
          ],
        ),
      ),
    );

    testWidgets('scan ▲ is overlaid: the label next to it never moves', (
      tester,
    ) async {
      await tester.pumpWidget(
        scopedApp(counter(12, overlay: true), InteractionSuite.scan),
      );
      await tester.pumpAndSettle();
      final before = tester.getRect(find.byKey(const ValueKey('label')));
      await tester.pumpWidget(
        scopedApp(counter(13, overlay: true), InteractionSuite.scan),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('suite-counter-mark')), findsOneWidget);
      expect(tester.getRect(find.byKey(const ValueKey('label'))), before);
      await tester.pumpAndSettle();
    });

    testWidgets('without the option the original inline mark is unchanged', (
      tester,
    ) async {
      await tester.pumpWidget(
        scopedApp(counter(12, overlay: false), InteractionSuite.scan),
      );
      await tester.pumpAndSettle();
      await tester.pumpWidget(
        scopedApp(counter(13, overlay: false), InteractionSuite.scan),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('suite-counter-mark')), findsNothing);
      expect(find.byIcon(Icons.arrow_drop_up), findsOneWidget);
      await tester.pumpAndSettle();
    });
  });
}
