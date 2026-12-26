import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/icons/icon_semantic.dart';
import 'package:starbridge_flutter/design_system/icons/starbridge_icon.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/achievements/squad_leaderboard.dart';
import 'package:starbridge_flutter/features/achievements/swift_leaderboard.dart';
import 'package:starbridge_flutter/features/achievements/swift_leaderboard_page.dart';
import 'package:starbridge_flutter/shared/embedded_avatar.dart';

import '../../_support/restricted_files.dart';

const _samplePath =
    '../shared/test-fixtures/squad-leaderboard-sample.json';

Map<String, dynamic> squadSample() => jsonDecode(
  File(_samplePath).readAsStringSync(),
) as Map<String, dynamic>;

class SquadTestPort implements SwiftLeaderboardPort {
  final data = squadSample();
  bool supported = true, fail = false, joined = true;
  int reads = 0;
  final writes = <bool>[];
  @override
  Future<Map<String, Object?>> call(
    String action, {
    bool? optIn,
    bool claimPrompt = false,
  }) async {
    if (action == 'squad.read') {
      reads++;
      if (fail) throw StateError('offline');
      return {
        'schemaVersion': 1,
        'supported': supported,
        if (supported) 'squad': data,
      };
    }
    if (action == 'read') {
      return {
        'supported': true,
        'board': {
          'schemaVersion': 1,
          'computedAt': data['computedAt'],
          'entries': [],
          'me': {'rank': null, 'bestMs': null, 'optedIn': joined},
        },
      };
    }
    if (action == 'consent.write') {
      writes.add(optIn!);
      joined = optIn;
      data['me'] = {'rank': null, 'bestMs': null, 'optedIn': joined};
    } else if (action != 'consent.read') {
      throw StateError('unexpected operation');
    }
    return {
      'supported': true,
      'consent': {
        'schemaVersion': 1,
        'state': joined ? 'opted-in' : 'withdrawn',
        'optedIn': joined,
        'decidedAt': data['computedAt'],
      },
    };
  }
}

Widget squadApp(
  SwiftLeaderboardController c, {
  Locale locale = const Locale('zh', 'CN'),
  double scale = 1,
  AppearanceMode mode = AppearanceMode.dark,
}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  locale: locale,
  supportedLocales: AppStrings.supportedLocales,
  localizationsDelegates: const [
    AppStringsDelegate(),
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  theme: buildStarBridgeTheme(FutureRestraintStyle.resolve(mode), locale),
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: child!,
  ),
  home: Scaffold(body: SwiftLeaderboardPage(controller: c)),
);

