import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/app_home_data.dart';
import 'package:starbridge_flutter/features/daily_sign/daily_sign_controller.dart';
import 'package:starbridge_flutter/features/daily_sign/daily_sign_stage.dart';
import 'package:starbridge_flutter/features/daily_sign/daily_sign_strip.dart';
import 'package:starbridge_flutter/features/daily_sign/daily_sign_tile.dart';
import 'package:starbridge_flutter/features/daily_sign/daily_sign_wordbook.dart';
import 'package:starbridge_flutter/features/home/home_live_data.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_rally.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';

import '../friends/social_layout_test.dart' show loadFonts;
import '../home/home_test_fixture.dart';
import 'daily_sign_fakes.dart';
import 'daily_sign_home_test.dart'
    show SignHomeSources, mountSignHome, preloadSignWords;

// The bridge is in memory. Server timestamps are close to the controller's
// sampled click clock, rather than the machine date. No ship data is required.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadFonts();
    await (FontLoader(
      'Microsoft JhengHei UI',
    )..addFont(rootBundle.load('assets/fonts/SourceHanSansCN-VF.ttf'))).load();
  });

  for (final input in ['tap', 'left']) {
    for (final performance in ['extra-step', 'overshoot', 'half-reveal']) {
      testWithSignWords(
        'production home $input completes $performance without ships',
        (tester) async {
          await _withHome(tester, (sources, reply) async {
            await _draw(tester, sources, input);
            reply.complete(_result(performance));
            await _revealing(tester, sources);
            await _completePerformance(tester, sources, performance);
          });
        },
      );
    }
  }

  testWithSignWords('upward drag is a page scroll, not a sign draw', (tester) async {
    await _withHome(tester, (sources, reply) async {
      await tester.drag(find.byType(DailySignStrip), const Offset(0, -100));
      await tester.pump();
      final owner = appHomeDailySignController(sources.data)!;
      expect(owner.drawCount, 0);
      expect(owner.phase, DailySignPhase.ready);
      expect(owner.motion, isNull);
    });
  });

  testWithSignWords(
    'production home commit-triggered account rebuild preserves stage',
    (tester) async {
      SignHomeSources? mounted;
      var commits = 0;
      await _withHome(
        tester,
        (sources, reply) async {
          mounted = sources;
          await _draw(tester, sources, 'tap');
          final stage = tester.state(find.byType(DailySignStage));
          final tile = tester.state(find.byType(DailySignTile));
          reply.complete(_result('overshoot'));
          await _revealing(tester, sources);
          expect(commits, 1);
          expect(tester.state(find.byType(DailySignStage)), same(stage));
          expect(tester.state(find.byType(DailySignTile)), same(tile));
          await _completePerformance(tester, sources, 'overshoot');
        },
        onCommit: () {
          commits++;
          final account = mounted!.account;
          account.projection.value = account.projection.value.copyWith();
        },
      );
    },
  );

  for (final quiet in [false, true]) {
    testWithSignWords('production home refresh quiet=$quiet preserves reveal', (
      tester,
    ) async {
      await _withHome(tester, (sources, reply) async {
        await _draw(tester, sources, 'tap');
        reply.complete(_result('extra-step'));
        await _revealing(tester, sources);
        final owner = appHomeDailySignController(sources.data)!;
        final ticket = owner.motion;
        await owner.refresh(quiet: quiet);
        expect(owner.phase, DailySignPhase.revealing);
        expect(owner.motion, same(ticket));
        await _completePerformance(tester, sources, 'extra-step');
      });
    });
  }

  testWithSignWords('rally insertion and removal preserve the rolling sign State', (
    tester,
  ) async {
    final port = _RallyPort();
    final rally = OfficialFleetRallyController(port);
    rally.bind('synthetic-fleet');
    await _withHome(tester, (sources, reply) async {
      await _draw(tester, sources, 'tap');
      final tile = tester.state(find.byType(DailySignTile));
      final stage = tester.state(find.byType(DailySignStage));
      reply.complete(_result('overshoot'));
      await _revealing(tester, sources);
      port.rally = OfficialFleetRally(
        rallyId: 'synthetic-rally',
        text: 'Synthetic rally',
        minutes: 15,
        startedAt: DateTime.now(),
        expiresAt: DateTime.now().add(const Duration(minutes: 15)),
        state: 'active',
        coming: 0,
        cannot: 0,
        pending: null,
      );
      await rally.refresh();
      await tester.pump();
      expect(find.byKey(const Key('home-shelf-card-rally')), findsOneWidget);
      expect(tester.state(find.byType(DailySignTile)), same(tile));
      expect(tester.state(find.byType(DailySignStage)), same(stage));
      port.rally = null;
      await rally.refresh();
      await tester.pump();
      expect(find.byKey(const Key('home-shelf-card-rally')), findsNothing);
      expect(tester.state(find.byType(DailySignStage)), same(stage));
      await _completePerformance(tester, sources, 'overshoot');
    }, rally: rally);
  });

  testWithSignWords('replacing HomeLiveData retires the old reveal through dispose', (
    tester,
  ) async {
    final data = ValueNotifier(
      HomeLiveData(accountKind: () => HomeAccountKind.scm),
    );
    try {
      await _withHome(tester, (sources, reply) async {
        await _draw(tester, sources, 'tap');
        reply.complete(_result('extra-step'));
        await _revealing(tester, sources);
        final stage = tester.state(find.byType(DailySignStage));
        data.value = HomeLiveData(accountKind: sources.data.accountKind);
        await tester.pump();
        expect(stage.mounted, false, reason: 'ObjectKey(data) changes subtree');
        expect(
          appHomeDailySignController(sources.data)!.phase,
          DailySignPhase.shown,
        );
        await tester.pump();
      }, liveData: data);
    } finally {
      data.dispose();
    }
  });

  testWithSignWords('resumed immediately before tap uses current foreground state', (
    tester,
  ) async {
    await _withHome(tester, (sources, reply) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(
        tester.widget<DailySignTile>(find.byType(DailySignTile)).still,
        true,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      // Deliberately tap before the next frame updates the old widget.
      await tester.tap(find.text('抽一支'));
      await tester.pump();
      reply.complete(_result('half-reveal'));
      await _revealing(tester, sources);
      await _completePerformance(tester, sources, 'half-reveal');
    });
  });

  testWithSignWords('reply while inactive deliberately shows a stationary result', (
    tester,
  ) async {
    await _withHome(tester, (sources, reply) async {
      await _draw(tester, sources, 'tap');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      reply.complete(_result('overshoot'));
      await _until(
        tester,
        () =>
            appHomeDailySignController(sources.data)!.phase ==
            DailySignPhase.shown,
      );
      expect(appHomeDailySignController(sources.data)!.motion, isNull);
      expect(find.byType(DailySignStage), findsNothing);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    });
  });
}

