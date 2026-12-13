import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/runtime/product_first_use_flow.dart';
import 'package:starbridge_flutter/app/runtime/startup_prompt_queue.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/onboarding/bridge_onboarding_adapter.dart';
import 'package:starbridge_flutter/features/onboarding/first_use_setup_entry.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_page.dart';
import 'package:starbridge_flutter/features/settings/help_support_settings_page.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';
import 'package:starbridge_flutter/platform/host/native_host_connector.dart';

import '../features/onboarding/bridge_onboarding_adapter_test.dart' show wire;

final class _Host implements NativeHostLease {
  _Host({bool enabled = true}) {
    session = BridgeClientSession(connection: pair.client, sessionGeneration: 3)
      ..acceptHostCapabilities([
        if (enabled) BridgeOnboardingAdapter.capability,
      ]);
    subscription = pair.host.incoming.listen((request) async {
      requests.add(request);
      if (request.name == 'onboarding.read') await readGate?.future;
      final isGuide =
          request.name.startsWith('onboarding.') &&
          !(failRead && request.name == 'onboarding.read');
      final payload = wire();
      if (payload['facts'] case final Map<String, Object?> facts) {
        facts['eligibility'] = eligibility;
      }
      if (request.name == 'onboarding.saveProgress') {
        payload['saved'] = request.payload['checkpoint'];
      }
      if (completed && request.name == 'onboarding.read') {
        payload['completed'] = {
          'step': 'summary',
          'mode': 'local',
          'sourceKey': null,
          'evidenceKey': null,
        };
      }
      await pair.host.send(
        BridgeEnvelope(
          protocolVersion: 1,
          messageType: 'response',
          name: request.name,
          correlationId: request.correlationId,
          sessionGeneration: request.sessionGeneration,
          status: isGuide ? 'ok' : 'error',
          payload: isGuide ? payload : const {},
          error: isGuide
              ? null
              : const BridgeErrorBody(
                  code: 'fixture.unavailable',
                  message: 'Unavailable in bounded fixture',
                  retryable: false,
                ),
        ),
      );
    });
  }
  final pair = InMemoryBridgeConnection.createPair();
  final requests = <BridgeEnvelope>[];
  late final StreamSubscription<BridgeEnvelope> subscription;
  String eligibility = 'firstUse';
  Completer<void>? readGate;
  bool failRead = false;
  bool completed = false;
  final termination = Completer<NativeHostTermination>();
  @override
  late final BridgeClientSession session;
  @override
  Future<NativeHostTermination> get terminated => termination.future;
  bool closed = false;
  @override
  Future<void> close() async {
    if (closed) return;
    closed = true;
    await subscription.cancel();
    await session.close();
    await pair.host.close();
  }
}

