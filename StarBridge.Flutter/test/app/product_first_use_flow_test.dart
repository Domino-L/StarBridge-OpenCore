import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/runtime/application_close_request.dart';
import 'package:starbridge_flutter/app/runtime/application_draft_exit.dart';
import 'package:starbridge_flutter/app/runtime/product_first_use_flow.dart';
import 'package:starbridge_flutter/app/runtime/startup_prompt_queue.dart';
import 'package:starbridge_flutter/app/shell/widgets/first_use_window_bar.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_tooltip.dart';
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
import 'package:starbridge_flutter/platform/lifecycle/in_memory_application_lifecycle.dart';
import 'package:starbridge_flutter/platform/lifecycle/method_channel_application_lifecycle.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';
import 'package:starbridge_flutter/platform/window/method_channel_menu_window_lifetime.dart';
import 'package:starbridge_flutter/shared/draft_flush.dart';

import '../features/onboarding/bridge_onboarding_adapter_test.dart' show wire;
import 'social_windows/social_window_test.dart' show native;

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
        await saveGate?.future;
        if (!failSave) payload['saved'] = request.payload['checkpoint'];
      }
      if (completed && request.name == 'onboarding.read' ||
          request.name == 'onboarding.finish') {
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
  Completer<void>? saveGate;
  bool failSave = false;
  int get saves =>
      requests.where((r) => r.name == 'onboarding.saveProgress').length;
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
  Locale? locale,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      navigatorObservers: [queue],
      theme: buildStarBridgeTheme(
        FutureRestraintStyle.resolve(AppearanceMode.dark),
        locale ?? const Locale('en', 'US'),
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

final class _CloseFixture {
  final host = _Host();
  final preferences = InMemoryAppPreferences();
  final queue = StartupPromptQueue();
  final lifecycle = InMemoryApplicationLifecycle();
  final menu = MenuWindowLifetime();
  late final composition = AppComposition.forConnectedProduct(
    nativeHost: host,
    preferences: preferences,
  );
  late final flow = ProductFirstUseFlow(
    composition: composition,
    queue: queue,
    ready: () => false,
    current: () => true,
  );

  Future<void> open(WidgetTester tester, {bool? background = true}) async {
    if (background != null) {
      await preferences.setApplicationBehavior(
        ApplicationBehaviorPreferences.defaults.copyWith(
          closeBehaviorChoiceMade: true,
          keepRunningInBackground: background,
        ),
      );
    }
    addTearDown(_dispose);
    await _pump(tester, queue, locale: const Locale('zh', 'CN'));
    unawaited(flow.open(queue.navigator!.context));
    await tester.pumpAndSettle();
    expect(find.byType(OnboardingPage), findsOneWidget);
    expect(find.byType(FirstUseWindowBar), findsOneWidget);
    expect(find.byKey(const Key('onboarding-close')), findsNothing);
    expect(host.saves, 1, reason: 'Opening checkpoint only');
  }

  bool _disposed = false;
  void _dispose() {
    if (_disposed) return;
    _disposed = true;
    flow.dispose();
    queue.dispose();
    composition.dispose();
    preferences.dispose();
    lifecycle.dispose();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    _dispose();
    await tester.pump();
    await host.close();
  }

  Future<void> request({bool completelyExit = false}) =>
      handleApplicationCloseRequest(
        tryStart: () => true,
        isRouteBlocked: () => queue.hasBlockingRoute,
        closeFirstUse: queue.closeFirstUse,
        readComposition: () => composition,
        navigatorContext: () => queue.navigator?.context,
        preferences: preferences,
        lifecycle: lifecycle,
        menuLifetime: menu,
        isMounted: () => queue.navigator?.mounted == true,
        canExit: () => true,
        completelyExit: completelyExit,
        onFinished: () {},
      );

  void expectStillOpen({int cancels = 1}) {
    expect(lifecycle.cancelledCloseCount, cancels);
    expect(lifecycle.hideCount, 0);
    expect(lifecycle.exitCount, 0);
    expect(queue.hasBlockingRoute, isTrue);
    expect(find.byType(OnboardingPage), findsOneWidget);
  }

  Future<void> expectShell(
    WidgetTester tester, {
    bool background = true,
  }) async {
    await tester.pumpAndSettle();
    expect(find.byType(OnboardingPage, skipOffstage: false), findsNothing);
    expect(find.text('Original primary route'), findsOneWidget);
    expect(queue.hasBlockingRoute, isFalse);
    expect(lifecycle.hideCount, background ? 1 : 0);
    expect(lifecycle.exitCount, background ? 0 : 1);
    expect(
      host.requests.map((r) => r.name),
      isNot(contains('onboarding.finish')),
    );
    await close(tester);
  }
}

void main() {
  group('tray full exit', () {
    late MethodChannelApplicationLifecycle lifecycle;
    const channel = MethodChannel('starbridge/application-lifecycle');
    Future<Object?> exit() => native(channel.name, 'fullExitRequested', null);

    setUp(() {
      lifecycle = MethodChannelApplicationLifecycle();
      addTearDown(lifecycle.dispose);
    });

    for (final runtime in [true, false]) {
      for (final fail in [false, true]) {
        testWidgets('saves once with drafts, runtime=$runtime fail=$fail', (
          tester,
        ) async {
          final f = _CloseFixture();
          final calls = <MethodCall>[];
          if (runtime) {
            // native() sends the incoming request only. Answer the outbound
            // runner calls in the widget test's fake async zone.
            tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
              channel,
              (call) async {
                calls.add(call);
                if (call.method == 'beginDraftExit') return 1;
                if (call.method == 'completeDraftExit') return true;
                return null;
              },
            );
            lifecycle.confirmFullExit = () => confirmApplicationDraftExit(
              lifecycle,
              f.queue.navigator?.context,
            );
          }
          var drafts = 0;
          void flush() => drafts++;
          DraftFlushRegistry.stores.add(flush);
          addTearDown(() => DraftFlushRegistry.stores.remove(flush));
          await f.open(tester);
          f.host.failSave = fail;
          Object? reply;
          unawaited(exit().then((value) => reply = value));
          await tester.pumpAndSettle();
          expect(
            reply,
            !fail,
            reason: 'fullExitRequested must reply after flush',
          );
          if (runtime) {
            expect(calls.map((call) => call.method), [
              'beginDraftExit',
              fail ? 'showAfterDraftFailure' : 'completeDraftExit',
            ]);
            expect(calls.last.arguments, {'epoch': 1});
          }
          expect(drafts, 1);
          expect(f.host.saves, 2, reason: 'opening and full exit');
          expect(find.byType(AlertDialog), findsNothing);
          f.expectStillOpen(cancels: 0);
          await f.close(tester);
        });
      }
    }

    testWidgets('completed setup skips save', (tester) async {
      final f = _CloseFixture();
      await f.open(tester);
      final page = tester.widget<OnboardingPage>(find.byType(OnboardingPage));
      await page.controller.finishSetup();
      await tester.pumpAndSettle();
      expect(page.controller.value.completed, isTrue);
      expect(await exit(), true);
      expect(f.host.saves, 1);
      await f.close(tester);
    });

    testWidgets('disposing unfinished setup removes its draft participant', (
      tester,
    ) async {
      final f = _CloseFixture();
      await f.open(tester);
      final stores = DraftFlushRegistry.stores.toSet();
      await tester.pumpWidget(const SizedBox());
      expect(stores.difference(DraftFlushRegistry.stores), hasLength(1));
      expect(await exit(), true);
      expect(f.host.saves, 1);
      await f.close(tester);
    });

    for (final timeout in [false, true]) {
      testWidgets('busy refresh before exit, timeout=$timeout', (tester) async {
        final f = _CloseFixture();
        await f.open(tester);
        final page = tester.widget<OnboardingPage>(find.byType(OnboardingPage));
        final gate = f.host.readGate = Completer<void>();
        final refresh = page.controller.refresh();
        final result = exit();
        await tester.pump();
        expect(f.host.saves, 1);
        if (timeout) {
          await tester.pump(const Duration(seconds: 3));
          expect(await result, false);
        }
        gate.complete();
        await tester.pumpAndSettle();
        await refresh;
        expect(await result, !timeout);
        expect(f.host.saves, timeout ? 1 : 2);
        await f.close(tester);
      });
    }

    for (final opening in [true, false]) {
      for (final fail in [true, false]) {
        testWidgets('joins pending save, opening=$opening fail=$fail', (
          tester,
        ) async {
          final f = _CloseFixture();
          final gate = Completer<void>();
          if (opening) f.host.saveGate = gate;
          f.host.failSave = fail;
          await f.open(tester);
          final page = tester.widget<OnboardingPage>(
            find.byType(OnboardingPage),
          );
          f.host.saveGate = gate;
          final saving = opening ? null : page.controller.save();
          await tester.pump();
          bool? reply;
          final result = exit().then((value) => reply = value as bool);
          await tester.pump(const Duration(seconds: 1));
          expect(reply, isNull);
          expect(f.host.saves, opening ? 1 : 2);
          gate.complete();
          await tester.pumpAndSettle();
          expect(await result, !fail);
          if (saving != null) expect(await saving, !fail);
          expect(f.host.saves, opening ? 1 : 2);
          f.expectStillOpen(cancels: 0);
          await f.close(tester);
        });
      }
    }
  });

  for (final background in [true, false]) {
    testWidgets('WM_CLOSE waits for setup save before background=$background', (
      tester,
    ) async {
      final f = _CloseFixture();
      await f.open(tester, background: background);
      final gate = f.host.saveGate = Completer<void>();
      final closing = f.request();
      await tester.pump();
      expect(f.host.saves, 2);
      f.expectStillOpen(cancels: 0);
      gate.complete();
      await tester.pumpAndSettle();
      await closing;
      expect(f.lifecycle.cancelledCloseCount, 0);
      expect(f.host.saves, 2, reason: 'no extra write during draft flush');
      await f.expectShell(tester, background: background);
    });
  }

  testWidgets('completed setup pops without another progress write', (
    tester,
  ) async {
    final f = _CloseFixture();
    await f.open(tester);
    final page = tester.widget<OnboardingPage>(find.byType(OnboardingPage));
    await page.controller.finishSetup();
    await tester.pumpAndSettle();
    expect(page.controller.value.completed, isTrue);
    final closing = f.request();
    await tester.pumpAndSettle();
    await closing;
    expect(f.host.saves, 1);
    expect(f.lifecycle.hideCount, 1);
    expect(f.queue.hasBlockingRoute, isFalse);
    expect(find.byType(OnboardingPage), findsNothing);
    await f.close(tester);
  });

  testWidgets('a new prompt during save stays on top and cancels WM_CLOSE', (
    tester,
  ) async {
    final f = _CloseFixture();
    await f.open(tester);
    final gate = f.host.saveGate = Completer<void>();
    final closing = f.request();
    await tester.pump();
    expect(f.host.saves, 2);
    unawaited(
      showDialog<void>(
        context: f.queue.navigator!.context,
        builder: (_) => const AlertDialog(title: Text('New prompt')),
      ),
    );
    await tester.pumpAndSettle();
    gate.complete();
    await tester.pumpAndSettle();
    await closing;
    f.expectStillOpen();
    expect(find.text('New prompt'), findsOneWidget);
    await f.close(tester);
  });

  testWidgets('first close choice is still presented after setup saves', (
    tester,
  ) async {
    final f = _CloseFixture();
    await f.open(tester, background: null);
    final closing = f.request();
    await tester.pumpAndSettle();
    expect(f.host.saves, 2);
    expect(find.byType(OnboardingPage), findsNothing);
    expect(
      find.byKey(const Key('first-close-behavior-dialog')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('first-close-background')));
    await tester.pumpAndSettle();
    await closing;
    await f.expectShell(tester);
  });

  testWidgets(
    'unsaved setup can keep editing or explicitly discard on WM_CLOSE',
    (tester) async {
      final f = _CloseFixture();
      await f.open(tester);
      f.host.failSave = true;
      final first = f.request();
      await tester.pumpAndSettle();
      expect(find.text('进度尚未保存'), findsOneWidget);
      f.expectStillOpen(cancels: 0);
      await tester.tap(find.text('继续设置'));
      await tester.pumpAndSettle();
      await first;
      f.expectStillOpen();
      expect(f.host.saves, 2);
      final second = f.request();
      await tester.pumpAndSettle();
      expect(find.text('进度尚未保存'), findsOneWidget);
      await tester.tap(find.text('不保存并关闭'));
      await tester.pumpAndSettle();
      await second;
      expect(f.host.saves, 3);
      expect(f.lifecycle.cancelledCloseCount, 1);
      await f.expectShell(tester);
    },
  );

  testWidgets(
    'pending opening checkpoint and busy setup both cancel WM_CLOSE',
    (tester) async {
      final f = _CloseFixture();
      final opening = f.host.saveGate = Completer<void>();
      await f.open(tester);
      await f.request();
      f.expectStillOpen();
      expect(f.host.saves, 1);
      opening.complete();
      await tester.pumpAndSettle();
      final read = f.host.readGate = Completer<void>();
      final page = tester.widget<OnboardingPage>(find.byType(OnboardingPage));
      final refresh = page.controller.refresh();
      expect(page.controller.value.busy, isTrue);
      await f.request();
      f.expectStillOpen(cancels: 2);
      expect(f.host.saves, 1);
      read.complete();
      await tester.pumpAndSettle();
      await refresh;
      await f.close(tester);
    },
  );

  testWidgets('pending window close cancels WM_CLOSE without a second write', (
    tester,
  ) async {
    final f = _CloseFixture();
    await f.open(tester);
    final gate = f.host.saveGate = Completer<void>();
    final closing = f.queue.closeFirstUse();
    await tester.pump();
    await f.request();
    f.expectStillOpen();
    expect(f.host.saves, 2);
    gate.complete();
    await tester.pumpAndSettle();
    expect(await closing, isTrue);
    expect(f.host.saves, 2);
    expect(find.byType(OnboardingPage), findsNothing);
    expect(f.lifecycle.hideCount + f.lifecycle.exitCount, 0);
    await f.close(tester);
  });

  testWidgets(
    'other routes, dialogs over setup and explicit exit stay blocked',
    (tester) async {
      final f = _CloseFixture();
      await f.open(tester);
      await f.request(completelyExit: true);
      f.expectStillOpen();
      final navigator = f.queue.navigator!;
      unawaited(
        showDialog<void>(
          context: navigator.context,
          builder: (_) => const AlertDialog(title: Text('Blocking prompt')),
        ),
      );
      await tester.pumpAndSettle();
      await f.request();
      f.expectStillOpen(cancels: 2);
      expect(find.text('Blocking prompt'), findsOneWidget);
      expect(f.host.saves, 1);
      navigator.pop();
      await tester.pumpAndSettle();
      expect(await f.queue.closeFirstUse(), isTrue);
      await tester.pumpAndSettle();
      unawaited(
        navigator.push<void>(
          MaterialPageRoute(
            settings: const RouteSettings(name: '/first-use'),
            builder: (_) => const Scaffold(body: Text('Unrelated page')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await f.request();
      expect(f.lifecycle.cancelledCloseCount, 3);
      expect(f.lifecycle.hideCount + f.lifecycle.exitCount, 0);
      expect(find.text('Unrelated page'), findsOneWidget);
      expect(f.host.saves, 2);
      await f.close(tester);
    },
  );

  for (final (locale, label) in const [
    (Locale('zh', 'CN'), '保存进度并关闭'),
    (Locale('zh', 'TW'), '儲存進度並關閉'),
    (Locale('en', 'US'), 'Save progress and close'),
  ]) {
    testWidgets('first-use caption tooltip and close command in $locale', (
      tester,
    ) async {
      final queue = StartupPromptQueue();
      addTearDown(queue.dispose);
      final chrome = InMemoryWindowChrome();
      await _pump(
        tester,
        queue,
        locale: locale,
        home: Scaffold(
          body: FirstUseWindowBar(
            windowChrome: chrome,
            child: const SizedBox(),
          ),
        ),
      );
      final tooltip = find.byWidgetPredicate(
        (w) => w is StarBridgeTooltip && w.message == label,
      );
      expect(tooltip, findsOneWidget);
      await tester.tap(tooltip);
      expect(chrome.commands, ['close']);
    });
  }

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
        // The device no longer needs setup: the entry is gone, not greyed
        // (user 12-10).
        expect(button, findsNothing);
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
      expect(await queue.closeFirstUse(), isTrue);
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
        expect(await queue.closeFirstUse(), isTrue);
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
