import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/onboarding/bridge_onboarding_adapter.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_models.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_controller.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_copy.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_page.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_port.dart';

import 'package:starbridge_flutter/features/game_log/local_game_log_setup_panel.dart';

import '../friends/social_layout_test.dart' show app;
import 'onboarding_page_test.dart' show pumpSetup;
import 'onboarding_test_support.dart';
import 'bridge_onboarding_adapter_test.dart' as bridge;

const candidates = [
  OnboardingLogCandidate(r'C:\Games\StarCitizen\LIVE\Game.log', 'LIVE'),
  OnboardingLogCandidate(r'D:\Games\StarCitizen\EPTU\Game.log', 'EPTU'),
];

class SearchPort extends FakeOnboardingPort
    implements OnboardingLogCandidatePort {
  SearchPort(this.results) : super(observation());
  final List<OnboardingLogCandidate> results;
  int searches = 0, manual = 0;
  int? selected;
  bool blocked = false;
  Object? selectFailure;
  final candidateFailures = <Object>[];
  final selectionAttempts = <int>[];
  Completer<OnboardingReply>? held;
  static OnboardingFacts observation({
    List<OnboardingLogCandidate>? found,
    bool selected = false,
    bool blocked = false,
  }) => OnboardingFacts(
    eligibility: OnboardingEligibility.firstUse,
    available: true,
    canSave: true,
    activeMode: OnboardingMode.local,
    publicationSuspended: true,
    logReady: selected,
    sourceKey: selected ? 'selected-source-key' : null,
    version: selected ? 'LIVE' : null,
    logCandidates: found,
    logSearchBlocked: blocked,
  );
  @override
  Future<OnboardingReply> execute(
    OnboardingAction action,
    OnboardingCheckpoint checkpoint,
  ) async {
    actions.add(action);
    if (action == OnboardingAction.locateLogs) {
      searches++;
      if (held != null) return held!.future;
      this.facts = observation(found: results, blocked: blocked);
    } else if (action == OnboardingAction.selectLog) {
      manual++;
      if (selectFailure != null) throw selectFailure!;
    }
    return OnboardingReply(facts: this.facts);
  }

  @override
  Future<OnboardingReply> selectLogCandidate(
    int index,
    OnboardingCheckpoint checkpoint,
  ) async {
    expect(checkpoint.step, OnboardingStep.log);
    selectionAttempts.add(index);
    if (candidateFailures.isNotEmpty) throw candidateFailures.removeAt(0);
    selected = index;
    actions.add(OnboardingAction.selectLog);
    this.facts = observation(selected: true);
    return OnboardingReply(facts: this.facts);
  }
}

class DelayedOpeningPort extends SearchPort {
  DelayedOpeningPort() : super([]);
  final release = Completer<void>();
  bool saving = false, raced = false;
  @override
  Future<OnboardingReply> save(OnboardingCheckpoint checkpoint) async {
    saves++;
    saving = true;
    await release.future;
    saving = false;
    return OnboardingReply(facts: this.facts, saved: checkpoint);
  }

  @override
  Future<OnboardingReply> execute(
    OnboardingAction action,
    OnboardingCheckpoint checkpoint,
  ) async {
    if (saving && action == OnboardingAction.locateLogs) {
      raced = true;
      throw StateError('Discovery raced the opening state-key write');
    }
    return super.execute(action, checkpoint);
  }
}

