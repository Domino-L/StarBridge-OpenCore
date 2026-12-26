import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_controller.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_copy.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_models.dart';
import 'package:starbridge_flutter/features/account/sign_in_verification.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_page.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_progress.dart';
import 'package:starbridge_flutter/features/onboarding/device_review_controller.dart';
import 'package:starbridge_flutter/features/onboarding/device_review_port.dart';
import 'package:starbridge_flutter/features/onboarding/local_statistics_controller.dart';
import 'package:starbridge_flutter/features/onboarding/local_history_controller.dart';
import 'package:starbridge_flutter/features/onboarding/app_behavior_choice_controller.dart';
import 'package:starbridge_flutter/features/onboarding/native_overlay_check_controller.dart';
import 'package:starbridge_flutter/features/onboarding/online_review_controller.dart';

import 'package:starbridge_flutter/features/game_log/game_telemetry_port.dart';

import '../account/login_firstuse_harness.dart' show FakeSignInVerification;
import 'compact_setup_test.dart' show ReadOnlyTelemetry;
import 'onboarding_test_support.dart';

Future<OnboardingController> pumpSetup(
  WidgetTester tester, {
  OnboardingStep step = OnboardingStep.welcome,
  OnboardingMode? mode,
  OnboardingFacts? observation,
  FakeOnboardingPort? port,
  Locale locale = const Locale('zh', 'CN'),
  AppearanceMode appearance = AppearanceMode.dark,
  double scale = 1,
  VoidCallback? onClose,
  AppBehaviorChoiceController? appBehavior,
  DeviceReviewController? deviceReview,
  Future<void> Function(DeviceReviewSection)? editDeviceSettings,
  LocalStatisticsController? localStatistics,
  LocalHistoryController? localHistory,
  NativeOverlayCheckController? nativeOverlay,
  OnlineReviewController? onlineReview,
  GameTelemetryPort? telemetry,
  bool twoStepSetup = false,
  Future<String?> Function()? setupSignIn,
  FakeSignInVerification? verification,
}) async {
  final fake =
      port ??
      FakeOnboardingPort(
        observation ?? facts(confirmed: step == OnboardingStep.mode),
      );
  if (mode == OnboardingMode.online && !fake.facts.onlineSetupPending) {
    await fake.execute(
      OnboardingAction.applyMode,
      OnboardingCheckpoint(mode: mode),
    );
    fake.actions.clear();
  }
  fake.restored = OnboardingCheckpoint(
    step: step,
    mode: mode,
    sourceKey: fake.facts.sourceKey,
    evidenceKey: fake.facts.evidenceKey,
  );
  final controller = OnboardingController(
    fake,
    twoStepSetup: twoStepSetup,
    skipWelcomeIntro: twoStepSetup,
  );
  addTearDown(controller.dispose);
  final tokens = FutureRestraintStyle.resolve(appearance);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildStarBridgeTheme(tokens, locale),
      locale: locale,
      supportedLocales: const [
        Locale('zh', 'CN'),
        Locale('zh', 'TW'),
        Locale('en', 'US'),
      ],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (_, child) => SignInVerificationScope(
        prepare: verification?.prepare,
        child: child!,
      ),
      home: MediaQuery(
        data: MediaQueryData(
          size: tester.view.physicalSize,
          disableAnimations: true,
          textScaler: TextScaler.linear(scale),
        ),
        child: RepaintBoundary(
          key: const Key('onboarding-capture'),
          child: OnboardingPage(
            controller: controller,
            onClose: onClose ?? () {},
            appBehavior: appBehavior,
            deviceReview: deviceReview,
            editDeviceSettings: editDeviceSettings,
            localStatistics: localStatistics,
            localHistory: localHistory,
            nativeOverlay: nativeOverlay,
            onlineReview: onlineReview,
            setupSignIn: setupSignIn,
            telemetry: telemetry,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return controller;
}

void main() {
  for (final logReady in [true, false]) {
    testWidgets('two-step log with no candidates (logReady=$logReady)', (
      tester,
    ) async {
      final observation = facts(logReady: logReady, source: 'fixture-live-h05');
      expect(observation.logCandidates, isNull);
      final controller = await pumpSetup(
        tester,
        step: OnboardingStep.log,
        observation: observation,
        twoStepSetup: true,
      );
      expect(controller.value.step, OnboardingStep.log);
      expect(controller.value.facts.sourceKey, 'fixture-live-h05');
      expect(find.text('日志已选择'), logReady ? findsWidgets : findsNothing);
      expect(
        find.text('日志检查尚未完成，请重新检查。'),
        logReady ? findsNothing : findsOneWidget,
      );
    });
  }

  testWidgets('two-step sign-in shows a reason and can retry', (tester) async {
    final port = FakeOnboardingPort(
      facts(confirmed: false, signedIn: false, onlineReviewed: false),
    );
    var attempts = 0;
    final controller = await pumpSetup(
      tester,
      port: port,
      twoStepSetup: true,
      setupSignIn: () async =>
          ++attempts == 1 ? 'firstUse.identity_mismatch' : null,
    );
    await tester.tap(find.byKey(const Key('onboarding-next')));
    await tester.pumpAndSettle();
    final signIn = find.byKey(const Key('onboarding-sign-in'));
    expect(
      find.descendant(of: signIn, matching: find.text('使用 SCM 账号登录')),
      findsOneWidget,
    );
    await tester.tap(signIn);
    await tester.pumpAndSettle();
    expect(find.textContaining('firstUse.identity_mismatch'), findsOneWidget);
    expect(port.finishes, 0);
    await tester.tap(signIn);
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(controller.value.completed, isTrue);
  });

  testWidgets('two-step sign-in verifies the game identity and continues', (
    tester,
  ) async {
    final port = FakeOnboardingPort(
      facts(confirmed: false, signedIn: false, onlineReviewed: false),
    );
    final verification = FakeSignInVerification();
    var attempts = 0;
    final controller = await pumpSetup(
      tester,
      port: port,
      twoStepSetup: true,
      verification: verification,
      setupSignIn: () async =>
          ++attempts == 1 ? 'firstUse.verification_required' : null,
    );
    await tester.tap(find.byKey(const Key('onboarding-next')));
    await tester.pumpAndSettle();
    final verify = find.byKey(const Key('onboarding-verify-identity'));
    expect(verify, findsNothing);
    await tester.tap(find.byKey(const Key('onboarding-sign-in')));
    await tester.pumpAndSettle();
    expect(find.textContaining('还没有绑定游戏身份'), findsOneWidget);

    // Nothing held by the Host: say so, never a silent button.
    verification.held = false;
    await tester.tap(verify);
    await tester.pumpAndSettle();
    expect(find.text('暂时打不开身份验证，请重新检查后再试。'), findsOneWidget);
    expect(attempts, 1);

    verification.held = true;
    await tester.tap(verify);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('game-identity-primary')));
    await tester.pumpAndSettle();
    expect(verification.handles, ['Pilot-Example']);
    expect(attempts, 2);
    expect(controller.value.completed, isTrue);
  });

  testWidgets('a verified sign-in still stops at the telemetry step', (
    tester,
  ) async {
    final telemetry = ReadOnlyTelemetry();
    addTearDown(telemetry.state.dispose);
    final port = FakeOnboardingPort(
      facts(confirmed: false, signedIn: false, onlineReviewed: false),
    );
    var attempts = 0;
    final controller = await pumpSetup(
      tester,
      port: port,
      twoStepSetup: true,
      telemetry: telemetry,
      verification: FakeSignInVerification(),
      setupSignIn: () async =>
          ++attempts == 1 ? 'firstUse.verification_required' : null,
    );
    await tester.tap(find.byKey(const Key('onboarding-next')));
    await tester.pumpAndSettle();
    expect(find.text('第 2 步，共 3 步'), findsOneWidget);
    await tester.tap(find.byKey(const Key('onboarding-sign-in')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('onboarding-verify-identity')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('game-identity-primary')));
    await tester.pumpAndSettle();

    expect(attempts, 2);
    expect(find.text('第 3 步，共 3 步'), findsOneWidget);
    expect(port.finishes, 0);
    expect(controller.value.completed, isFalse);
    await tester.tap(find.byKey(const Key('onboarding-next')));
    await tester.pumpAndSettle();
    expect(port.finishes, 1);
    expect(controller.value.completed, isTrue);
  });

  testWidgets('two-step sign-in names the SCM block once', (tester) async {
    await pumpSetup(
      tester,
      port: FakeOnboardingPort(
        facts(confirmed: false, signedIn: false, onlineReviewed: false),
      ),
      twoStepSetup: true,
      setupSignIn: () async => 'account.scm_unreachable',
    );
    await tester.tap(find.byKey(const Key('onboarding-next')));
    await tester.pumpAndSettle();
    final signIn = find.byKey(const Key('onboarding-sign-in'));
    await tester.tap(signIn);
    await tester.pumpAndSettle();
    expect(find.textContaining('SCM 服务器暂时无法访问，请稍后再试。'), findsOneWidget);
    const copy = OnboardingCopy(Locale('zh', 'CN'));
    for (final key in const [
      'error',
      'unavailable',
      'signInNotConfirmed',
      'signInAccountUnreachable',
      'signInInstallFailed',
    ]) {
      expect(find.textContaining(copy.text(key)), findsNothing, reason: key);
    }
    expect(
      find.descendant(of: signIn, matching: find.text(copy.text('retry'))),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  for (final hasLog in [false, true]) {
    testWidgets('two-step setup completes with log selected: $hasLog', (
      tester,
    ) async {
      final port = FakeOnboardingPort(
        facts(
          logReady: hasLog,
          confirmed: false,
          localReady: false,
          signedIn: false,
          onlineReviewed: false,
        ),
      );
      final controller = await pumpSetup(
        tester,
        port: port,
        twoStepSetup: true,
      );
      expect(find.text('第 1 步，共 2 步'), findsOneWidget);
      expect(
        tester.getBottomLeft(find.text('第 1 步，共 2 步')).dy,
        lessThan(tester.getTopLeft(find.text('连接你的游戏日志')).dy),
      );
      final next = find.byKey(const Key('onboarding-next'));
      final skip = find.byKey(const Key('onboarding-skip-log'));
      expect(
        find.descendant(
          of: find.byKey(const Key('onboarding-scroll')),
          matching: skip,
        ),
        findsNothing,
      );
      expect(tester.getRect(next).top, lessThan(tester.getRect(skip).bottom));
      expect(tester.getRect(skip).top, lessThan(tester.getRect(next).bottom));
      expect(tester.getCenter(skip).dx, lessThan(tester.getCenter(next).dx));
      final logAction = hasLog ? next : skip;
      await tester.ensureVisible(logAction);
      await tester.tap(logAction);
      await tester.pumpAndSettle();
      expect(find.text('第 2 步，共 2 步'), findsOneWidget);
      expect(
        tester.getBottomLeft(find.text('第 2 步，共 2 步')).dy,
        lessThan(tester.getTopLeft(find.text('登录账号')).dy),
      );
      expect(skip, findsNothing);
      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(port.finishes, 1);
      expect(controller.value.completed, isTrue);
      expect(port.actions, isNot(contains(OnboardingAction.confirmHandle)));
      expect(
        port.actions,
        isNot(contains(OnboardingAction.reviewLocalSettings)),
      );
    });
  }

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final font in <String, String>{
      'Source Sans 3': 'assets/fonts/SourceSans3VF-Upright.ttf',
      'Saira': 'assets/fonts/Saira-VF.ttf',
      'Rajdhani': 'assets/fonts/Rajdhani-SemiBold.ttf',
      'Source Han Sans CN': 'assets/fonts/SourceHanSansCN-VF.ttf',
    }.entries) {
      await (FontLoader(font.key)..addFont(rootBundle.load(font.value))).load();
    }
  });

  testWidgets('stored profile explains its non-live meaning at narrow width', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await pumpSetup(
      tester,
      step: OnboardingStep.identity,
      mode: OnboardingMode.local,
      observation: facts(
        origin: OnboardingEvidenceOrigin.confirmedLocal,
        confirmed: true,
        signedIn: false,
        matched: false,
      ),
      scale: 1.6,
    );
    expect(find.text('已确认的本机档案'), findsOneWidget);
    expect(find.text('游戏退出后，档案仍会保留。这不是当前游戏状态，也不会开启共享。'), findsOneWidget);
    expect(find.text('当前日志'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final locale in [
    const Locale('zh', 'CN'),
    const Locale('zh', 'TW'),
    const Locale('en', 'US'),
  ]) {
    for (final width in [320.0, 1280.0]) {
      testWidgets('${locale.toLanguageTag()} $width mode fits large text', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await pumpSetup(
          tester,
          step: OnboardingStep.mode,
          locale: locale,
          scale: 1.6,
        );
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('onboarding-next')), findsOneWidget);
        expect(find.byKey(const Key('onboarding-close')), findsOneWidget);
      });
    }
  }

  testWidgets('retired mode chooser cannot trigger a login request', (
    tester,
  ) async {
    final port = FakeOnboardingPort(facts(signedIn: false, confirmed: true));
    final c = await pumpSetup(tester, step: OnboardingStep.mode, port: port);
    expect(find.byKey(const Key('onboarding-mode-local')), findsNothing);
    expect(find.byKey(const Key('onboarding-mode-online')), findsNothing);
    await tester.pump();
    expect(c.value.mode, isNull);
    await tester.tap(find.byKey(const Key('onboarding-next')));
    await tester.pump();
    expect(c.value.step, OnboardingStep.mode);
    expect(c.value.mode, isNull);
    expect(port.actions, isEmpty);
  });

  testWidgets(
    'missing Handle exposes mandatory game step without manual input',
    (tester) async {
      await pumpSetup(
        tester,
        step: OnboardingStep.identity,
        mode: OnboardingMode.local,
        observation: facts(evidence: OnboardingEvidence.missing),
      );
      expect(find.text('没有找到可用 Handle，请进入一次游戏'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('onboarding-next')))
            .onPressed,
        isNull,
      );
    },
  );

  testWidgets('partial scan is not a mandatory-game conclusion', (
    tester,
  ) async {
    await pumpSetup(
      tester,
      step: OnboardingStep.identity,
      mode: OnboardingMode.local,
      observation: facts(
        evidence: OnboardingEvidence.missing,
        scopeChecked: false,
      ),
    );
    expect(find.text('日志检查尚未完成，请重新检查。'), findsOneWidget);
    expect(find.text('没有找到可用 Handle，请进入一次游戏'), findsNothing);
  });

  testWidgets('close waits for saved progress without claiming completion', (
    tester,
  ) async {
    var closes = 0;
    final port = FakeOnboardingPort(
      facts(evidence: OnboardingEvidence.missing),
    );
    final c = await pumpSetup(
      tester,
      step: OnboardingStep.identity,
      mode: OnboardingMode.local,
      port: port,
      onClose: () => closes++,
    );
    expect(find.byKey(const Key('onboarding-close')), findsOneWidget);
    await tester.tap(find.byKey(const Key('onboarding-close')));
    await tester.pumpAndSettle();
    expect(port.saves, 1);
    expect(closes, 1);
    expect(c.value.completed, false);
  });

  testWidgets('failed save requires explicit close without saving', (
    tester,
  ) async {
    var closes = 0;
    final port = FakeOnboardingPort(facts())..saveReceipt = false;
    await pumpSetup(tester, port: port, onClose: () => closes++);
    await tester.tap(find.byKey(const Key('onboarding-close')));
    await tester.pumpAndSettle();
    expect(find.text('进度尚未保存'), findsOneWidget);
    expect(closes, 0);
    await tester.tap(find.text('继续设置'));
    await tester.pumpAndSettle();
    expect(closes, 0);
    await tester.tap(find.byKey(const Key('onboarding-close')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('不保存并关闭'));
    await tester.pumpAndSettle();
    expect(closes, 1);
  });

  testWidgets('online page keeps sharing and inheritance separate', (
    tester,
  ) async {
    await pumpSetup(
      tester,
      step: OnboardingStep.online,
      mode: OnboardingMode.online,
      observation: facts(confirmed: true, onlineReviewed: false),
    );
    expect(find.text('共享由你决定，暂不开启也可以完成设置。'), findsOneWidget);
    expect(find.text('资料继承需单独预览和确认，不会自动合并或覆盖。'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('onboarding-next')))
          .onPressed,
      isNull,
    );
  });

  testWidgets('retired mode chooser has no keyboard controls', (tester) async {
    final port = FakeOnboardingPort(facts(signedIn: false, confirmed: true));
    final c = await pumpSetup(tester, step: OnboardingStep.mode, port: port);
    expect(find.byKey(const Key('onboarding-mode-local')), findsNothing);
    expect(find.byKey(const Key('onboarding-mode-online')), findsNothing);
    for (final key in [
      LogicalKeyboardKey.arrowLeft,
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.space,
      LogicalKeyboardKey.enter,
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pump();
      expect(c.value.mode, isNull);
      expect(c.value.step, OnboardingStep.mode);
    }
    expect(port.actions, isEmpty);
  });

  for (final (kind, step) in [
    for (final kind in OnboardingProgressKind.values)
      for (final step in [OnboardingStep.mode, OnboardingStep.summary])
        (kind, step),
  ]) {
    testWidgets('$kind at $step omits the legacy mode stage', (tester) async {
      final view = OnboardingView(step: step, mode: OnboardingMode.online);
      expect(view.visibleSteps, const [
        OnboardingStep.welcome,
        OnboardingStep.log,
        OnboardingStep.identity,
        OnboardingStep.local,
        OnboardingStep.online,
        OnboardingStep.verify,
        OnboardingStep.summary,
      ]);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildStarBridgeTheme(
            FutureRestraintStyle.resolve(AppearanceMode.dark),
            const Locale('en', 'US'),
          ),
          home: Scaffold(
            body: OnboardingProgress(
              kind: kind,
              view: view,
              copy: const OnboardingCopy(Locale('en', 'US')),
              // Even callers passing host navigation steps cannot show mode.
              steps: view.steps,
            ),
          ),
        ),
      );
      expect(find.byKey(const Key('onboarding-stage-mode')), findsNothing);
      for (final stage in view.visibleSteps) {
        expect(
          find.byKey(ValueKey('onboarding-stage-${stage.name}')),
          findsOneWidget,
        );
      }
      expect(find.text(''), findsNothing);
      if (kind == OnboardingProgressKind.bar) {
        const copy = OnboardingCopy(Locale('en', 'US'));
        final current = step == OnboardingStep.mode
            ? OnboardingStep.local
            : step;
        expect(
          find.text(
            copy
                .text('progress.where')
                .replaceAll('{n}', '${view.visibleSteps.indexOf(current) + 1}')
                .replaceAll('{total}', '${view.visibleSteps.length}')
                .replaceAll('{name}', copy.step(current)),
          ),
          findsOneWidget,
        );
      }
      expect(tester.takeException(), isNull);
    });
  }

  for (final stage in OnboardingStep.values) {
    testWidgets('${stage.name} fits at 320 with 160% text', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await pumpSetup(
        tester,
        step: stage,
        mode: stage == OnboardingStep.welcome ? null : OnboardingMode.online,
        observation: facts(confirmed: true),
        scale: 1.6,
      );
      await tester.drag(
        find.byKey(const Key('onboarding-scroll')),
        const Offset(0, -1000),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  for (final capture
      in <String, (OnboardingStep, OnboardingMode?, OnboardingFacts)>{
        'identity-dark': (
          OnboardingStep.identity,
          OnboardingMode.local,
          facts(),
        ),
        'wait-for-game-dark': (
          OnboardingStep.identity,
          OnboardingMode.local,
          facts(evidence: OnboardingEvidence.missing),
        ),
        'summary-light': (
          OnboardingStep.summary,
          OnboardingMode.local,
          facts(confirmed: true),
        ),
      }.entries) {
    testWidgets('preview ${capture.key}', (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await pumpSetup(
        tester,
        step: capture.value.$1,
        mode: capture.value.$2,
        observation: capture.value.$3,
        appearance: capture.key.endsWith('light')
            ? AppearanceMode.light
            : AppearanceMode.dark,
      );
      if (!const bool.fromEnvironment('STARBRIDGE_PUBLIC_SOURCE')) {
        if (capture.key == 'identity-dark') {
          // This isolated update is the first page to decode brand assets.
          // pumpAndSettle can finish before asynchronous image decoding.
          await tester.runAsync(() async {
            final capture = find.byKey(const Key('onboarding-capture'));
            final context = tester.element(capture);
            for (final image in tester.widgetList<Image>(
              find.descendant(of: capture, matching: find.byType(Image)),
            )) {
              await precacheImage(image.image, context);
            }
          });
          await tester.pumpAndSettle();
        }
        await expectLater(
          find.byKey(const Key('onboarding-capture')),
          matchesGoldenFile('goldens/${capture.key}.png'),
        );
      }
    });
  }

  test('copy defines all stages in three locales', () {
    for (final locale in [
      const Locale('zh', 'CN'),
      const Locale('zh', 'TW'),
      const Locale('en', 'US'),
    ]) {
      final copy = OnboardingCopy(locale);
      for (final stage in OnboardingStep.values.where(
        (step) => step != OnboardingStep.mode,
      )) {
        expect(copy.step(stage), isNotEmpty);
        expect(copy.title(stage), isNotEmpty);
        expect(copy.description(stage), isNotEmpty);
      }
    }
  });
}