Map<String, Object?> _result(String performance) => fakeReply(
  sign: fakeSign(
    rarity: 'quantum',
    fortune: 'super-lucky',
    performance: performance,
    createdAt: '${day}T00:00:01Z',
  ),
);

Future<void> _withHome(
  WidgetTester tester,
  Future<void> Function(SignHomeSources, Completer<Map<String, Object?>>)
  body, {
  VoidCallback? onCommit,
  OfficialFleetRallyController? rally,
  ValueNotifier<HomeLiveData>? liveData,
}) async {
  await preloadSignWords(tester, withShips: false);
  setHomeTestSize(tester, const Size(1600, 900));
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  final reply = Completer<Map<String, Object?>>();
  final sampleAge = Stopwatch()..start();
  final host = DailySignTestHost((request) {
    if (request.name != 'dailySign.draw') {
      sampleAge.reset();
      return fakeReply();
    }
    final clickedAt = DateTime.utc(2030).add(sampleAge.elapsed);
    return reply.future.then((response) {
      final sign = response['sign']! as Map<String, Object?>;
      sign['createdAt'] = clickedAt.toIso8601String();
      return response;
    });
  });
  final sources = SignHomeSources(
    host,
    onDrawCommitted: (_) => onCommit?.call(),
    rally: rally,
  );
  liveData?.value = sources.data;
  final rooms = PartyRoomsModule(TestHomeRooms());
  final registry = sources.registry(rooms);
  try {
    final messenger = tester.binding.defaultBinaryMessenger;
    rootBundle.evict(shipTableAsset);
    messenger.setMockMessageHandler('flutter/assets', (_) async => null);
    try {
      final ships = await tester.runAsync(
        () => appHomeDailySignController(sources.data)!.words.loadShips(1),
      );
      expect(ships, same(DailySignShips.empty), reason: 'missing ship asset');
    } finally {
      messenger.setMockMessageHandler('flutter/assets', null);
    }
    await mountSignHome(
      tester,
      registry,
      const Locale('zh', 'CN'),
      sources.data,
      DailySignPhase.ready,
      reduceMotion: false,
      liveData: liveData,
    );
    expect(
      tester.widget<DailySignTile>(find.byType(DailySignTile)).still,
      false,
    );
    await body(sources, reply);
    expect(tester.takeException(), isNull);
  } finally {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(const SizedBox.shrink());
    registry.dispose();
    rooms.dispose();
    sources.dispose();
    await tester.runAsync(host.close);
  }
}

