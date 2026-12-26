import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/runtime/first_use_privacy_flow.dart';
import 'package:starbridge_flutter/app/runtime/startup_prompt_queue.dart';
import 'package:starbridge_flutter/features/account/account_module.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_first_sharing_choice.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_scoped_save.dart';

import '../features/settings/official_runtime_privacy_test.dart'
    show OfficialPrivacyFixture;

final _dialog = find.byKey(const Key('first-privacy-choice-dialog'));

/// The first question and the main fleet page over one set of settings.
class _App {
  _App(this.account, this.port, this.privacy, this.queue, this.page) {
    flow = FirstUsePrivacyFlow(
      account: account,
      privacy: privacy,
      queue: queue,
      ready: () => ready,
      onAdjust: () => adjustments++,
    );
    privacy.addListener(flow.wake);
    flow.wake();
  }
  final AccountModule account;
  final OfficialPrivacyFixture port;
  final LocalPrivacyController privacy;
  final StartupPromptQueue queue;
  final ValueNotifier<bool> page;
  late final FirstUsePrivacyFlow flow;
  bool ready = false;
  int adjustments = 0;

  static Future<_App> open(
    WidgetTester tester, {
    bool asked = true,
    bool pageOpen = false,
  }) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final account = createAccountModule(
      InMemoryAccountAdapter.forReview(AccountReviewState.signedIn),
    );
    await account.initialize();
    final port = OfficialPrivacyFixture()
      ..neverAnswered = true
      ..revision = 0
      ..choiceRequired = true
      ..firstUseRequired = asked
      ..consentUnasked = true;
    final privacy = LocalPrivacyController(port);
    final queue = StartupPromptQueue();
    final page = ValueNotifier(pageOpen);
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [queue],
        locale: const Locale('zh', 'CN'),
        supportedLocales: AppStrings.runtimeSupportedLocales(),
        localizationsDelegates: const [
          AppStringsDelegate(),
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: page,
            builder: (_, open, _) => open
                ? OfficialFleetFirstSharingChoice(
                    controller: privacy,
                    sourceRef: 'officialFleet:7',
                    child: const Text('fleet-content'),
                  )
                : const Text('home'),
          ),
        ),
      ),
    );
    final app = _App(account, port, privacy, queue, page);
    await app.settle(tester);
    return app;
  }

  Future<void> settle(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  }

  /// As the periodic status read does.
  Future<void> later(WidgetTester tester) async {
    await privacy.refreshPublication();
    flow.wake();
    await settle(tester);
  }

  void expectNothingShared() {
    expect(port.calls, isNot(contains('officialSave')));
    expect(port.calls, isNot(contains('localSave')));
    expect(port.grants, 0);
    expect(port.applies, 0);
    expect(privacy.hasSaved, isFalse);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    flow.dispose();
    queue.dispose();
    privacy.dispose();
    account.dispose();
    page.dispose();
  }
}

