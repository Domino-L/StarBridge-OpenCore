import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/local_records_composition.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/localization/journal_strings.dart';
import 'package:starbridge_flutter/app/routing/local_records_entry.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:starbridge_flutter/app/shell/shell_navigation_controller.dart';
import 'package:starbridge_flutter/app/shell/widgets/shell_workspace.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_icon_action.dart';
import 'package:starbridge_flutter/design_system/styles/journal_palette.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/account/account_module.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';
import 'package:starbridge_flutter/features/achievements/achievement_collection_port.dart';
import 'package:starbridge_flutter/features/achievements/achievement_collection_session.dart';
import 'package:starbridge_flutter/features/gameplay_time/gameplay_time_controller.dart';
import 'package:starbridge_flutter/features/gameplay_time/gameplay_time_panel.dart';
import 'package:starbridge_flutter/features/local_records/bridge_local_records.dart';
import 'package:starbridge_flutter/features/local_records/journal/bridge_journal.dart';
import 'package:starbridge_flutter/features/local_records/journal/journal_models.dart';
import 'package:starbridge_flutter/features/local_records/journal/journal_port.dart';
import 'package:starbridge_flutter/features/local_records/journal/view/journal_copy.dart';
import 'package:starbridge_flutter/features/local_records/journal/view/journal_page.dart';
import 'package:starbridge_flutter/features/local_records/journal/view/journal_parts.dart';
import 'package:starbridge_flutter/features/local_records/journal/view/journal_places.dart';
import 'package:starbridge_flutter/features/local_records/local_records_page.dart';
import 'package:starbridge_flutter/features/local_records/local_records_port.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_showcase_frame.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

import '../../gameplay_time/gameplay_time_test.dart' as gameplay;
import '../local_records_test_support.dart';
import 'journal_fixtures.dart';

Finder _key(String key) => find.byKey(Key(key));