Future<void> _pump(
  WidgetTester tester,
  StartupPromptQueue queue, {
  Widget home = const Scaffold(body: Text('Original primary route')),
}) async {
  await tester.pumpWidget(
    MaterialApp(
      navigatorObservers: [queue],
      theme: buildStarBridgeTheme(
        FutureRestraintStyle.resolve(AppearanceMode.dark),
        const Locale('en', 'US'),
      ),
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [
        AppStringsDelegate(),
        ...GlobalMaterialLocalizations.delegates,
      ],
      home: home,
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final complete in [false, true]) {
    testWidgets(
      'settings and cached manual action close after ${complete ? "setup completes" : "returning status"}',
      (tester) async {
        final host = _Host();
        final preferences = InMemoryAppPreferences();
        final composition = AppComposition.forConnectedProduct(
          nativeHost: host,
          preferences: preferences,
        );
        final queue = StartupPromptQueue();
        final flow = ProductFirstUseFlow(
          composition: composition,
          queue: queue,
          ready: () => false,
          current: () => true,
        );
        await _pump(
          tester,
          queue,
          home: FirstUseSetupEntry(
            open: flow.open,
            manualEntryAvailable: flow.manualEntryAvailable,
            child: const Scaffold(body: HelpSupportSettingsPage()),
          ),
        );
        flow.wake();
        await tester.pumpAndSettle();
        final button = find.byKey(const Key('first-use-setup-entry'));
        expect(button, findsOneWidget);
        host.completed = complete;
        host.eligibility = complete ? 'firstUse' : 'returning';
        host.requests.clear();
        // The button was painted before the Host changed. Its click must read
        // the new disposition before opening, saving or preparing the mode.
        await tester.ensureVisible(button);
        await tester.pump();
        await tester.tap(button);
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pumpAndSettle();
        expect(host.requests, isNotEmpty);
        expect(host.requests.map((r) => r.name).toSet(), {'onboarding.read'});
        expect(find.byType(OnboardingPage), findsNothing);
        expect(flow.manualEntryAvailable.value, false);
        expect(button, findsOneWidget);
        host.requests.clear();
        await tester.tap(button, warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(host.requests, isEmpty);
        await tester.pumpWidget(const SizedBox());
        flow.dispose();
        queue.dispose();
        composition.dispose();
        preferences.dispose();
        await tester.runAsync(host.close);
      },
    );
  }
  testWidgets(
    'product manual entry consumes the queued startup offer and preserves original owners',
    (tester) async {
      final host = _Host();
      final preferences = InMemoryAppPreferences();
      final composition = AppComposition.forConnectedProduct(
        nativeHost: host,
        preferences: preferences,
      );
      final queue = StartupPromptQueue(
        quietPeriod: const Duration(milliseconds: 5),
      );
      var ready = false, closed = false;
      final flow = ProductFirstUseFlow(
        composition: composition,
        queue: queue,
        ready: () => ready,
        current: () => true,
      );
      Future<void> close() async {
        if (closed) return;
        closed = true;
        flow.dispose();
        queue.dispose();
        composition.dispose();
        preferences.dispose();
        await tester.pump(); // Let the production async resource exit progress.
        await host.close();
      }

      addTearDown(close);
      await _pump(tester, queue);
      flow.wake();
      await tester.pumpAndSettle();
      expect(flow.blocksOptionalPrompts, true);
      expect(find.byType(OnboardingPage), findsNothing);
      final originalAccount = composition.account;
      final originalOverlay = composition.overlaySettings;
      final route = flow.open(queue.navigator!.context);
      await tester.pumpAndSettle();
      expect(find.byType(OnboardingPage), findsOneWidget);
      await tester.tap(find.byKey(const Key('onboarding-close')));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pumpAndSettle();
      await route;
      ready = true;
      flow.wake();
      await tester.pumpAndSettle();
      expect(find.byType(OnboardingPage), findsNothing);
      expect(flow.manualEntryAvailable.value, true);
      expect(identical(composition.account, originalAccount), true);
      expect(identical(composition.overlaySettings, originalOverlay), true);
      expect(
        host.requests.where(
          (r) =>
              (r.name == 'onboarding.execute' &&
                  r.payload['action'] != 'locateLogs') ||
              r.name == 'onboarding.finish',
        ),
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox());
      await close();
      await tester.pump();
    },
  );
  for (final eligibility in [
    'firstUse',
    'returning',
    'unknown',
    'readFailure',
  ]) {
    testWidgets('product automatic route obeys Host $eligibility eligibility', (
      tester,
    ) async {
      final readGate = Completer<void>();
      final host = _Host()
        ..eligibility = eligibility == 'readFailure' ? 'firstUse' : eligibility
        ..failRead = eligibility == 'readFailure'
        ..readGate = readGate;
      final preferences = InMemoryAppPreferences();
      final composition = AppComposition.forConnectedProduct(
        nativeHost: host,
        preferences: preferences,
      );
      final queue = StartupPromptQueue(
        quietPeriod: const Duration(milliseconds: 5),
      );
      final ownsDeviceChoices = <bool>[];
      final flow = ProductFirstUseFlow(
        composition: composition,
        queue: queue,
        ready: () => true,
        current: () => true,
        onOwnsDeviceChoices: ownsDeviceChoices.add,
      );
      var closed = false;
      Future<void> close() async {
        if (closed) return;
        closed = true;
        flow.dispose();
        queue.dispose();
        composition.dispose();
        preferences.dispose();
        await tester.pump();
        await host.close();
      }

      addTearDown(close);
      expect(ownsDeviceChoices, [true]);
      expect(identical(composition.firstUseSession, host.session), true);
      await _pump(tester, queue);
      flow.wake();
      await tester.pumpAndSettle();
      expect(
        host.requests.where((r) => r.name == 'onboarding.read'),
        isNotEmpty,
      );
      expect(ownsDeviceChoices, [true]);
      expect(find.byType(OnboardingPage), findsNothing);
      readGate.complete();
      await tester.pumpAndSettle();
      expect(
        find.byType(OnboardingPage),
        eligibility == 'firstUse' ? findsOneWidget : findsNothing,
      );
      expect(ownsDeviceChoices.last, eligibility == 'firstUse');
      expect(
        host.requests.where(
          (r) =>
              (r.name == 'onboarding.execute' &&
                  r.payload['action'] != 'locateLogs') ||
              r.name == 'onboarding.finish',
        ),
        isEmpty,
      );
      if (eligibility == 'firstUse') {
        expect(flow.blocksOptionalPrompts, true);
        flow.wake();
        await flow.open(queue.navigator!.context);
        expect(find.byType(OnboardingPage), findsOneWidget);
        expect(ownsDeviceChoices, everyElement(isTrue));
        await tester.tap(find.byKey(const Key('onboarding-close')));
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        for (var index = 0; index < 10 && flow.blocksOptionalPrompts; index++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        // Opening checkpoint plus the explicit close-time save.
        expect(
          host.requests.where((r) => r.name == 'onboarding.saveProgress'),
          hasLength(2),
        );
        expect(
          host.requests.where((r) => r.name == 'onboarding.finish'),
          isEmpty,
        );
        expect(
          find.byType(OnboardingPage),
          findsNothing,
          reason: 'A saved exit must pop the real product route without claiming completion',
        );
        expect(flow.blocksOptionalPrompts, false);
        expect(ownsDeviceChoices.last, false);
        flow.wake();
        await tester.pumpAndSettle();
        expect(find.byType(OnboardingPage), findsNothing);
      }
      await tester.pumpWidget(const SizedBox());
      await close();
      expect(ownsDeviceChoices.last, false);
      await tester.pump();
    });
  }
  testWidgets('default-off product has no first-use read or manual entry', (
    tester,
  ) async {
    final host = _Host(enabled: false);
    final preferences = InMemoryAppPreferences();
    final composition = AppComposition.forConnectedProduct(
      nativeHost: host,
      preferences: preferences,
    );
    final queue = StartupPromptQueue(
      quietPeriod: const Duration(milliseconds: 5),
    );
    final ownsDeviceChoices = <bool>[];
    final flow = ProductFirstUseFlow(
      composition: composition,
      queue: queue,
      ready: () => true,
      current: () => true,
      onOwnsDeviceChoices: ownsDeviceChoices.add,
    );
    var closed = false;
    Future<void> close() async {
      if (closed) return;
      closed = true;
      flow.dispose();
      queue.dispose();
      composition.dispose();
      preferences.dispose();
      await tester.pump();
      await host.close();
    }

    addTearDown(close);
    expect(ownsDeviceChoices, [false]);
    await _pump(tester, queue);
    flow.wake();
    await flow.open(queue.navigator!.context);
    await tester.pumpAndSettle();
    expect(flow.supported, false);
    expect(find.byType(OnboardingPage), findsNothing);
    expect(
      host.requests.where((r) => r.name.startsWith('onboarding.')),
      isEmpty,
    );
    await tester.pumpWidget(const SizedBox());
    await close();
    await tester.pump();
  });
}