void main() {
  for (final close in [false, true]) {
    testWidgets(
      'automatic discovery waits for opening checkpoint, close=$close',
      (tester) async {
        final port = DelayedOpeningPort();
        final c = OnboardingController(port, skipWelcomeIntro: true);
        var disposed = false;
        addTearDown(() {
          if (!disposed) c.dispose();
        });
        await tester.pumpWidget(
          app(OnboardingPage(controller: c, onClose: () {})),
        );
        await tester.pumpAndSettle();
        expect(port.saves, 1);
        expect(port.saving, isTrue);
        expect(port.raced, isFalse);
        expect(port.searches, 0);
        if (close) {
          c.dispose();
          disposed = true;
          await tester.pumpWidget(const SizedBox.shrink());
        }
        port.release.complete();
        await tester.pumpAndSettle();
        expect(port.raced, isFalse);
        expect(port.searches, close ? 0 : 1);
        expect(port.selected, isNull);
        if (!close) expect(c.value.error, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'installed online guide keeps original manual selection without local discovery',
    (tester) async {
      final port = FakeOnboardingPort(facts());
      final c = await pumpSetup(
        tester,
        step: OnboardingStep.log,
        mode: OnboardingMode.local,
        port: port,
      );
      port.facts = facts(
        activeMode: OnboardingMode.online,
        publicationSuspended: false,
      );
      await c.refresh();
      await tester.pumpAndSettle();
      port.actions.clear();
      final again = find.byKey(const Key('onboarding-refresh'));
      await tester.ensureVisible(again);
      await tester.tap(again);
      await tester.pumpAndSettle();
      expect(port.actions, isEmpty);
      final manual = find.byKey(const Key('onboarding-action-selectLog'));
      await tester.ensureVisible(manual);
      await tester.tap(manual);
      await tester.pumpAndSettle();
      expect(port.actions, [OnboardingAction.selectLog]);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'settings log panel shares discovery and preserves issued candidate on click',
    (tester) async {
      final f = bridge.Fixture();
      addTearDown(f.close);
      final raw = bridge.wire();
      (raw['facts']! as Map<String, Object?>)['logCandidates'] = [
        {'path': candidates[0].path, 'version': 'LIVE'},
      ];
      f.onRequest = (r) => f.respond(r, payload: raw);
      await tester.pumpWidget(app(LocalGameLogSetupPanel(session: f.session)));
      await tester.pumpAndSettle();
      expect(
        f.requests.where((r) => r.payload['action'] == 'locateLogs'),
        hasLength(1),
      );
      expect(
        f.requests.where((r) => r.payload['action'] == 'selectLog'),
        isEmpty,
      );
      final before = f.requests.length;
      final use = find.byKey(const Key('game-log-use-candidate'));
      await tester.ensureVisible(use);
      await tester.tap(use);
      await tester.pumpAndSettle();
      expect(f.requests[before].name, 'onboarding.read');
      expect(f.requests[before + 1].payload['action'], 'selectLog');
      expect(f.requests[before + 1].payload['candidateIndex'], 0);
      expect(f.requests.length, before + 2);
      expect(tester.takeException(), isNull);
    },
  );
  for (final disappear in [false, true]) {
    testWidgets(
      'first-use selection matches the refreshed path (gone=$disappear)',
      (tester) async {
        final port = SearchPort(candidates);
        await pumpSetup(
          tester,
          step: OnboardingStep.log,
          mode: OnboardingMode.local,
          port: port,
        );
        port.facts = SearchPort.observation(
          found: disappear ? [candidates[1]] : candidates.reversed.toList(),
        );
        final use = find.byKey(const Key('game-log-candidate-0'));
        await tester.ensureVisible(use);
        await tester.tap(use);
        await tester.pumpAndSettle();
        expect(
          port.selectionAttempts,
          disappear ? isEmpty : orderedEquals([1]),
        );
        expect(
          find.text('列表已更新，请重新选择'),
          disappear ? findsOneWidget : findsNothing,
        );
      },
    );
  }

  for (final allowOnlineSetup in [false, true]) {
    const failures = {
      'firstUse.log_unreadable': '游戏日志被其他程序占用，或者没有读取权限。请关闭占用它的程序后重试。',
      'firstUse.log_filesystem_unsupported': '游戏所在磁盘的文件系统暂不支持读取游戏日志（需要 NTFS）。',
      'firstUse.evidence_changed': '游戏正在写入日志，请先关闭游戏再选择。',
      'firstUse.evidence_limit': '游戏日志太大或读取太慢。请启动一次游戏进入主菜单后退出，再重新选择。',
      'firstUse.unavailable': 'firstUse.unavailable',
      'bridge.timeout': '本机日志检查超时，请重新查找后再试。',
    };
    for (final scenario in [
      'reordered',
      'gone',
      'retry',
      'twice',
      ...failures.keys,
    ]) {
      testWidgets(
        'settings selects by path ($scenario, online=$allowOnlineSetup)',
        (tester) async {
          final f = bridge.Fixture();
          addTearDown(f.close);
          var click = false;
          var reads = 0;
          final indices = <int>[];
          final stateKeys = <String>[];
          f.onRequest = (request) {
            final action = request.payload['action'];
            if (click && request.name == 'onboarding.read') reads++;
            if (action == 'selectLog') {
              indices.add(request.payload['candidateIndex']! as int);
              stateKeys.add(request.payload['expectedStateKey']! as String);
              if (scenario == 'twice' ||
                  scenario == 'retry' && indices.length == 1) {
                return f.respond(
                  request,
                  errorCode: 'firstUse.context_changed',
                );
              }
              if (failures.containsKey(scenario)) {
                return f.respond(request, errorCode: scenario);
              }
            }
            final raw = bridge.wire();
            raw['stateKey'] = 'fresh-observation-$reads';
            final list = !click
                ? candidates
                : scenario == 'gone'
                ? [candidates[1]]
                : scenario == 'retry' && reads == 2
                ? candidates
                : candidates.reversed;
            (raw['facts']! as Map<String, Object?>).addAll({
              'onlineSetupPending': allowOnlineSetup,
              'logCandidates': [
                for (final candidate in list)
                  {'path': candidate.path, 'version': candidate.version},
              ],
            });
            return f.respond(request, payload: raw);
          };
          await tester.pumpWidget(
            app(
              LocalGameLogSetupPanel(
                session: f.session,
                allowOnlineSetup: allowOnlineSetup,
              ),
            ),
          );
          await tester.pumpAndSettle();
          click = true;
          final use = find.byKey(const Key('game-log-candidate-0'));
          await tester.ensureVisible(use);
          await tester.tap(use);
          await tester.pumpAndSettle();
          expect(indices, switch (scenario) {
            'gone' => <int>[],
            'retry' => [1, 0],
            'twice' => [1, 1],
            _ => [1],
          });
          expect(reads, scenario == 'retry' || scenario == 'twice' ? 2 : 1);
          expect(stateKeys, [
            for (var attempt = 1; attempt <= indices.length; attempt++)
              'fresh-observation-$attempt',
          ]);
          const copy = OnboardingCopy(Locale('zh', 'CN'));
          expect(
            find.text('列表已更新，请重新选择（代码：logSearch.changed）'),
            scenario == 'gone' ? findsOneWidget : findsNothing,
          );
          expect(
            find.text('游戏日志选择已变化，请重新查找后再试。（代码：firstUse.context_changed）'),
            scenario == 'twice' ? findsOneWidget : findsNothing,
          );
          if (failures[scenario] case final message?) {
            expect(
              find.text(
                '${message == scenario ? copy.text('error') : message}（代码：$scenario）',
              ),
              findsOneWidget,
            );
          }
        },
      );
    }
  }

  for (final (failure, expected, attempts) in <(Object, String?, int)>[
    (
      const BridgeClientException('firstUse.log_unreadable'),
      '游戏日志被其他程序占用，或者没有读取权限。请关闭占用它的程序后重试。',
      1,
    ),
    (
      const BridgeClientException('firstUse.log_filesystem_unsupported'),
      '游戏所在磁盘的文件系统暂不支持读取游戏日志（需要 NTFS）。',
      1,
    ),
    (
      const BridgeClientException('firstUse.evidence_changed'),
      '游戏正在写入日志，请先关闭游戏再选择。',
      1,
    ),
    (
      const BridgeClientException('firstUse.evidence_limit'),
      '游戏日志太大或读取太慢。请启动一次游戏进入主菜单后退出，再重新选择。',
      1,
    ),
    (
      const BridgeClientException('firstUse.unavailable'),
      'firstUse.unavailable',
      1,
    ),
    (
      const BridgeClientException('firstUse.context_changed'),
      'firstUse.context_changed',
      2,
    ),
    (OnboardingObservationChanged('stale'), null, 2),
  ]) {
    testWidgets('first-use selection reports or retries $failure', (
      tester,
    ) async {
      final port = SearchPort([candidates[0]])
        ..candidateFailures.addAll(List.filled(attempts, failure));
      await pumpSetup(
        tester,
        step: OnboardingStep.log,
        mode: OnboardingMode.local,
        port: port,
      );
      final use = find.byKey(const Key('game-log-use-candidate'));
      await tester.ensureVisible(use);
      await tester.tap(use);
      await tester.pumpAndSettle();
      expect(port.selectionAttempts, List.filled(attempts, 0));
      final generic = const OnboardingCopy(Locale('zh', 'CN')).text('error');
      final message = expected == null
          ? generic
          : expected.startsWith('firstUse.')
          ? '$generic（代码：$expected）'
          : expected;
      expect(find.text(message), findsOneWidget);
    });
  }

  testWidgets('settings confirms reset after invalid state, then searches', (
    tester,
  ) async {
    final f = bridge.Fixture();
    addTearDown(f.close);
    final actions = <String>[];
    f.onRequest = (request) {
      final action = request.payload['action'];
      if (action is String) actions.add(action);
      if (action == 'selectLog') {
        return f.respond(request, errorCode: 'firstUse.invalid_state');
      }
      final raw = bridge.wire();
      if (action == 'resetLogSources') {
        raw['resetStatisticsChoiceCleared'] = true;
      }
      return f.respond(request, payload: raw);
    };
    await tester.pumpWidget(app(LocalGameLogSetupPanel(session: f.session)));
    await tester.pumpAndSettle();
    final reset = find.byKey(const Key('reset-log-sources'));
    expect(reset, findsNothing);
    await tester.tap(find.byKey(const Key('local-settings-select-log')));
    await tester.pumpAndSettle();
    expect(
      find.text('本机首次使用记录无法更新（代码：firstUse.invalid_state）'),
      findsOneWidget,
    );
    await tester.tap(reset);
    await tester.pumpAndSettle();
    expect(find.text('只清除已选的游戏日志和检查进度，本机身份档案和本地记录保留。原记录会备份。'), findsOneWidget);
    expect(actions, ['locateLogs', 'selectLog']);
    await tester.tap(find.byKey(const Key('starbridge-danger-confirm-cancel')));
    await tester.pumpAndSettle();
    expect(actions, ['locateLogs', 'selectLog']);
    await tester.tap(reset);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('starbridge-danger-confirm-action')));
    await tester.pumpAndSettle();
    expect(actions, [
      'locateLogs',
      'selectLog',
      'resetLogSources',
      'locateLogs',
    ]);
    expect(reset, findsNothing);
    expect(find.text('待确认的统计选项已清除。'), findsOneWidget);
  });

  testWidgets('returning to log searches once for the new visit', (
    tester,
  ) async {
    final port = SearchPort(candidates.take(1).toList());
    final c = await pumpSetup(
      tester,
      step: OnboardingStep.log,
      mode: OnboardingMode.local,
      port: port,
    );
    final use = find.byKey(const Key('game-log-use-candidate'));
    await tester.ensureVisible(use);
    await tester.tap(use);
    await tester.pumpAndSettle();
    await c.next();
    await tester.pumpAndSettle();
    c.back();
    await tester.pumpAndSettle();
    expect(port.searches, 2);
  });
  for (final count in [0, 1, 2]) {
    testWidgets('automatic search result $count requires explicit selection', (
      tester,
    ) async {
      final port = SearchPort(candidates.take(count).toList());
      final controller = await pumpSetup(
        tester,
        step: OnboardingStep.log,
        mode: OnboardingMode.local,
        port: port,
      );
      expect(port.searches, 1);
      expect(port.selected, isNull);
      expect(port.manual, 0);
      expect(controller.value.facts.logReady, isFalse);
      expect(
        find.text(count == 0 ? '没有找到游戏日志，请手动选择' : '找到了你的游戏日志'),
        findsOneWidget,
      );
      for (final item in candidates.take(count)) {
        expect(find.text(item.path), findsOneWidget);
        expect(find.text(item.version), findsOneWidget);
      }
      if (count == 0) {
        expect(find.text('选择 Game.log'), findsOneWidget);
        expect(find.text('我没有游戏日志，稍后再设置'), findsOneWidget);
      } else {
        expect(find.text('选择其他'), findsOneWidget);
        expect(find.text('使用这个'), findsNWidgets(count));
        final use = find.byKey(
          Key(count == 1 ? 'game-log-use-candidate' : 'game-log-candidate-1'),
        );
        await tester.ensureVisible(use);
        await tester.tap(use);
        await tester.pumpAndSettle();
        expect(port.selected, count == 1 ? 0 : 1);
        expect(port.actions.last, OnboardingAction.selectLog);
        expect(port.manual, 0);
        expect(controller.value.facts.logReady, isTrue);
      }
      await controller.searchLogsOnEntry();
      await tester.pumpAndSettle();
      expect(port.searches, 1);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets(
    'choose another opens original picker and search again repeats discovery',
    (tester) async {
      final port = SearchPort(candidates.take(1).toList());
      await pumpSetup(
        tester,
        step: OnboardingStep.log,
        mode: OnboardingMode.local,
        port: port,
      );
      final other = find.byKey(const Key('onboarding-action-selectLog'));
      await tester.ensureVisible(other);
      await tester.tap(other);
      await tester.pumpAndSettle();
      expect(port.manual, 1);
      expect(port.selected, isNull);
      final again = find.byKey(const Key('onboarding-refresh'));
      expect(tester.widget<OutlinedButton>(again).onPressed, isNotNull);
      await tester.ensureVisible(again);
      await tester.tap(again);
      await tester.pumpAndSettle();
      expect(port.searches, 2);
      expect(port.selected, isNull);
    },
  );
  testWidgets(
    'searching uses checking copy and discards response after dispose',
    (tester) async {
      final port = SearchPort([])..held = Completer<OnboardingReply>();
      final c = await pumpSetup(
        tester,
        step: OnboardingStep.log,
        mode: OnboardingMode.local,
        port: port,
      );
      expect(find.text('正在检查当前与允许读取的历史日志。'), findsOneWidget);
      expect(port.searches, 1);
      await tester.pumpWidget(const SizedBox());
      port.held!.complete(
        OnboardingReply(facts: SearchPort.observation(found: candidates)),
      );
      await tester.pumpAndSettle();
      expect(c.value.facts.logReady, isFalse);
      expect(port.selected, isNull);
    },
  );
  test('candidate wire is bounded, exact and cannot carry invalid paths', () {
    for (final value in [
      [
        {'path': r'\\server\LIVE\Game.log', 'version': 'LIVE'},
      ],
      [
        {'path': r'C:\Games\LIVE\..\LIVE\Game.log', 'version': 'LIVE'},
      ],
      [
        {'path': candidates[0].path, 'version': 'PTU'},
      ],
      [
        {'path': candidates[0].path, 'version': 'LIVE', 'selected': true},
      ],
      List.generate(9, (_) => {'path': candidates[0].path, 'version': 'LIVE'}),
    ]) {
      final raw = bridge.wire();
      (raw['facts']! as Map<String, Object?>)['logCandidates'] = value;
      expect(() => OnboardingWire.parse(raw), throwsFormatException);
    }
  });
  test('candidate bridge action uses selectLog and an issued index with no path input', () async {
    final f = bridge.Fixture();
    addTearDown(f.close);
    final raw = bridge.wire();
    (raw['facts']! as Map<String, Object?>)['logCandidates'] = [
      {'path': candidates[0].path, 'version': 'LIVE'},
    ];
    f.onRequest = (request) => f.respond(request, payload: raw);
    final reply = await f.adapter.read();
    final checkpoint = OnboardingCheckpoint(
      step: OnboardingStep.log,
      mode: OnboardingMode.local,
      sourceKey: reply.facts.sourceKey,
      evidenceKey: reply.facts.evidenceKey,
    );
    await f.adapter.selectLogCandidate(0, checkpoint);
    final request = f.requests.last;
    expect(request.name, 'onboarding.execute');
    expect(request.payload['action'], 'selectLog');
    expect(request.payload['candidateIndex'], 0);
    expect(request.payload.containsKey('path'), isFalse);
    expect(request.accountContext, isNull);
    expect(() => f.adapter.selectLogCandidate(1, checkpoint), throwsStateError);
  });
  for (final found in [
    <OnboardingLogCandidate>[],
    candidates.take(1).toList(),
  ]) {
    testWidgets(
      'a search stopped by a slow disk is not shown as nothing found: ${found.length}',
      (tester) async {
        final copy = OnboardingCopy(const Locale('zh', 'CN'));
        final port = SearchPort(found)..blocked = true;
        await pumpSetup(
          tester,
          step: OnboardingStep.log,
          mode: OnboardingMode.local,
          port: port,
        );
        await tester.pumpAndSettle();
        expect(port.searches, 1);
        expect(find.text(copy.text('logSearch.blocked')), findsOneWidget);
        expect(find.text(copy.text('logSearch.empty')), findsNothing);
        if (found.isNotEmpty) {
          expect(find.text(found.single.path), findsOneWidget);
          expect(find.text(copy.text('logSearch.found')), findsOneWidget);
        }
        expect(port.selected, isNull);
      },
    );
  }
  testWidgets(
    'an unwritable data folder explains storage, not a generic retry',
    (tester) async {
      final copy = OnboardingCopy(const Locale('zh', 'CN'));
      final port = SearchPort([])
        ..selectFailure = const BridgeClientException(
          'firstUse.storage_unavailable',
        );
      await pumpSetup(
        tester,
        step: OnboardingStep.log,
        mode: OnboardingMode.local,
        port: port,
      );
      await tester.pumpAndSettle();
      final manual = find.byKey(const Key('onboarding-action-selectLog'));
      await tester.ensureVisible(manual);
      await tester.tap(manual);
      await tester.pumpAndSettle();
      expect(find.text(copy.text('storageUnavailable')), findsOneWidget);
      expect(find.text(copy.text('error')), findsNothing);
    },
  );
  test('blocked search wire is an optional exact boolean', () {
    final raw = bridge.wire();
    (raw['facts']! as Map<String, Object?>)['logSearchBlocked'] = true;
    expect(OnboardingWire.parse(raw).$2.facts.logSearchBlocked, isTrue);
    expect(
      OnboardingWire.parse(bridge.wire()).$2.facts.logSearchBlocked,
      isFalse,
    );
    (raw['facts']! as Map<String, Object?>)['logSearchBlocked'] = 'yes';
    expect(() => OnboardingWire.parse(raw), throwsFormatException);
  });
}
