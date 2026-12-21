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

class _Port extends ExperiencePort {
  final first = Completer<ExecHangarSnapshot>();
  ExecHangarSnapshot? next;
  @override
  Future<ExecHangarSnapshot> read({bool refresh = false}) async =>
      next ?? await first.future;
}

void main() {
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
            builder: (_, _, _, _, _) => const SizedBox(),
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
