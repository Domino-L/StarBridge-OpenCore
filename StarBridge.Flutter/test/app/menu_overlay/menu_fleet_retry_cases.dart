part of 'menu_fleet_page_test.dart';

void _fleetReviewCases(
  _Host Function() host,
  MenuPageRelay Function() menu,
  Future<MenuFleetOwner> Function(WidgetTester) mount,
  Future<void> Function(WidgetTester, MenuFleetOwner) unmount,
  Future<void> Function(WidgetTester, Duration) pump,
) {
  for (final malformed in [true, false]) {
    testWidgets(
      'fleet permanent account ${malformed ? 'schema error' : 'refusal'} has no short retry and refresh recovers',
      (tester) async {
        final timers = MenuReadTimers();
        await runZoned(() async {
          // Start after verification so the fixture failure reaches the fleet's
          // own account read rather than the page owner's verification read.
          final owner = await mount(tester);
          final page = owner.content!;
          try {
            // The fixture leaves members unanswered; let the members list use
            // up its own bounded 5/15/30 s retry so only fleet reads remain.
            await pump(tester, const Duration(seconds: 60));
            host().accountSchema = malformed ? 2 : 1;
            host().accountError = malformed
                ? null
                : 'official_fleet.read_forbidden';
            unawaited(page.module.refresh());
            await pump(tester, const Duration(milliseconds: 200));
            expect(
              page.module.projection.value.failureKey,
              malformed
                  ? 'officialFleet.error.invalidResponse'
                  : 'officialFleet.error.forbidden',
            );
            expect(page.retryPending, isFalse);
            // Neither the page nor the members list may retry this failure.
            for (final seconds in const [2, 4, 8]) {
              expect(
                timers.activeBetween(
                  Duration(seconds: seconds),
                  Duration(seconds: seconds),
                ),
                isEmpty,
              );
            }
            final accounts = host().seen
                .where((name) => name == 'account.getCurrent')
                .length;
            await pump(tester, const Duration(seconds: 8));
            expect(
              host().seen.where((name) => name == 'account.getCurrent'),
              hasLength(accounts),
            );
            host().accountSchema = 1;
            host().accountError = null;
            page.refresh();
            await pump(tester, const Duration(seconds: 1));
            expect(page.module.projection.value.failureKey, isNull);
            expect(page.module.projection.value.fleet, isNotNull);
          } finally {
            await unmount(tester, owner);
          }
        }, zoneSpecification: timers.zone);
      },
    );
  }

  testWidgets(
    'switched-away fleet has no timers or account reads for six minutes',
    (tester) async {
      final timers = MenuReadTimers();
      await runZoned(() async {
        final owner = await mount(tester);
        final page = owner.content!;
        try {
          expect(
            timers.activeBetween(
              const Duration(seconds: 15),
              const Duration(minutes: 5),
            ),
            isNotEmpty,
          );
          owner.pageVerificationCancelled();
          expect(menu().active, isTrue);
          await pump(tester, const Duration(milliseconds: 200));
          expect(
            timers.activeBetween(
              const Duration(milliseconds: 120),
              const Duration(minutes: 5),
            ),
            isEmpty,
          );
          final requests = host().seen.length;
          await pump(tester, const Duration(minutes: 6));
          expect(host().seen, hasLength(requests));
          final fleetReads = host().seen
              .where((n) => n == 'officialFleet.getCurrent')
              .length;
          owner.pageVerified(page);
          await pump(tester, const Duration(milliseconds: 200));
          expect(
            host().seen.where((n) => n == 'officialFleet.getCurrent'),
            hasLength(fleetReads + 1),
          );
          expect(
            timers.activeBetween(
              const Duration(seconds: 15),
              const Duration(seconds: 15),
            ),
            isNotEmpty,
          );
          expect(
            timers.activeBetween(
              const Duration(minutes: 5),
              const Duration(minutes: 5),
            ),
            hasLength(1),
          );
        } finally {
          await unmount(tester, owner);
        }
      }, zoneSpecification: timers.zone);
    },
  );

  testWidgets('fleet hide during retry account read sends no business read', (
    tester,
  ) async {
    host().readError = 'bridge.mode_changing';
    final owner = await mount(tester);
    final page = owner.content!;
    final gate = host().accountReady = Completer<void>();
    try {
      expect(page.retryPending, isTrue);
      final accounts = host().seen
          .where((name) => name == 'account.getCurrent')
          .length;
      final business = host().seen
          .where((name) => name == 'officialFleet.getCurrent')
          .length;
      await pump(tester, const Duration(seconds: 2));
      expect(
        host().seen.where((name) => name == 'account.getCurrent').length,
        greaterThan(accounts),
      );
      owner.pageVerificationCancelled();
      expect(menu().active, isTrue);
      host().readError = null;
      gate.complete();
      await pump(tester, const Duration(seconds: 1));
      expect(
        host().seen.where((name) => name == 'officialFleet.getCurrent'),
        hasLength(business),
      );
      expect(page.retryPending, isFalse);
    } finally {
      if (!gate.isCompleted) gate.complete();
      await unmount(tester, owner);
    }
  });

  testWidgets('fleet hidden and shown during retry account read recovers', (
    tester,
  ) async {
    host().readError = 'bridge.mode_changing';
    final owner = await mount(tester);
    final page = owner.content!;
    final gate = host().accountReady = Completer<void>();
    try {
      await pump(tester, const Duration(seconds: 2));
      owner.pageVerificationCancelled();
      owner.pageVerified(page);
      host().readError = null;
      gate.complete();
      await pump(tester, const Duration(seconds: 3));
      expect(page.module.projection.value.fleet, isNotNull);
      expect(page.retryPending, isFalse);
    } finally {
      if (!gate.isCompleted) gate.complete();
      await unmount(tester, owner);
    }
  });

  for (final pausedBy in ['hidden', 'offline']) {
    testWidgets(
      'fleet retained expiry pauses while $pausedBy and resumes on show',
      (tester) async {
        final timers = MenuReadTimers();
        await runZoned(() async {
          final owner = await mount(tester);
          final page = owner.content!;
          try {
            expect(page.module.projection.value.fleet, isNotNull);
            // Unknown business failures use the two-minute retained-view timer,
            // independently of the transient-read retry helper.
            host().readError = 'test.unanswered';
            unawaited(page.module.refresh());
            await pump(tester, const Duration(milliseconds: 500));
            expect(page.module.projection.value.refreshFailed, isTrue);
            expect(page.retryPending, isFalse);
            final expiry = timers.activeBetween(
              const Duration(seconds: 100),
              const Duration(minutes: 2),
            );
            expect(expiry, hasLength(1));
            void online(bool value) => menu().accept({
              'opening': 9,
              'payload': jsonEncode({
                'kind': 'state',
                'generation': 3,
                'online': value,
              }),
            });
            if (pausedBy == 'hidden') {
              owner.pageVerificationCancelled();
            } else {
              online(false);
            }
            expect(expiry.every((timer) => !timer.isActive), isTrue);
            // The retained page also pauses rally and member timers.
            int fleetReads() => host().seen
                .where((name) => name == 'officialFleet.getCurrent')
                .length;
            final reads = fleetReads();
            await tester.pump(const Duration(minutes: 2, seconds: 1));
            await pump(tester, const Duration(milliseconds: 200));
            expect(fleetReads(), reads);
            expect(
              timers.activeBetween(
                const Duration(seconds: 100),
                const Duration(minutes: 2),
              ),
              isEmpty,
            );
            host().readError = null;
            if (pausedBy == 'hidden') {
              // Re-verify only: do not call owner.refresh(), which would mask
              // whether retained expiry itself is re-armed on visibility.
              owner.pageVerified(page);
            } else {
              online(true);
            }
            final before = host().seen
                .where((name) => name == 'officialFleet.getCurrent')
                .length;
            // DateTime.now is wall time; pumping advances timer time only. The
            // resumed timer must fire within the original retention bound.
            await tester.pump(const Duration(minutes: 2, seconds: 1));
            await pump(tester, const Duration(milliseconds: 500));
            expect(
              host().seen
                  .where((name) => name == 'officialFleet.getCurrent')
                  .length,
              greaterThan(before),
            );
            expect(page.module.projection.value.refreshFailed, isFalse);
          } finally {
            await unmount(tester, owner);
          }
        }, zoneSpecification: timers.zone);
      },
    );
  }
}