final class _RallyPort extends Fake implements OfficialFleetRallyPort {
  OfficialFleetRally? rally;
  @override
  bool get available => true;
  @override
  Future<OfficialFleetRallySnapshot> read(
    String sourceRef, {
    required bool online,
  }) async => OfficialFleetRallySnapshot(onlineCount: 1, rally: rally);
  @override
  Future<OfficialFleetRallyEligibility> eligibility(String sourceRef) async =>
      OfficialFleetRallyEligibility.none;
}

Future<void> _draw(
  WidgetTester tester,
  SignHomeSources sources,
  String input,
) async {
  if (input == 'tap') {
    await tester.tap(find.text('抽一支'));
  } else {
    await tester.drag(
      find.byType(DailySignStrip),
      input == 'left' ? const Offset(-140, 0) : const Offset(0, -100),
    );
  }
  await tester.pump();
  expect(
    appHomeDailySignController(sources.data)!.phase,
    DailySignPhase.drawing,
  );
  expect(appHomeDailySignController(sources.data)!.drawCount, 1);
  await tester.pump(const Duration(milliseconds: 100));
  final first = tester
      .widget<DailySignStrip>(find.byType(DailySignStrip))
      .frame!;
  await tester.pump(const Duration(milliseconds: 100));
  final second = tester
      .widget<DailySignStrip>(find.byType(DailySignStrip))
      .frame!;
  expect(second.position, greaterThan(first.position), reason: 'strip rolls');
}

Future<void> _revealing(WidgetTester tester, SignHomeSources sources) => _until(
  tester,
  () =>
      appHomeDailySignController(sources.data)!.phase ==
      DailySignPhase.revealing,
);

Future<void> _until(WidgetTester tester, bool Function() reached) async {
  for (var i = 0; i < 200; i++) {
    await tester.pump();
    if (reached()) return;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  fail('Expected production phase did not arrive');
}

Future<void> _completePerformance(
  WidgetTester tester,
  SignHomeSources sources,
  String performance,
) async {
  final owner = appHomeDailySignController(sources.data)!;
  final tile = tester.state(find.byType(DailySignTile));
  final stage = tester.state(find.byType(DailySignStage));
  final frames = <(double, double)>[];
  var returned = false;
  for (var i = 0; i < 700; i++) {
    expect(
      owner.phase,
      DailySignPhase.revealing,
      reason: 'shown must wait until performance completes',
    );
    expect(tester.state(find.byType(DailySignTile)), same(tile));
    expect(tester.state(find.byType(DailySignStage)), same(stage));
    final strip = tester.widget<DailySignStrip>(find.byType(DailySignStrip));
    if (strip.motion != null) {
      final frame = strip.frame!;
      frames.add((frame.position, frame.engraving));
    }
    await tester.pump(const Duration(milliseconds: 16));
    if (owner.phase == DailySignPhase.shown) {
      returned = true;
      break;
    }
  }
  expect(returned, true, reason: 'performance finishes within 11.2 seconds');
  expect(frames, isNotEmpty);
  expect(frames.last.$1, closeTo(49, .001));
  expect(frames.last.$2, closeTo(1, .001));
  switch (performance) {
    case 'overshoot':
      expect(frames.any((f) => f.$1 > 55), true, reason: 'passes target');
      expect(frames.last.$1, lessThan(50), reason: 'returns to target');
    case 'extra-step':
      expect(
        frames.where((f) => (f.$1 - 48).abs() < .0001).length,
        greaterThan(15),
        reason: 'rests before the extra step',
      );
      expect(frames.last.$1, greaterThan(48));
    case 'half-reveal':
      expect(
        frames.where((f) => f.$2 == .5).length,
        greaterThan(70),
        reason: 'holds the engraving halfway before completing',
      );
  }
  expect(owner.motion, isNull);
}
