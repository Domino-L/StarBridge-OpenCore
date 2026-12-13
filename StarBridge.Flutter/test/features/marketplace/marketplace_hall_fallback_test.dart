import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_hall_fallback.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';

// User feedback 11-23 (build111): with the hall socket refused, new listings
// only appeared after a manual refresh. Without a confirmed market push the
// open hall area is now reread every two minutes, only in the window in front.

const _interval = MarketHallFallback.defaultInterval;
const _second = Duration(seconds: 1);

final class _Window {
  _Window({this.connection = 0, this.gate});
  final int? connection;
  Completer<int?>? gate;
  int pulls = 0, probes = 0;
  late final fallback = MarketHallFallback(
    refresh: () => pulls++,
    probe: () {
      probes++;
      final pending = gate;
      gate = null;
      return pending?.future ?? Future.value(connection);
    },
  );
  void front(bool value) => fallback.didChangeAppLifecycleState(
      value ? AppLifecycleState.resumed : AppLifecycleState.inactive);
}

class _Port implements MarketplacePort, MarketplaceTradePort, MarketplaceRealtimeEvents {
  _Port(this.marketConnection);
  final changes = StreamController<MarketRow>.broadcast(sync: true);
  int? marketConnection;
  final marketReads = <String>[];
  @override
  Stream<MarketRow> get realtimeChanges => changes.stream;
  @override
  bool get available => true;
  @override
  int generation = 1;
  @override
  Future<MarketRead> read(String operation, {
    int id = 0, String keyword = '', int category = 0, int side = 1,
    int page = 1, String language = 'CN', Map<String, String> options = const {},
  }) async {
    marketReads.add(operation);
    return MarketRead(const {'rows': <MarketRow>[], 'total': 0}, DateTime(2026));
  }
  @override
  Future<MarketRow> preferences([MarketRow? value]) async => {};
  @override
  Future<MarketRow> trade(String operation, [MarketRow input = const {}]) async {
    if (operation == 'revision') {
      return {'revision': 1, 'hallConnection': 0, if (marketConnection != null) 'marketConnection': marketConnection};
    }
    if (operation == 'list') return {'rows': const <MarketRow>[], 'total': 0};
    throw const MarketplaceTradeError('marketplace.unavailable');
  }
  @override
  void dispose() => unawaited(changes.close());
}

