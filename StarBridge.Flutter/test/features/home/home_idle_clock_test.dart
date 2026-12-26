import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/home/home_live_data.dart';
import 'package:starbridge_flutter/features/home/home_live_session.dart';
import 'package:starbridge_flutter/features/party_rooms/example_party_rooms_adapter.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';
import 'package:starbridge_flutter/features/tools/cached_exec_hangar.dart';
import 'package:starbridge_flutter/features/tools/exec_hangar_port.dart';

import '../../_support/idle_timer_probe.dart';
import '../tools/exec_hangar_test.dart' show ExperiencePort, sample;
import '../tools/mission_records_samples.dart';

class _Port extends ExperiencePort {
  final first = Completer<ExecHangarSnapshot>();
  ExecHangarSnapshot? next;
  @override
  Future<ExecHangarSnapshot> read({bool refresh = false}) async =>
      next ?? await first.future;
}

void main() {
  testWidgets('loaded home refreshes live records and defers hidden changes', (
    t,
  ) async {
    final metrics = ValueNotifier<ScrollMetrics?>(
      FixedScrollMetrics(
        minScrollExtent: 0,
        maxScrollExtent: 100,
        pixels: 10,
        viewportDimension: 100,
        axisDirection: AxisDirection.down,
        devicePixelRatio: 1,
      ),
    );
    final rooms = PartyRoomsModule(ExamplePartyRoomsAdapter());
    final port = RecordsPort();
    final data = HomeLiveData(
      accountKind: () => HomeAccountKind.local,
      createMissionRecords: () => port,
    );
    Future<void> show(bool active) async {
      await t.pumpWidget(
        MaterialApp(
          home: HomeLiveSession(
            data: data,
            rooms: rooms,
            active: active,
            shown: active,
            scrollMetrics: metrics,
            builder: (_, records, _, _, _, _) => ListenableBuilder(
              listenable: records,
              builder: (_, _) =>
                  Text(records.loaded ? '${records.groups.single.count}' : '-'),
            ),
          ),
        ),
      );
      await t.pump();
      await t.pump();
    }

    await show(true);
    expect(find.text('3'), findsOneWidget);
    port.completeLive(4);
    await t.pump();
    await t.pump();
    expect(find.text('4'), findsOneWidget);
    await show(false);
    port.completeLive(5);
    port.completeLive(6);
    await t.pump();
    expect(port.calls, ['summary', 'summary']);
    await show(true);
    expect(port.calls, ['summary', 'summary', 'summary']);
    expect(find.text('6'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    rooms.dispose();
    metrics.dispose();
  });

  testWidgets('empty shelves sleep and hangar data wakes their display clock', (
    t,
  ) async {
    final probe = IdleTimerProbe();
    await probe.run(() async {
      final metrics = ValueNotifier<ScrollMetrics?>(
        FixedScrollMetrics(
          minScrollExtent: 0,
          maxScrollExtent: 100,
          pixels: 10,
          viewportDimension: 100,
          axisDirection: AxisDirection.down,
          devicePixelRatio: 1,
        ),
      );
      final rooms = PartyRoomsModule(ExamplePartyRoomsAdapter());
      final port = _Port();
      final cache = CachedExecHangar(port, elapsed: () => Duration.zero);
      final data = HomeLiveData(
        accountKind: () => HomeAccountKind.local,
        hangar: cache,
      );
      await t.pumpWidget(
        MaterialApp(
          home: HomeLiveSession(
            data: data,
            rooms: rooms,
            active: true,
            shown: true,
            scrollMetrics: metrics,
            builder: (_, _, _, _, _, _) => const SizedBox(),
          ),
        ),
      );
      await t.pump();
      const second = Duration(seconds: 1);
      expect(probe.active(second), 0);
      port.first.complete(sample(reliable: false));
      await t.pump();
      expect(probe.active(second), 0);
      port.next = sample();
      await cache.read();
      await t.pump();
      expect(probe.active(second), 1);
      port.next = sample(reliable: false);
      await cache.read();
      await t.pump();
      expect(probe.active(second), 0);
      await t.pumpWidget(const SizedBox());
      rooms.dispose();
      cache.dispose();
      metrics.dispose();
    });
  });
}
