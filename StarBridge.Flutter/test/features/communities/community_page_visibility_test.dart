import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/communities/communities_module.dart';
import 'package:starbridge_flutter/features/communities/communities_page.dart';

import '../../app/menu_overlay/menu_read_timers.dart';
import '../../support/text_fit_assertions.dart';
import 'community_shortcuts_test.dart' show QueuedPort;

class _FailedDirectory extends QueuedPort {
  int calls = 0;
  @override
  Future<CommunityDirectory> read({
    required String view,
    required String query,
    String? after,
    String? filters,
  }) async {
    calls++;
    throw const CommunityFailure('unavailable');
  }
}

void main() {
  testWidgets('main organization page retains its 15-second visible cadence', (
    tester,
  ) async {
    final timers = MenuReadTimers();
    final port = _FailedDirectory();
    final module = CommunitiesModule(port);
    final visible = ValueNotifier(true);
    await runZoned(() async {
      try {
        await tester.pumpWidget(
          textFitApp(
            ValueListenableBuilder<bool>(
              valueListenable: visible,
              builder: (_, enabled, _) => TickerMode(
                enabled: enabled,
                child: CommunitiesPage(
                  createPort: () => port,
                  module: module,
                  rereadOnReconnect: true,
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump();
        final reads = port.calls;
        await tester.pump(const Duration(seconds: 14));
        expect(port.calls, reads);
        await tester.pump(const Duration(seconds: 1));
        expect(port.calls, reads + 1);
        visible.value = false;
        await tester.pump();
        // Also covers the optional half-second reconnect health watcher.
        expect(
          timers.activeBetween(
            const Duration(milliseconds: 500),
            const Duration(seconds: 15),
          ),
          isEmpty,
        );
        final hiddenReads = port.calls;
        await tester.pump(const Duration(seconds: 60));
        expect(port.calls, hiddenReads);
        visible.value = true;
        await tester.pump();
        expect(port.calls, hiddenReads + 1);
        await tester.pump(const Duration(seconds: 15));
        expect(port.calls, hiddenReads + 2);
      } finally {
        await tester.pumpWidget(const SizedBox());
        module.dispose();
        visible.dispose();
      }
    }, zoneSpecification: timers.zone);
  });
}
