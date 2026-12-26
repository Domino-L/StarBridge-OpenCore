import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';
import 'package:starbridge_flutter/features/achievements/achievement_collection_port.dart';
import 'package:starbridge_flutter/features/achievements/achievement_detail.dart';
import 'package:starbridge_flutter/features/achievements/achievement_sources.dart';
import 'package:starbridge_flutter/features/game_log/game_telemetry_copy.dart';
import 'package:starbridge_flutter/features/game_log/game_telemetry_port.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_achievement_sources.dart';

import 'achievement_collection_controller_test.dart'
    show achievementTestAccount;
import 'achievement_page_test_support.dart';

/// Counts who asks: the first read of the real port sends a Host request.
class _Port implements GameTelemetryPort {
  _Port([GameTelemetryState state = const GameTelemetryState()])
    : notifier = ValueNotifier(state);
  final ValueNotifier<GameTelemetryState> notifier;
  int asked = 0;

  @override
  ValueNotifier<GameTelemetryState> get state {
    asked++;
    return notifier;
  }

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CountingRecords extends PageTestRecords {
  _CountingRecords(super.awards);
  int reads = 0;

  @override
  Future<AchievementCollection> read({required int generation}) {
    reads++;
    return super.read(generation: generation);
  }
}

const _id = 'journey-last-drink';
const _on = GameTelemetryState(gameTelemetryKnownOn: true);
const _switchedOff = GameTelemetryState(
  gameTelemetryKnownOn: true,
  achievementsByTelemetry: false,
);
const _neverOn = GameTelemetryState();
final _date = DateTime.utc(2026, 12, 21);
final _adventures = achievementCatalog
    .where((d) => d.groupId == 'adventures')
    .toList();

AchievementCollection _collection({bool earned = false}) =>
    AchievementCollection(
      generation: 1,
      status: AchievementCollectionStatus.ready,
      earnedAt: {if (earned) _id: _date},
    );

void main() {
  test('One for the Road is the only achievement that needs telemetry', () {
    expect(
      achievementCatalog.where((d) => d.requiresTelemetry).map((d) => d.id),
      [_id],
    );
  });

  test(
    'the shared rule: earned always, otherwise switch and telemetry both on',
    () {
      for (final (state, visible) in [
        (_neverOn, false),
        (_switchedOff, false),
        (const GameTelemetryState(achievementsByTelemetry: false), false),
        (_on, true),
      ]) {
        List<String> ids({required bool earned}) => [
          for (final d in availableAchievements(
            achievementCatalog,
            _collection(earned: earned),
            telemetry: state.judgesAchievements,
          ))
            d.id,
        ];
        final all = [for (final d in achievementCatalog) d.id];
        expect(ids(earned: true), all);
        expect(
          ids(earned: false),
          visible ? all : all.where((id) => id != _id),
        );
      }
    },
  );

  Future<_CountingRecords> open(
    WidgetTester tester,
    GameTelemetryPort? port, {
    bool earned = false,
  }) async {
    sizeAchievementPageTest(tester, const Size(1440, 1000));
    final account = ValueNotifier(achievementTestAccount(1));
    addTearDown(account.dispose);
    final records = _CountingRecords({if (earned) _id: _date});
    await tester.pumpWidget(
      achievementPageTestApp(
        account: account,
        catalog: _adventures,
        port: records,
        telemetry: port,
      ),
    );
    await settleAchievementHall(tester);
    return records;
  }

  void counts(WidgetTester tester, {required int earned, required int total}) {
    final summary = tester.widget<Text>(
      find.byKey(const Key('achievement-summary')),
    );
    expect(summary.textSpan!.toPlainText(), contains('$earned / $total · '));
    expect(
      find.textContaining('已收入 $earned / $total · '),
      findsWidgets,
      reason: 'the hall counts the same',
    );
  }

  final total = _adventures.length;

  testWidgets(
    'appears and disappears with the state, totals included, without another read',
    (tester) async {
      final port = _Port();
      addTearDown(port.notifier.dispose);
      final records = await open(tester, port);
      expect(hallCard(_id), findsNothing, reason: 'state not read yet');
      counts(tester, earned: 0, total: total - 1);
      final reads = records.reads;

      port.notifier.value = _on;
      await tester.pumpAndSettle();
      expect(hallCard(_id), findsOneWidget);
      expect(find.text('最后一杯'), findsNothing, reason: 'still the hidden card');
      counts(tester, earned: 0, total: total);

      for (final off in [_switchedOff, _neverOn]) {
        port.notifier.value = off;
        await tester.pumpAndSettle();
        expect(hallCard(_id), findsNothing);
        counts(tester, earned: 0, total: total - 1);
        port.notifier.value = _on;
        await tester.pumpAndSettle();
        expect(hallCard(_id), findsOneWidget);
      }
      expect(records.reads, reads);
    },
  );

  testWidgets('no telemetry port counts as off', (tester) async {
    await open(tester, null);
    expect(hallCard(_id), findsNothing);
    counts(tester, earned: 0, total: total - 1);
  });

  testWidgets('once earned it stays, whatever the switch says', (tester) async {
    final port = _Port(_neverOn);
    addTearDown(port.notifier.dispose);
    await open(tester, port, earned: true);
    for (final state in [_neverOn, _on, _switchedOff]) {
      port.notifier.value = state;
      await tester.pumpAndSettle();
      expect(hallCard(_id), findsOneWidget);
      counts(tester, earned: 1, total: total);
    }
  });

  testWidgets(
    'an open detail closes when its card stops existing; others stay open',
    (tester) async {
      final port = _Port(_on);
      addTearDown(port.notifier.dispose);
      await open(tester, port);
      await tester.tap(hallCard(_id));
      await tester.pumpAndSettle();
      expect(find.byType(AchievementDetail), findsOneWidget);
      port.notifier.value = _switchedOff;
      await tester.pumpAndSettle();
      expect(find.byType(AchievementDetail), findsNothing);
      expect(tester.takeException(), isNull);

      port.notifier.value = _on;
      await tester.pumpAndSettle();
      await tester.tap(hallCard('journey-first-death'));
      await tester.pumpAndSettle();
      port.notifier.value = _neverOn;
      await tester.pumpAndSettle();
      final detail = tester.widget<AchievementDetail>(
        find.byType(AchievementDetail),
      );
      expect(detail.definition.id, 'journey-first-death');
      expect(
        detail.total,
        total - 1,
        reason: 'the arrows skip the missing card',
      );
      expect(tester.takeException(), isNull);
    },
  );

  test('the profile counts what the page counts and asks only once shown', () {
    final port = _Port();
    final bridge = ValueNotifier(_collection());
    addTearDown(port.notifier.dispose);
    addTearDown(bridge.dispose);
    final sources = ProfileAchievementSources(bridge, null, telemetry: port);
    expect(port.asked, 0, reason: 'composing a profile sends nothing');

    var notified = 0;
    void listener() => notified++;
    sources.addListener(listener);
    for (final (state, extra) in [
      (_on, 0),
      (_switchedOff, 1),
      (_on, 0),
      (_neverOn, 1),
    ]) {
      port.notifier.value = state;
      expect(sources.value.catalog.length, achievementCatalog.length - extra);
      expect(
        sources.value.catalog,
        availableAchievements(
          achievementCatalog,
          bridge.value,
          telemetry: state.judgesAchievements,
        ),
      );
    }
    expect(notified, 4);
    bridge.value = _collection(earned: true);
    expect(
      sources.value.catalog.length,
      achievementCatalog.length,
      reason: 'earned is always counted',
    );

    sources.removeListener(listener);
    port.notifier.value = _on;
    expect(notified, 5, reason: 'nothing on screen, nothing followed');
    sources.dispose();
    final unused = ProfileAchievementSources(bridge, null, telemetry: _Port())
      ..dispose();
    expect((unused.telemetry! as _Port).asked, 0);
  });

  test('telemetry copy no longer sends anyone looking for a visible card', () {
    for (final (locale, line, old) in [
      (const Locale('zh', 'CN'), '有开启后才会出现的隐藏成就', '部分成就'),
      (const Locale('zh', 'TW'), '有開啟後才會出現的隱藏成就', '部分成就'),
      (
        const Locale('en', 'US'),
        'A hidden achievement that only appears with telemetry on',
        'ome achievements',
      ),
    ]) {
      final copy = GameTelemetryCopy.of(locale);
      expect(copy.benefits.last, line);
      expect(copy.onboardingBenefits.last, line);
      for (final text in [
        copy.lead,
        copy.homeBody,
        ...copy.benefits,
        ...copy.onboardingBenefits,
        AppStrings.resolve(locale).text('settings.gameTelemetry.description'),
      ]) {
        expect(text, isNot(contains(old)));
      }
    }
  });
}