Future<void> _show(
  WidgetTester t,
  SquadTestPort port, {
  Locale locale = const Locale('zh', 'CN'),
  bool narrow = false,
  AppearanceMode mode = AppearanceMode.dark,
  SwiftLeaderboardController? other,
}) async {
  t.view.physicalSize = narrow ? const Size(320, 1000) : const Size(1440, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  final controller = SwiftLeaderboardController(port, others: [?other]);

  await t.pumpWidget(
    squadApp(controller, locale: locale, scale: narrow ? 2 : 1, mode: mode),
  );
  await t.pumpAndSettle();
  expect(port.reads, 0);
  await t.tap(find.text(AppStrings.resolve(locale).text('leaderboard.squad')));
  await t.pumpAndSettle();
  expect(port.reads, 1);
}

Finder _icon(StarBridgeIconSemantic semantic) => find.byWidgetPredicate(
  (w) => w is StarBridgeIcon && w.semantic == semantic,
);

void _panelTest(String name, WidgetTesterCallback run) {
  testWidgets(name, (tester) async {
    try {
      await run(tester);
    } finally {
      final pages = tester
          .widgetList<SwiftLeaderboardPage>(find.byType(SwiftLeaderboardPage))
          .toList();
      await tester.pumpWidget(const SizedBox.shrink());
      for (final page in pages) {
        page.controller.dispose();
      }
    }
  });
}

void main() {
  const samplesTest = 'squad leaderboard samples';
  final skip = restrictedFileSkip(samplesTest, 'sample', _samplePath);
  if (skip != null) {
    test(samplesTest, () {}, skip: skip);
    return;
  }
  test('shared fixture and hidden unclaimed members', () {
    final raw = squadSample();
    final board = SquadBoard.parse(raw);
    expect(board.entries.map((e) => e.rank), [1, 2, 3]);
    expect(board.entries.first.members.first.role, 'leader');
    expect(board.entries.last.moreMembers, 1);
    expect(board.entries[1].members.last.left, isTrue);
    expect(board.rank, 1);
    expect(board.bestMs, 510000);
    raw['entries'][2]['hasUnclaimed'] = true;
    expect(SquadBoard.parse(raw).entries.last.hasUnclaimed, isTrue);
  });

  final invalid = <String, void Function(dynamic)>{
    'schema': (j) => j['schemaVersion'] = 2,
    'fractional version': (j) => j['schemaVersion'] = 1.0,
    'future': (j) => j['computedAt'] = '2999-12-01T00:00:00Z',
    'non UTC': (j) => j['computedAt'] = '2026-11-01T00:00:00+01:00',
    'invalid date': (j) => j['entries'][1]['achievedOn'] = '2026-02-30',
    'future day': (j) => j['entries'][2]['achievedOn'] = '2999-02-01',
    '101 entries': (j) => j['entries'] = [
      for (int i = 1; i <= 101; i++) {...j['entries'][0] as Map, 'rank': i},
    ],
    'rank gap': (j) => j['entries'][1]['rank'] = 3,
    'order': (j) => j['entries'][1]['bestMs'] = 500000,
    'tie order': (j) => j['entries'][1]['achievedOn'] = '2026-10-31',
    'duration': (j) => j['entries'][0]['bestMs'] = 299999,
    'no members': (j) => j['entries'][0]['members'] = [],
    'five members': (j) {
      final e = j['entries'][2];
      e['moreMembers'] = 0;
      e['members'].add(e['members'].last);
    },
    'first role': (j) => j['entries'][0]['members'][0]['role'] = 'member',
    'second leader': (j) => j['entries'][0]['members'][1]['role'] = 'leader',
    'state': (j) => j['entries'][1]['members'][1]['state'] = 'unknown',
    'anonymous handle': (j) =>
        j['entries'][0]['members'][0]['handle'] = 'Lynx-47',
    'unclaimed handle': (j) =>
        j['entries'][1]['members'][1]['handle'] = 'Lynx-47',
    'anonymous avatar': (j) => j['entries'][0]['members'][0]['avatar'] = 'x',
    'missing handle': (j) => j['entries'][0]['members'][1].remove('handle'),
    'invalid handle': (j) =>
        j['entries'][0]['members'][1]['handle'] = 'bad name',
    'long handle': (j) => j['entries'][0]['members'][1]['handle'] = 'x' * 61,
    'avatar limit': (j) => j['entries'][0]['members'][1]['avatar'] = 'x' * 4097,
    'left flag': (j) => j['entries'][1]['members'][2]['left'] = 1,
    'single': (j) {
      final e = j['entries'][0];
      e['memberCount'] = 1;
      e['members'].removeLast();
    },
    'extra members': (j) => j['entries'][2]['moreMembers'] = 2,
    'negative extra': (j) => j['entries'][2]['moreMembers'] = -1,
    'missing warning': (j) => j['entries'][1]['hasUnclaimed'] = false,
    'wrong warning': (j) => j['entries'][0]['hasUnclaimed'] = true,
    'opted out': (j) => j['me']['optedIn'] = false,
    'rank zero': (j) => j['me']['rank'] = 0,
    'missing time': (j) => j['me']['bestMs'] = null,
    'invalid time': (j) => j['me']['bestMs'] = 5400001,
    'missing rank': (j) => j['me'].remove('rank'),
    for (final key in ['geid', 'mac', 'missionId', 'achievedAt'])
      for (final level in ['board', 'entry', 'member', 'me'])
        '$level $key': (j) {
          final target = switch (level) {
            'board' => j,
            'entry' => j['entries'][0],
            'member' => j['entries'][0]['members'][0],
            _ => j['me'],
          };
          target[key] = null;
        },
  };
  for (final bad in invalid.entries) {
    test('reject ${bad.key}', () {
      final j = squadSample();
      bad.value(j);
      expect(() => SquadBoard.parse(j), throwsFormatException);
    });
  }

  _panelTest('three squads, leader, warnings, left, overflow and own row', (
    t,
  ) async {
    await _show(t, SquadTestPort());
    expect(_icon(StarBridgeIconSemantic.squadLeader), findsNWidgets(4));
    expect(_icon(StarBridgeIconSemantic.warning), findsNWidgets(2));
    expect(find.text('匿名队长'), findsOneWidget);
    expect(find.text('未认领'), findsOneWidget);
    expect(find.text('离队'), findsOneWidget);
    expect(find.text('+1'), findsOneWidget);
    expect(find.text('我的最佳 08:30.000'), findsOneWidget);
    final colors = t.element(find.text('离队')).tokens.colors;
    expect(
      t.widget<Text>(find.text('Aster-08')).style!.color,
      colors.textSecondary,
    );
    for (int rank = 1; rank <= 3; rank++) {
      final row = t.widget<Container>(find.byKey(ValueKey('squad-rank-$rank')));
      expect(
        (row.decoration! as BoxDecoration).color,
        rank == 1 ? colors.accentSoft : null,
      );
    }
    expect(t.takeException(), isNull);
  });

  for (final locale in AppStrings.supportedLocales) {
    _panelTest('${locale.toLanguageTag()} 320px 2x text', (t) async {
      final p = SquadTestPort();
      p.data['entries'][0]['members'][1]['handle'] = 'X' * 60;
      await _show(
        t,
        p,
        locale: locale,
        narrow: true,
        mode: AppearanceMode.light,
      );
      final strings = AppStrings.resolve(locale);
      expect(
        find.text(strings.text('leaderboard.anonymousLeader')),
        findsOneWidget,
      );
      await t.drag(find.byType(CustomScrollView).last, const Offset(0, -900));
      await t.pumpAndSettle();
      expect(find.text(strings.text('leaderboard.squadRank')), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  for (final state in ['榜单未开通', '暂无小队成绩', '排行榜读取失败，请重试']) {
    _panelTest(state, (t) async {
      final port = SquadTestPort()
        ..supported = state != '榜单未开通'
        ..fail = state == '排行榜读取失败，请重试';
      if (state == '暂无小队成绩') {
        port.data['entries'] = [];
        port.data['me'] = {'rank': null, 'bestMs': null, 'optedIn': true};
      }
      await _show(t, port);
      expect(find.text(state), findsOneWidget);
      expect(find.text('Vega-12'), findsNothing);
      if (port.fail) {
        port.fail = false;
        await t.tap(find.text('重试'));
        await t.pumpAndSettle();
        expect(find.text('Vega-12'), findsOneWidget);
      }
    });
  }

  _panelTest('consent is shared with solo and clears old highlight', (t) async {
    final p = SquadTestPort();
    await _show(t, p);
    expect(find.text('上榜方式：公开呼号'), findsOneWidget);
    await t.tap(find.text('撤回上榜'));
    await t.pumpAndSettle();
    expect(p.writes, [false]);
    expect(find.text('未加入排行榜'), findsOneWidget);
    expect(find.text('加入排行榜'), findsOneWidget);
    expect(find.text('上榜方式：匿名'), findsNothing);
    expect(find.text('改为公开呼号'), findsNothing);
    expect(find.text('第 1 名'), findsNothing);
    await t.tap(find.text('个人榜'));
    await t.pumpAndSettle();
    expect(find.text('未加入排行榜'), findsOneWidget);
  });

  _panelTest('switch tracks while viewing squads', (t) async {
    final other = SquadTestPort()..supported = false;
    await _show(
      t,
      SquadTestPort(),
      other: SwiftLeaderboardController(other, track: SwiftTrack.hyperion),
    );
    expect(other.reads, 0);
    await t.tap(
      find.text(
        AppStrings.resolve(const Locale('zh', 'CN'))
            .text('achievements.contractHyperionSwift.name'),
      ),
    );
    await t.pumpAndSettle();
    expect(other.reads, 1);
    expect(find.text('榜单未开通'), findsOneWidget);
  });

  _panelTest('inline image gets bounded decode layout', (t) async {
    final p = SquadTestPort();
    p.data['entries'][0]['members'][1]['avatar'] = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAFElEQVR4nGM8YWPDgA0wYRUdtBIA/xQBUEfB7b0AAAAASUVORK5CYII=';
    await _show(t, p);
    for (var i = 0; i < 4; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(t.getSize(find.byType(EmbeddedAvatar)), const Size.square(32));
    expect(t.takeException(), isNull);
  });
}