void main() {
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);

  for (final width in [720.0, 1160.0]) {
    testWidgets('43 ships and embedded records at $width', (tester) async {
      final records = await _show(tester, _Journal(_busyMonth()), width: width);
      final section = find.byType(JournalShipSection);
      Finder inShips(Finder finder) =>
          find.descendant(of: section, matching: finder);
      final cards = inShips(find.byType(JournalCard));
      final name = find.textContaining(RegExp(r'^飞船\d+$'));
      final shipNames = inShips(name);
      final more = _key('journal-more-ships');
      expect(cards, findsNWidgets(6));
      expect(find.descendant(of: cards, matching: name), findsNWidgets(6));
      final grids = tester.widgetList<JournalGrid>(
        inShips(find.byType(JournalGrid)),
      );
      expect(grids.map((grid) => grid.children.length), [6, 15]);
      expect(shipNames, findsNWidgets(6 + 15));
      expect(inShips(find.text('飞船21')), findsOneWidget);
      expect(inShips(find.text('飞船22')), findsNothing);
      expect(inShips(find.text('飞船43')), findsNothing);
      expect(inShips(find.text('展开其余 22 艘')), findsOneWidget);
      expect(_key('journal-day-bars'), findsOneWidget);
      expect(tester.takeException(), isNull);

      if (width == 720) {
        expect(_key('journal-index'), findsNothing);
      } else {
        final viewport = tester.getRect(_key('journal-scroll'));
        expect(tester.getTopLeft(section).dy, greaterThan(viewport.top));
        await tester.tap(_key('journal-index-ships'));
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(section).dy, closeTo(viewport.top, 1));
        await tester.tap(_key('journal-index-timeline'));
        await tester.pumpAndSettle();
        final timeline = find.widgetWithText(JournalHeading, '时间线');
        // Near the end of the page the scroll stops before the heading is top.
        final position = tester
            .state<ScrollableState>(
              find
                  .descendant(
                    of: _key('journal-scroll'),
                    matching: find.byType(Scrollable),
                  )
                  .first,
            )
            .position;
        final top = tester.getTopLeft(timeline).dy - viewport.top;
        expect(
          top.abs() <= 1 || position.pixels >= position.maxScrollExtent - 1,
          isTrue,
        );
        expect(top, lessThan(viewport.height));
      }

      await tester.ensureVisible(more);
      await tester.pumpAndSettle();
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(more, findsNothing);
      expect(cards, findsNWidgets(6));
      expect(shipNames, findsNWidgets(43));
      for (var i = 1; i <= 43; i++) {
        expect(inShips(find.text('飞船$i')), findsOneWidget);
      }
      expect(_key('local-records-scroll'), findsNothing);
      expect(_key('local-records-embedded'), findsOneWidget);
      expect(find.text('其他记录'), findsOneWidget);
      // The older tools stay folded until asked for.
      expect(find.text('从游戏日志补录'), findsNothing);
      await tester.ensureVisible(_key('journal-other-toggle'));
      await tester.pumpAndSettle();
      await tester.tap(_key('journal-other-toggle'));
      await tester.pumpAndSettle();
      for (final label in [
        '游玩时长',
        '开始日期',
        '结束日期',
        '本月概况',
        '机库变化',
        '不在机库里的船',
        '从游戏日志补录',
      ]) {
        expect(
          find.descendant(
            of: _key('local-records-embedded'),
            matching: find.text(label),
          ),
          findsOneWidget,
        );
      }
      await tester.ensureVisible(find.text('从游戏日志补录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('从游戏日志补录'));
      await tester.pumpAndSettle();
      expect(find.text('已处理 12 / 40 个文件'), findsOneWidget);
      await tester.ensureVisible(find.text('取消补录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消补录'));
      await tester.pumpAndSettle();
      // Status polls while an import runs may sit between the two.
      expect(records.imports.first, LocalRecordsImportAction.start);
      expect(records.imports.last, LocalRecordsImportAction.cancel);
      expect(tester.takeException(), isNull);
    }, variant: windows);
  }

  testWidgets('two days use dated tiles instead of bars', (tester) async {
    await _show(tester, _Journal(_busyMonth(days: 2, ships: 1)));
    final tiles = _key('journal-day-tiles');
    expect(tiles, findsOneWidget);
    for (final day in ['2月1日', '2月2日']) {
      final date = find.descendant(of: tiles, matching: find.text(day));
      expect(date, findsOneWidget);
    }
    expect(_key('journal-day-bars'), findsNothing);
    expect(_key('journal-index'), findsNothing);
  }, variant: windows);

  testWidgets('a day listed only for an award says nothing about ships', (
    tester,
  ) async {
    final month = _busyMonth(days: 2, ships: 1);
    final days = month['days'] as List<LocalRecordsData>;
    days[1] = {
      ...days[1],
      'playSeconds': null,
      'shipIds': <String>[],
      'placeIds': <String>[],
      'achievements': 1,
    };
    await _show(tester, _Journal(month));
    expect(find.text(journalSimplified['journal.day.noShip']!), findsNothing);
  }, variant: windows);

  testWidgets('older records waiting for the game to close are announced', (
    tester,
  ) async {
    await _show(
      tester,
      _Journal({
        ..._busyMonth(days: 2, ships: 1),
        'backfill': 'waitingForGame',
      }),
    );
    expect(_key('journal-backfill-waiting'), findsOneWidget);
    expect(
      find.text(journalSimplified['journal.backfill.waiting']!),
      findsOneWidget,
    );
    await _show(tester, _Journal(_busyMonth(days: 2, ships: 1)));
    expect(_key('journal-backfill-waiting'), findsNothing);
  }, variant: windows);

  testWidgets('empty journal keeps the import tool', (tester) async {
    await _show(
      tester,
      _Journal(monthWire(empty: true)),
      state: LocalRecordsState.empty,
    );
    expect(_key('journal-empty'), findsOneWidget);
    expect(find.text(journalSimplified['journal.empty.body']!), findsOneWidget);
    expect(_key('journal-overview'), findsNothing);
    expect(_key('journal-month-label'), findsNothing);
    expect(find.text('从游戏日志补录'), findsOneWidget);
  }, variant: windows);

  testWidgets('off keeps this PC total above the records prompt', (
    tester,
  ) async {
    final total = ValueNotifier((hours: 1284, account: false));
    addTearDown(total.dispose);
    await _show(
      tester,
      _Journal({'state': 'off'}),
      state: LocalRecordsState.off,
      playtime: total,
    );
    expect(find.text('累计游玩 1,284 小时 · 本机'), findsOneWidget);
    expect(find.text('本机详细记录已关闭'), findsOneWidget);
    expect(find.text('去设置'), findsOneWidget);
    expect(find.text('其他记录'), findsNothing);
    expect(find.text('从游戏日志补录'), findsNothing);
    // Only the prompt card, unfolded.
    expect(find.byType(JournalCard), findsOneWidget);
    expect(_key('journal-other-toggle'), findsNothing);
    expect(_key('journal-month-label'), findsNothing);
    expect(_key('journal-index'), findsNothing);
  }, variant: windows);

  testWidgets(
    'account total stays below the title while awaiting confirmation',
    (tester) async {
      final total = ValueNotifier((hours: 1284, account: true));
      addTearDown(total.dispose);
      await _show(
        tester,
        _Journal({'state': 'confirmationRequired'}),
        state: LocalRecordsState.confirmationRequired,
        playtime: total,
      );
      final line = find.text('累计游玩 1,284 小时 · 账号');
      expect(
        tester.getTopLeft(line).dy,
        greaterThan(tester.getBottomLeft(find.text('航行手记（实验功能）')).dy),
      );
      expect(
        tester.getBottomLeft(line).dy,
        lessThan(tester.getBottomLeft(find.byType(JournalBanner)).dy),
      );
      expect(_key('journal-month-label'), findsNothing);
    },
    variant: windows,
  );

  testWidgets(
    'unknown lifetime total leaves only the title despite month data',
    (tester) async {
      final total = ValueNotifier<({int hours, bool account})?>(null);
      addTearDown(total.dispose);
      await _show(tester, _Journal(monthWire()), playtime: total);
      expect(_key('journal-playtime'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(JournalBanner),
          matching: find.byType(Text),
        ),
        findsOneWidget,
      );
    },
    variant: windows,
  );

  testWidgets('the banner follows the live total without reloading the month', (
    tester,
  ) async {
    final total = ValueNotifier<({int hours, bool account})?>(null);
    addTearDown(total.dispose);
    final journal = _Journal(monthWire());
    await _show(tester, journal, playtime: total);
    total.value = (hours: 0, account: false);
    await tester.pump();
    expect(find.text('累计游玩 0 小时 · 本机'), findsOneWidget);
    total.value = (hours: 1284, account: true);
    await tester.pump();
    expect(find.text('累计游玩 1,284 小时 · 账号'), findsOneWidget);
    expect(find.text('累计游玩 0 小时 · 本机'), findsNothing);
    total.value = null;
    await tester.pump();
    expect(_key('journal-playtime'), findsNothing);
    expect(journal.selected, ['2028-02']);
  }, variant: windows);

  for (final (locale, appearance, account, expected) in [
    (
      const Locale('zh', 'TW'),
      AppearanceMode.light,
      true,
      '累計遊玩 1,284 小時 · 帳號',
    ),
    (
      const Locale('en', 'US'),
      AppearanceMode.dark,
      false,
      '1,284h played · This PC',
    ),
  ]) {
    testWidgets('banner caption on $appearance in $locale', (tester) async {
      final total = ValueNotifier((hours: 1284, account: account));
      addTearDown(total.dispose);
      await tester.pumpWidget(
        recordsApp(
          Builder(
            builder: (context) =>
                JournalBanner(JournalCopy(context), inset: 24, playtime: total),
          ),
          locale: locale,
          appearance: appearance,
        ),
      );
      await tester.pumpAndSettle();
      final caption = tester.widget<Text>(find.text(expected));
      expect(caption.style!.color, JournalPalette.bannerNote);
      expect(caption.maxLines, 1);
    }, variant: windows);
  }

  testWidgets('month arrows stop at first record and current month', (
    tester,
  ) async {
    final port = _Journal(monthWire()..['firstRecordedDate'] = '2028-01-01');
    await _show(tester, port);
    StarBridgeIconAction arrow(String key) => tester.widget(
      find.ancestor(of: _key(key), matching: find.byType(StarBridgeIconAction)),
    );
    expect(find.text('2028 年 2 月'), findsOneWidget);
    expect(arrow('journal-nextMonth').onActivate, isNull);
    expect(arrow('journal-previousMonth').onActivate, isNotNull);
    await tester.tap(_key('journal-previousMonth'));
    await tester.pumpAndSettle();
    expect(find.text('2028 年 1 月'), findsOneWidget);
    expect(arrow('journal-previousMonth').onActivate, isNull);
    expect(arrow('journal-nextMonth').onActivate, isNotNull);
    await tester.tap(_key('journal-nextMonth'));
    await tester.pumpAndSettle();
    expect(find.text('2028 年 2 月'), findsOneWidget);
    expect(arrow('journal-nextMonth').onActivate, isNull);
    expect(port.selected, ['2028-02', '2028-01', '2028-02']);
  }, variant: windows);

  for (final supported in [true, false]) {
    testWidgets('settings opens records with journal support $supported', (
      tester,
    ) async {
      final account = _Account();
      final awards = _Awards();
      final session = AchievementCollectionSession(
        account: account.projection,
        port: awards,
        permanentMilestones: false,
      );
      addTearDown(account.projection.dispose);
      addTearDown(session.dispose);
      if (supported) await session.activate();
      final reads = awards.reads;
      final bridge = _bridge(supported: supported);
      final total = ValueNotifier((hours: 42, account: true));
      addTearDown(total.dispose);
      final records = composeLocalRecords(
        bridge,
        account,
        session,
        playtime: total,
      )!;
      final feature = records.feature;
      expect(feature.route, '/profile/local-records');
      final route = ValueNotifier<String>('/settings');
      addTearDown(route.dispose);
      // Since settings v2 the entry is a row of the 游戏时长 panel in 数据与记录.
      final playtime = gameplay.Harness();
      playtime.controller.value = const GameplayTimeView(consent: 'allowed');
      await tester.pumpWidget(
        recordsApp(
          feature.appScopeBuilder!(
            Actions(
              actions: {
                OpenDestinationIntent: CallbackAction<OpenDestinationIntent>(
                  onInvoke: (intent) => route.value = intent.route,
                ),
              },
              child: ValueListenableBuilder(
                valueListenable: route,
                builder: (_, path, _) => path == feature.route
                    ? ShellWorkspace(
                        selected: feature,
                        interaction: NavigationInteraction.keyboard,
                      )
                    : GameplayTimePanel(
                        controller: playtime.controller,
                        localRecordsBuilder: records.setting,
                      ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('查看我的记录'), findsOneWidget);
      await tester.tap(_key('open-local-records'));
      await tester.pumpAndSettle();
      expect(route.value, localRecordsRoute);
      final page = find.byType(LocalRecordsPage);
      expect(tester.widget<LocalRecordsPage>(page).embedded, supported);
      if (supported) {
        await tester.ensureVisible(_key('journal-other-toggle'));
        await tester.pumpAndSettle();
        await tester.tap(_key('journal-other-toggle'));
        await tester.pumpAndSettle();
      }
      expect(find.text('从游戏日志补录'), findsOneWidget);
      if (supported) {
        final journal = find.byType(JournalPage);
        expect(tester.widget<JournalPage>(journal).key, const ValueKey(3));
        expect(find.text('航行手记（实验功能）'), findsOneWidget);
        expect(find.text('累计游玩 42 小时 · 账号'), findsOneWidget);
        expect(find.text('其他记录'), findsOneWidget);
        expect(_key('local-records-scroll'), findsNothing);
        expect(
          find.ancestor(of: journal, matching: find.byType(Scrollable)),
          findsNothing,
        );
        expect(
          find.ancestor(of: page, matching: find.byType(Scrollable)),
          findsOneWidget,
        );
        expect(find.textContaining('拿到成就“新春快乐”'), findsOneWidget);
        expect(find.textContaining('拿到一个新成就'), findsOneWidget);
        expect(reads, 1);
      } else {
        expect(find.byType(JournalPage), findsNothing);
        expect(_key('journal-playtime'), findsNothing);
        expect(tester.widget<LocalRecordsPage>(page).key, const ValueKey(3));
        expect(find.text('我的记录'), findsOneWidget);
        expect(_key('local-records-scroll'), findsOneWidget);
        expect(find.text('其他记录'), findsNothing);
      }
      expect(awards.reads, reads);
      account.projection.value = account.projection.value.copyWith(
        generation: 4,
      );
      await tester.pumpAndSettle();
      expect(find.text('暂时无法读取本机记录'), findsOneWidget);
      expect(find.byType(JournalPage), findsNothing);
      expect(page, findsNothing);
      expect(awards.reads, reads);
      await tester.pumpWidget(const SizedBox());
      await playtime.close(tester);
    }, variant: windows);
  }

  testWidgets('English dates use the month name once', (tester) async {
    await tester.pumpWidget(
      recordsApp(
        Builder(
          builder: (context) {
            final copy = JournalCopy(context);
            final date = DateTime(2028, 2, 29);
            return Text('${copy.date(date)} · ${copy.yearMonth(date)}');
          },
        ),
        locale: const Locale('en', 'US'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('February 29 · February 2028'), findsOneWidget);
  }, variant: windows);

  test('all journal translations resolve with the same placeholders', () {
    Iterable<String> fields(String value) =>
        RegExp(r'\{[^{}]+\}').allMatches(value).map((m) => m[0]!);
    for (final (locale, values) in [
      (const Locale('zh', 'CN'), journalSimplified),
      (const Locale('zh', 'TW'), journalTraditional),
      (const Locale('en', 'US'), journalEnglish),
    ]) {
      final strings = AppStrings.resolve(locale);
      expect(values.keys, unorderedEquals(journalSimplified.keys));
      for (final entry in values.entries) {
        final key = entry.key;
        expect(strings.text(key), entry.value, reason: '$locale $key');
        expect(
          fields(entry.value),
          unorderedEquals(fields(journalSimplified[key]!)),
          reason: '$locale $key',
        );
        if (locale.languageCode == 'zh') {
          expect(entry.value, isNot(contains('StarBridge')));
        }
      }
      for (final (key, count) in [('months', 12), ('weekdays', 7)]) {
        final parts = strings.text('journal.$key').split('|');
        expect(parts, hasLength(count));
        expect(parts, everyElement(isNotEmpty));
      }
    }
  });
}

Future<FakeRecordsPort> _show(
  WidgetTester tester,
  _Journal journal, {
  double width = 1160,
  JournalPlaytime? playtime,
  LocalRecordsState state = LocalRecordsState.ok,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 700);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final records = FakeRecordsPort()
    ..projection = LocalRecordsSummary(state, summaryWire());
  addTearDown(records.changes.close);
  await tester.pumpWidget(
    recordsApp(
      JournalPage(
        port: journal,
        playtime: playtime,
        now: () => DateTime(2028, 2, 29),
        footer: LocalRecordsPage(
          embedded: true,
          port: records,
          sectionBuilder: ProfileShowcaseBand.new,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return records;
}

final class _Journal implements JournalPort {
  _Journal(this.current);
  final LocalRecordsData current;
  final selected = <String>[];

  @override
  int get generation => 3;
  @override
  Stream<void> get ownerChanges => const Stream.empty();
  @override
  bool get supported => true;

  @override
  Future<JournalResult<JournalMonth>> month({
    DateTime? month,
    JournalRead? read,
  }) async {
    final key = journalMonthKey(month!);
    selected.add(key);
    final wire = key == '2028-02' ? current : monthWire(month: key);
    return JournalMonth.parse(wire);
  }

  @override
  Future<JournalResult<JournalHistory>> history({JournalRead? read}) async =>
      JournalHistory.parse(historyWire(empty: true));
}

LocalRecordsData _busyMonth({int days = 4, int ships = 43}) {
  final wire = monthWire();
  final day = (wire['days'] as List<LocalRecordsData>).single;
  final ship = (wire['ships'] as List<LocalRecordsData>).single;
  final catalog = <String, LocalRecordsData>{
    for (var i = 1; i <= ships; i++)
      'ship_$i': {
        'name': '飞船$i',
        'englishName': 'Ship $i',
        'image': null,
        'thumbnail': null,
      },
  };
  return {
    ...wire,
    'totals': {
      ...wire['totals'] as LocalRecordsData,
      'activeDays': days,
      'playSeconds': days * 900,
    },
    'shipCatalog': catalog,
    'ships': [
      for (final id in catalog.keys) {...ship, 'modelId': id},
    ],
    'days': [
      for (var i = 1; i <= days; i++)
        {
          ...day,
          'date': '2028-02-0$i',
          'shipIds': i == 1 ? catalog.keys.toList() : ['ship_1'],
          'star': null,
          'momentIds': <String>[],
        },
    ],
    'moments': <LocalRecordsData>[],
  };
}

final class _Account extends Fake implements AccountModule {
  @override
  final ValueNotifier<AccountProjection> projection = ValueNotifier(
    const AccountProjection.loading().copyWith(
      sessionState: AccountSessionState.signedIn,
      operation: AccountOperation.none,
      generation: 3,
    ),
  );
}

final class _Awards implements AchievementCollectionPort {
  int reads = 0;

  @override
  Future<AchievementCollection> read({required int generation}) async {
    reads++;
    return AchievementCollection(
      generation: generation,
      status: AchievementCollectionStatus.ready,
      ownedIds: const {'scm-1'},
      catalog: const [
        AchievementDefinition(
          id: 'scm-1',
          source: AchievementSource.scm,
          serverName: '新春快乐',
          scmKey: (group: 'HOLIDAY', title: '新春快乐'),
          nameKey: '',
          conditionKey: '',
          memoryKey: '',
          earnedAsset: '',
          lockedAsset: '',
        ),
      ],
    );
  }
}

LocalRecordsData _awardMonth(String month) {
  final wire = monthWire(month: month);
  final moments = [
    for (final id in ['scm-1', 'scm-2'])
      {
        'id': '$month-01:achievement:$id',
        'date': '$month-01',
        'kind': 'achievement',
        'subjectId': id,
        'value': null,
      },
  ];
  final day = (wire['days'] as List<LocalRecordsData>).single;
  day['star'] = null;
  day['momentIds'] = [for (final moment in moments) moment['id']];
  wire['today'] = '$month-01';
  wire['moments'] = moments;
  return wire;
}

BridgeClientSession _bridge({required bool supported}) {
  final pair = InMemoryBridgeConnection.createPair();
  final session = BridgeClientSession(
    connection: pair.client,
    sessionGeneration: 3,
  );
  session.acceptHostCapabilities([
    BridgeLocalRecords.capability,
    if (supported) ...[
      BridgeJournal.monthCapability,
      BridgeJournal.historyCapability,
    ],
  ]);
  final subscription = pair.host.incoming.listen((request) async {
    if (request.messageType != 'request' || request.name == 'bridge.cancel') {
      return;
    }
    final payload = switch (request.name) {
      'account.getCurrent' => {'schemaVersion': 1, 'state': 'signedIn'},
      'localRecords.settings' => {
        'enabled': true,
        'gameplayConsent': true,
        'noticePending': false,
      },
      'localRecords.summary' => summaryWire(),
      BridgeJournal.monthCapability => _awardMonth(
        request.payload['month'] as String,
      ),
      BridgeJournal.historyCapability => historyWire(empty: true),
      _ => throw StateError('Unexpected request: ${request.name}'),
    };
    await pair.host.send(
      BridgeEnvelope(
        protocolVersion: 1,
        messageType: 'response',
        name: request.name,
        correlationId: request.correlationId,
        sessionGeneration: request.sessionGeneration,
        status: 'ok',
        accountContext: const BridgeAccountContext(
          environment: 'fixture',
          authority: 'fixture',
          subject: 'fixture-owner',
        ),
        payload: payload,
      ),
    );
  });
  addTearDown(() async {
    await subscription.cancel();
    await session.close();
    await pair.host.close();
  });
  return session;
}