void main() {
  testWidgets('pulls every two minutes while the hall shows and no market push is confirmed', (tester) async {
    final window = _Window();
    try {
      window.fallback.setVisible(true);
      await tester.pump();
      expect(window.probes, 1);
      expect(window.fallback.pulling, isTrue);
      await tester.pump(_interval - _second);
      expect(window.pulls, 0);
      await tester.pump(_second);
      expect(window.pulls, 1);
      await tester.pump(_interval);
      expect(window.pulls, 2);
    } finally {
      window.fallback.dispose();
    }
  });

  testWidgets('a confirmed market push stops the fallback; losing it starts it again', (tester) async {
    final window = _Window(connection: 4);
    try {
      window.fallback.setVisible(true);
      await tester.pump();
      expect(window.fallback.pulling, isFalse);
      await tester.pump(_interval * 3);
      expect(window.pulls, 0);
      window.fallback.connection(0);
      await tester.pump(_interval);
      expect(window.pulls, 1);
      window.fallback.connection(5);
      await tester.pump(_interval * 3);
      expect(window.pulls, 1);
      // After a reset (new account) an unknown answer (old or unreachable
      // Host) keeps the fallback.
      window.gate = Completer<int?>()..complete(null);
      window.fallback.reset();
      await tester.pump();
      expect(window.fallback.pulling, isTrue);
    } finally {
      window.fallback.dispose();
    }
  });

  testWidgets('a probe answer older than a push does not override it', (tester) async {
    final gate = Completer<int?>();
    final window = _Window(gate: gate);
    try {
      window.fallback.setVisible(true);
      await tester.pump();
      window.fallback.connection(3);
      gate.complete(0);
      await tester.pump();
      expect(window.fallback.pulling, isFalse);
      await tester.pump(_interval * 2);
      expect(window.pulls, 0);
    } finally {
      window.fallback.dispose();
    }
  });

  testWidgets('a failed probe keeps the fallback (the safe side)', (tester) async {
    final gate = Completer<int?>();
    final window = _Window(gate: gate);
    try {
      window.fallback.setVisible(true);
      gate.completeError(StateError('Host restarting'));
      await tester.pump(_interval);
      expect(window.pulls, 1);
    } finally {
      window.fallback.dispose();
    }
  });

  testWidgets('a hidden hall and a background window do not pull; coming back catches up once', (tester) async {
    final window = _Window();
    try {
      window.fallback.setVisible(true);
      await tester.pump(_interval);
      expect(window.pulls, 1);
      window.fallback.setVisible(false);
      expect(window.fallback.pulling, isFalse);
      await tester.pump(_interval * 3);
      expect(window.pulls, 1);
      window.fallback.setVisible(true);
      window.fallback.didChangeAppLifecycleState(AppLifecycleState.hidden);
      await tester.pump(_interval * 3);
      expect(window.pulls, 1, reason: 'minimized or hidden: no reads');
      window.front(true);
      expect(window.pulls, 2, reason: 'back in front after skipped pulls: one catch-up read');
      await tester.pump(_interval - _second);
      expect(window.pulls, 2);
      await tester.pump(_second);
      expect(window.pulls, 3);
      // Coming back without a skipped pull reads nothing extra.
      window.front(false);
      window.front(true);
      expect(window.pulls, 3);
    } finally {
      window.fallback.dispose();
    }
  });

  testWidgets('main window and menu overlay both showing the hall never pull twice as often', (tester) async {
    final main = _Window(), menu = _Window();
    try {
      main.fallback.setVisible(true);
      menu.fallback.setVisible(true);
      main.front(true);
      menu.front(false);
      await tester.pump();
      for (var round = 1; round <= 3; round++) {
        await tester.pump(_interval);
        expect((main.pulls, menu.pulls), (round, 0), reason: 'only the window in front pulls');
      }
      // Focus moves to the menu overlay (in game): it catches up once, then
      // keeps the pace alone; the main window stops.
      main.front(false);
      menu.front(true);
      expect((main.pulls, menu.pulls), (3, 1));
      for (var round = 1; round <= 3; round++) {
        await tester.pump(_interval);
        expect((main.pulls, menu.pulls), (3, 1 + round));
      }
      // Menu overlay closed (its hall page gone): nobody else starts pulling.
      menu.fallback.setVisible(false);
      menu.front(false);
      await tester.pump(_interval * 2);
      expect((main.pulls, menu.pulls), (3, 4));
    } finally {
      main.fallback.dispose();
      menu.fallback.dispose();
    }
  });

  testWidgets('dispose stops the pace and ignores a late probe answer', (tester) async {
    final gate = Completer<int?>();
    final window = _Window(gate: gate);
    window.fallback.setVisible(true);
    window.fallback.dispose();
    gate.complete(0);
    await tester.pump(_interval * 2);
    expect(window.pulls, 0);
    expect(window.fallback.pulling, isFalse);
  });

  testWidgets('the hall rereads latest listings on the fallback pace until the market push is confirmed', (tester) async {
    final port = _Port(null);
    final hall = MarketplaceController(port)..hallVisible = true;
    try {
      await hall.loadLatest();
      await tester.pump();
      port.marketReads.clear();
      await tester.pump(_interval);
      expect(port.marketReads, ['latest'], reason: 'no marketConnection from the Host: fallback on');
      port.changes.add({'kind': 'orderHealth', 'marketConnection': 2, 'selfConnection': 2});
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(_interval * 2);
      expect(port.marketReads, ['latest'], reason: 'confirmed market push: no polling');
      port.changes.add({'kind': 'orderHealth', 'marketConnection': 0, 'selfConnection': 0});
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(_interval);
      expect(port.marketReads, ['latest', 'latest']);
      hall.hallVisible = false;
      await tester.pump(_interval * 2);
      expect(port.marketReads, ['latest', 'latest'], reason: 'hall not on screen: no reads');
    } finally {
      hall.dispose();
    }
  });

  testWidgets('a confirmed market subscription read at page entry means no polling', (tester) async {
    final port = _Port(7);
    final hall = MarketplaceController(port)..hallVisible = true;
    try {
      await hall.loadLatest();
      await tester.pump();
      port.marketReads.clear();
      await tester.pump(_interval * 3);
      expect(port.marketReads, isEmpty);
    } finally {
      hall.dispose();
    }
  });
}