void main() {
  testWidgets('went to settings, then opened the main fleet page', (
    tester,
  ) async {
    final app = await _App.open(tester);
    app.ready = true;
    app.flow.wake();
    await app.settle(tester);
    expect(_dialog, findsOneWidget);
    await tester.tap(find.byKey(const Key('first-privacy-adjust')));
    await app.settle(tester);
    expect(app.adjustments, 1);
    app.page.value = true;
    await app.settle(tester);
    expect(find.text('fleet-content'), findsOneWidget);
    await app.later(tester);
    app.expectNothingShared();
    await app.close(tester);
  });

  testWidgets('the main fleet page is open before the question is answered', (
    tester,
  ) async {
    // Nothing is known of the question yet when the page first looks.
    final app = await _App.open(tester, pageOpen: true);
    await app.later(tester);
    app.expectNothingShared();
    app.ready = true;
    app.flow.wake();
    await app.settle(tester);
    expect(_dialog, findsOneWidget);
    await app.later(tester);
    app.expectNothingShared();

    // Confirmed: the page now does what it does for everyone.
    await tester.tap(find.byKey(const Key('first-privacy-accept')));
    await app.settle(tester);
    await app.later(tester);
    expect(_dialog, findsNothing);
    expect(app.port.savedFields, 15);
    expect(app.port.grants, 0);
    expect(app.port.calls.where((call) => call == 'officialSave').length, 1);
    await app.close(tester);
  });

  testWidgets('declined with the main fleet page open: sharing stays off', (
    tester,
  ) async {
    final app = await _App.open(tester, pageOpen: true);
    app.ready = true;
    app.flow.wake();
    await app.settle(tester);
    await tester.tap(find.byKey(const Key('first-privacy-decline')));
    await app.settle(tester);
    await app.later(tester);
    expect(app.port.settings.publicationEnabled, isFalse);
    expect(app.port.grants, 0);
    expect(app.port.applies, 0);
    await app.close(tester);
  });

  for (final fields in [5, 0]) {
    testWidgets('chose only the main fleet in settings: $fields', (
      tester,
    ) async {
      final app = await _App.open(tester);
      await app.privacy.refresh();
      app.privacy.editOfficialFields(fields);
      expect(await app.privacy.saveOrganization(null), isTrue);
      expect(app.port.lastOwnChoice, isTrue);
      expect(app.port.savedFields, fields);
      app.ready = true;
      await app.later(tester);
      // Stored, and nothing starts to share until he switches sharing on.
      expect(app.privacy.savedPublicationEnabled, isFalse);
      expect(app.port.grants, 0);
      expect(app.port.applies, 0);
      await app.close(tester);
    });
  }

  for (final accept in [true, false]) {
    testWidgets(
      '${accept ? 'confirmed' : 'declined'}, then changed only the main fleet',
      (tester) async {
        final app = await _App.open(tester);
        app.ready = true;
        app.flow.wake();
        await app.settle(tester);
        await tester.tap(
          find.byKey(Key('first-privacy-${accept ? 'accept' : 'decline'}')),
        );
        await app.settle(tester);
        expect(_dialog, findsNothing);
        await app.privacy.refresh();
        app.privacy.editOfficialFields(5);
        expect(await app.privacy.saveOrganization(null), isTrue);
        await app.later(tester);
        expect(app.port.savedFields, 5);
        // The choice he answered with is not touched by it.
        expect(app.privacy.savedPublicationEnabled, accept);
        expect(app.port.grants, 0);
        await app.close(tester);
      },
    );
  }

  testWidgets('an earlier version was used here: only the main fleet changed', (
    tester,
  ) async {
    final app = await _App.open(tester, asked: false);
    await app.privacy.refresh();
    app.privacy.editOfficialFields(5);
    expect(await app.privacy.saveOrganization(null), isTrue);
    expect(app.port.savedFields, 5);
    await app.close(tester);
  });

  testWidgets('went to settings, switched sharing on, then the main fleet', (
    tester,
  ) async {
    final app = await _App.open(tester, pageOpen: true);
    app.ready = true;
    app.flow.wake();
    await app.settle(tester);
    await tester.tap(find.byKey(const Key('first-privacy-adjust')));
    // Settings takes the place of the page.
    app.page.value = false;
    await app.settle(tester);
    app.expectNothingShared();
    app.privacy.edit(app.privacy.draft!.copyWith(publicationEnabled: true));
    expect(await app.privacy.save(), isTrue);
    await app.privacy.applyPublication();
    await app.later(tester);
    app.page.value = true;
    await app.settle(tester);
    expect(app.port.savedFields, 15);
    app.privacy.editOfficialFields(5);
    expect(await app.privacy.saveOrganization(null), isTrue);
    await app.later(tester);
    expect(app.port.savedFields, 5);
    expect(app.privacy.savedPublicationEnabled, isTrue);
    await app.close(tester);
  });

  testWidgets('an earlier version was used here: as before', (tester) async {
    final app = await _App.open(tester, asked: false);
    app.page.value = true;
    await app.settle(tester);
    expect(app.port.savedFields, 15);
    expect(app.port.lastOwnChoice, isFalse);
    app.ready = true;
    await app.later(tester);
    expect(app.port.grants, 1);
    await app.close(tester);
  });
}
