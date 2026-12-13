part of 'menu_communities_page_test.dart';

void _organizationRetryCases(
  _Host Function() host,
  MenuPageRelay Function() menu,
  Future<MenuCommunitiesOwner> Function(WidgetTester, double) mount,
  Future<void> Function(WidgetTester, MenuCommunitiesOwner) unmount,
  Future<void> Function(WidgetTester, Duration) pump,
  int opening,
) {
  for (final showBeforeReply in [false, true]) {
    testWidgets(
      'organizations hide during retry account read drops business dispatch and recovers showBeforeReply=$showBeforeReply',
      (tester) async {
        host().directoryError = 'bridge.mode_changing';
        final owner = await mount(tester, 1460);
        await pump(tester, const Duration(milliseconds: 500));
        final page = owner.content!;
        final gate = host().accountReady = Completer<void>();
        try {
          expect(page.retryPending, isTrue);
          final accounts = host().seen
              .where((name) => name == 'account.getCurrent')
              .length;
          final reads = host().directoryContexts.length;
          await pump(tester, const Duration(seconds: 2));
          expect(
            host().seen.where((name) => name == 'account.getCurrent').length,
            greaterThan(accounts),
          );
          owner.pageVerificationCancelled();
          expect(menu().active, isTrue);
          if (showBeforeReply) owner.pageVerified(page);
          host().directoryError = null;
          gate.complete();
          await pump(tester, const Duration(milliseconds: 200));
          expect(host().directoryContexts, hasLength(reads));
          if (!showBeforeReply) {
            expect(page.retryPending, isFalse);
            owner.pageVerified(page);
          }
          await pump(tester, const Duration(seconds: 3));
          expect(host().directoryContexts.length, greaterThan(reads));
          expect(page.module.error, isNull);
          expect(page.module.directory, isNotNull);
          expect(page.module.joinedError, isNull);
          expect(page.retryPending, isFalse);
        } finally {
          if (!gate.isCompleted) gate.complete();
          await unmount(tester, owner);
        }
      },
    );
  }

  testWidgets('hidden organizations have no refresh timers or account reads', (
    tester,
  ) async {
    final timers = MenuReadTimers();
    await runZoned(() async {
      // An unretryable directory failure makes the visible 15-second fallback
      // observable without the separate short transient-retry cadence.
      host().directoryError = 'communities.unavailable';
      final owner = await mount(tester, 1460);
      try {
        // mount only installs the relay page. Wait for account verification
        // and the first directory reply before inspecting its widget timers.
        await pump(tester, const Duration(seconds: 1));
        expect(
          timers.activeBetween(
            const Duration(seconds: 15),
            const Duration(seconds: 15),
          ),
          isNotEmpty,
        );
        menu().update(opening: opening, wanted: false, enabled: true);
        await pump(tester, const Duration(milliseconds: 200));
        expect(
          timers.activeBetween(
            const Duration(seconds: 15),
            const Duration(seconds: 15),
          ),
          isEmpty,
        );
        final requests = host().seen.length;
        await pump(tester, const Duration(seconds: 60));
        expect(host().seen, hasLength(requests));
        int directoryReads() =>
            host().directoryViews.where((v) => v == 'discover').length;
        final reads = directoryReads();
        menu().update(opening: opening, wanted: true, enabled: true);
        await pump(tester, const Duration(milliseconds: 200));
        expect(directoryReads(), reads + 1);
        final shown = directoryReads();
        await pump(tester, const Duration(seconds: 14));
        expect(directoryReads(), shown);
        await pump(tester, const Duration(seconds: 1));
        expect(directoryReads(), shown + 1);
      } finally {
        await unmount(tester, owner);
      }
    }, zoneSpecification: timers.zone);
  });

  // A non-retryable communities.unavailable keeps the old classification.
  testWidgets('a non-retryable communities.unavailable is not retried', (
    tester,
  ) async {
    host().directoryError = 'communities.unavailable';
    final owner = await mount(tester, 1460);
    try {
      await pump(tester, const Duration(milliseconds: 500));
      final model = owner.content!.module;
      expect(model.error, 'unavailable');
      final reads = host().directoryContexts.length;
      await pump(tester, const Duration(seconds: 5));
      expect(host().directoryContexts, hasLength(reads));
    } finally {
      await unmount(tester, owner);
    }
  });

  menuRetryPageCases(
    'organizations',
    pump: pump,
    mount: (tester) async {
      host().directoryError = 'bridge.mode_changing';
      final owner = await mount(tester, 1460);
      await pump(tester, const Duration(milliseconds: 500));
      final content = owner.content!;
      return MenuRetryPageCase(
        reads: () => host().directoryContexts.length,
        pending: () => content.retryPending,
        failed: () => content.module.error == 'readTransient',
        recovered: () =>
            content.module.error == null &&
            content.module.directory != null &&
            content.module.joinedError == null,
        clearFailure: () => host().directoryError = null,
        hide: () =>
            menu().update(opening: opening, wanted: false, enabled: true),
        show: () =>
            menu().update(opening: opening, wanted: true, enabled: true),
        dispose: () => unmount(tester, owner),
      );
    },
  );
}
