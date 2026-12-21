import 'dart:io';

import 'package:flutter/material.dart';
import 'package:starbridge_flutter/app/routing/exit_application_intent.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart'
    show SuitePressable;
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences_module.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences_store.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/preferences/tray_click_preferences_store.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_segmented_control.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/settings/general_settings_page.dart';
import 'package:starbridge_flutter/features/settings/settings_models.dart';
import 'package:starbridge_flutter/features/settings/settings_page.dart';

import '../support/data_root_fixture.dart';

void main() {
  test(
    'tray preference follows a locator created after store construction',
    () async {
      final f = DataRootFixture();
      addTearDown(f.dispose);
      final source = f.oldFile('ui-tray-left-click');
      final store = TrayClickPreferencesStore(source, dataRoot: f.resolver);
      await store.write(TrayLeftClick.mainWindow);
      f.select();
      expect(await store.read(), TrayLeftClick.mainWindow);
      final choice = TrayLeftClick.values.firstWhere(
        (v) => v != TrayLeftClick.mainWindow,
      );
      await store.write(choice);
      expect(f.newFile('ui-tray-left-click').readAsStringSync(), choice.name);
      expect(source.readAsStringSync(), TrayLeftClick.mainWindow.name);
    },
  );

  testWidgets(
    'tray left-click choice defaults to the main window and updates',
    (tester) async {
      final preferences = InMemoryAppPreferences();
      addTearDown(preferences.dispose);
      await tester.pumpWidget(
        _app(GeneralSettingsPage(preferences: preferences)),
      );
      await tester.pumpAndSettle();

      final control = find.byWidgetPredicate(
        (widget) =>
            widget is StarBridgeSegmentedControl<TrayLeftClick> &&
            widget.controlKey == const Key('general-tray-left-click'),
      );
      expect(find.text('左键单击打开什么'), findsOneWidget);
      expect(
        tester.widget<StarBridgeSegmentedControl<TrayLeftClick>>(control).value,
        TrayLeftClick.mainWindow,
      );
      for (final (label, target) in [
        ('快捷卡', TrayLeftClick.quickCard),
        ('主窗口', TrayLeftClick.mainWindow),
      ]) {
        final option = find.descendant(of: control, matching: find.text(label));
        await tester.ensureVisible(option);
        await tester.pumpAndSettle();
        await tester.tap(option);
        await tester.pumpAndSettle();
        expect(preferences.projection.value.effective.trayLeftClick, target);
      }
    },
  );

  test(
    'tray left-click preference reloads independently of Host revisions',
    () async {
      final directory = await Directory.systemTemp.createTemp('tray-click-');
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/tray-click');
      final preferences = AppPreferencesModule(
        trayClickStore: TrayClickPreferencesStore(file),
      );
      addTearDown(preferences.dispose);
      await preferences.attachStore(const _RecoveredStore());
      expect(
        preferences.projection.value.effective.trayLeftClick,
        TrayLeftClick.mainWindow,
      );
      expect(
        await preferences.setTrayLeftClick(TrayLeftClick.quickCard),
        isTrue,
      );
      expect(preferences.projection.value.revision, 0);

      final reopened = AppPreferencesModule(
        trayClickStore: TrayClickPreferencesStore(file),
      );
      addTearDown(reopened.dispose);
      await reopened.attachStore(const _RecoveredStore());
      expect(
        reopened.projection.value.effective.trayLeftClick,
        TrayLeftClick.quickCard,
      );
      expect(await reopened.setTrayLeftClick(TrayLeftClick.mainWindow), isTrue);
      expect(
        await TrayClickPreferencesStore(file).read(),
        TrayLeftClick.mainWindow,
      );
    },
  );
  testWidgets('general shortcuts delegate to runtime and shell owners', (
    tester,
  ) async {
    final preferences = InMemoryAppPreferences();
    addTearDown(preferences.dispose);
    var exits = 0;
    String? destination;
    await tester.pumpWidget(
      _app(
        Actions(
          actions: {
            ExitApplicationIntent: CallbackAction<ExitApplicationIntent>(
              onInvoke: (_) {
                exits++;
                return null;
              },
            ),
            OpenDestinationIntent: CallbackAction<OpenDestinationIntent>(
              onInvoke: (intent) {
                destination = intent.route;
                return null;
              },
            ),
          },
          child: GeneralSettingsPage(preferences: preferences),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final exit = find.byKey(const Key('general-exit-application'));
    await tester.ensureVisible(exit);
    await tester.pumpAndSettle();
    await tester.tap(exit);
    expect(exits, 1);
    final overlay = find.byKey(const Key('settings-row-general-overlay-link'));
    await tester.ensureVisible(overlay);
    await tester.pumpAndSettle();
    await tester.tap(overlay);
    expect(destination, '/overlay');
  });
  testWidgets('data records contains only local data entries', (tester) async {
    final preferences = InMemoryAppPreferences();
    addTearDown(preferences.dispose);
    await tester.pumpWidget(
      _app(
        GeneralSettingsPage(
          preferences: preferences,
          section: SettingsSection.dataRecords,
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final id in ['local-data-management', 'local-data-storage']) {
      expect(find.byKey(Key('settings-capability-$id')), findsOneWidget);
    }
    for (final id in ['entitlement-redemption', 'application-updates']) {
      expect(find.byKey(Key('settings-capability-$id')), findsNothing);
    }
    for (final title in [
      '兑换',
      '兑换码与权益',
      '应用信息',
      '应用更新',
      '查看当前版本',
      '关于应用',
      '游戏内浮层',
    ]) {
      expect(find.text(title), findsNothing);
    }
    expect(find.byKey(const Key('client-version-open')), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('real device choices are interactive and use accepted previews', (
    tester,
  ) async {
    final preferences = InMemoryAppPreferences();
    addTearDown(preferences.dispose);
    await tester.pumpWidget(
      _app(
        GeneralSettingsPage(
          preferences: preferences,
          section: SettingsSection.personalization,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('个性化'), findsOneWidget);
    expect(find.byKey(const Key('general-appearance-dark')), findsOneWidget);
    expect(find.byKey(const Key('general-appearance-light')), findsOneWidget);

    await tester.tap(find.byKey(const Key('general-appearance-light')));
    await tester.pump();
    expect(
      preferences.projection.value.effective.appearanceMode,
      AppearanceMode.light,
    );

    final reduceMotion = find.byKey(const Key('general-reduce-motion'));
    await tester.ensureVisible(reduceMotion);
    await tester.pumpAndSettle();
    await tester.tap(reduceMotion);
    await tester.pump();
    expect(
      preferences.projection.value.effective.motionPreference,
      MotionPreference.reduce,
    );

    // 节日外观默认开，关掉后立刻生效。
    expect(preferences.projection.value.effective.holidayAppearance, isTrue);
    expect(find.text('节日外观'), findsOneWidget);
    final holiday = find.byKey(const Key('general-holiday-appearance'));
    await tester.ensureVisible(holiday);
    await tester.pumpAndSettle();
    await tester.tap(holiday);
    await tester.pump();
    expect(preferences.projection.value.effective.holidayAppearance, isFalse);

    // 性能模式默认关（用户 11-10），打开后立刻生效。
    expect(preferences.projection.value.effective.performanceMode, isFalse);
    expect(find.text('性能模式'), findsOneWidget);
    final performance = find.byKey(const Key('general-performance-mode'));
    await tester.ensureVisible(performance);
    await tester.pumpAndSettle();
    await tester.tap(performance);
    await tester.pump();
    expect(preferences.projection.value.effective.performanceMode, isTrue);

    // 读取自己的血量在"屏幕读取"分类里（screen_reading_settings_page_test），通用设置里不再出现。
    expect(find.byKey(const Key('general-read-own-health')), findsNothing);

    await tester.pumpWidget(
      _app(GeneralSettingsPage(preferences: preferences)),
    );
    await tester.pumpAndSettle();
    final launch = find.byKey(const Key('general-launch-at-startup'));
    await tester.ensureVisible(launch);
    await tester.pumpAndSettle();
    expect(launch, findsOneWidget);
    await tester.tap(launch);
    await tester.pumpAndSettle();
    expect(
      preferences
          .projection
          .value
          .effective
          .applicationBehavior
          .launchAtStartup,
      isTrue,
    );

    final closeBehavior = find.byKey(const Key('general-close-behavior'));
    await tester.tap(
      find.descendant(of: closeBehavior, matching: find.text('进入系统托盘')),
    );
    await tester.pumpAndSettle();
    expect(
      preferences
          .projection
          .value
          .effective
          .applicationBehavior
          .keepRunningInBackground,
      isTrue,
    );

    final startupBehavior = find.byKey(const Key('general-startup-behavior'));
    await tester.tap(
      find.descendant(of: startupBehavior, matching: find.text('进入系统托盘')),
    );
    await tester.pumpAndSettle();
    expect(
      preferences.projection.value.effective.applicationBehavior.startMinimized,
      isTrue,
    );

    await tester.ensureVisible(launch);
    await tester.pumpAndSettle();
    await tester.tap(launch);
    await tester.pumpAndSettle();
    expect(
      preferences.projection.value.effective.applicationBehavior.startMinimized,
      isTrue,
    );
    expect(
      tester
          .widget<StarBridgeSegmentedControl<bool>>(
            find.byWidgetPredicate(
              (w) =>
                  w is StarBridgeSegmentedControl<bool> &&
                  w.controlKey == const Key('general-startup-behavior'),
            ),
          )
          .onChanged,
      isNull,
    );
    await tester.tap(launch);
    await tester.pumpAndSettle();
    expect(
      preferences.projection.value.effective.applicationBehavior.startMinimized,
      isTrue,
    );

    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'production settings navigation keeps real and reserved sections',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final preferences = InMemoryAppPreferences();
      addTearDown(preferences.dispose);
      await tester.pumpWidget(
        _app(
          SettingsPage(
            initialSection: SettingsSection.generalData,
            accountAndIdentityBuilder: (_) => const Text('account'),
            generalDataBuilder: (_) =>
                GeneralSettingsPage(preferences: preferences),
            syncPrivacyBuilder: (_) => const Text('privacy'),
            notificationsBuilder: (_) => const Text('notifications'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('settings-section-accountIdentity')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('settings-section-generalData')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('settings-section-aboutLegal')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('settings-section-syncPrivacy')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('settings-section-notifications')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('settings-section-diagnostics')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('settings-section-syncPrivacy')));
      await tester.pumpAndSettle();

      expect(find.text('privacy'), findsOneWidget);
      expect(find.byType(Switch), findsNothing);
    },
  );

  testWidgets('corrupt preference recovery is visible without blocking edits', (
    tester,
  ) async {
    final preferences = AppPreferencesModule(
      systemLocales: const [Locale('zh', 'CN')],
    );
    addTearDown(preferences.dispose);
    await preferences.attachStore(const _RecoveredStore());
    await tester.pumpWidget(
      _app(
        GeneralSettingsPage(
          preferences: preferences,
          section: SettingsSection.personalization,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('设置文件已损坏'), findsOneWidget);
    final light = tester.widget<SuitePressable>(
      find.byKey(const Key('general-appearance-light')),
    );
    expect(light.onActivate, isNotNull);
  });

  testWidgets('a retained preference read failure offers an explicit retry', (
    tester,
  ) async {
    final preferences = AppPreferencesModule(
      systemLocales: const [Locale('zh', 'CN')],
    );
    addTearDown(preferences.dispose);
    await preferences.attachStore(const _RecoveredStore());
    final recoveringStore = _RecoveringReadStore();
    await preferences.attachStore(recoveringStore);
    await tester.pumpWidget(
      _app(
        GeneralSettingsPage(
          preferences: preferences,
          section: SettingsSection.personalization,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('general-settings-retry')), findsOneWidget);
    final lightBeforeRetry = tester.widget<SuitePressable>(
      find.byKey(const Key('general-appearance-light')),
    );
    expect(lightBeforeRetry.onActivate, isNull);

    await tester.tap(find.byKey(const Key('general-settings-retry')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('general-settings-retry')), findsNothing);
    final lightAfterRetry = tester.widget<SuitePressable>(
      find.byKey(const Key('general-appearance-light')),
    );
    expect(lightAfterRetry.onActivate, isNotNull);
  });
}

Widget _app(Widget home) {
  final tokens = StyleRegistry()
      .resolve(AppPreferences.defaults.designStyleId, AppearanceMode.dark)
      .tokens;
  return MaterialApp(
    locale: const Locale('zh', 'CN'),
    supportedLocales: AppStrings.runtimeSupportedLocales(),
    localizationsDelegates: const [
      AppStringsDelegate(),
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    theme: buildStarBridgeTheme(tokens, const Locale('zh', 'CN')),
    home: Scaffold(body: home),
  );
}

final class _RecoveredStore implements AppPreferencesStore {
  const _RecoveredStore();

  @override
  Future<AppPreferencesReadResult> read() async {
    return const AppPreferencesReadResult(
      values: StoredAppPreferences(
        localeOverride: Locale('zh', 'CN'),
        appearanceMode: AppearanceMode.dark,
        motionPreference: MotionPreference.followSystem,
      ),
      revision: 0,
      source: AppPreferencesSource.recoveredDefaults,
    );
  }

  @override
  Future<AppPreferencesReadResult> update(
    AppPreferencesPatch patch, {
    required int expectedRevision,
  }) async {
    return AppPreferencesReadResult(
      values: (await read()).values.apply(patch),
      revision: expectedRevision + 1,
      source: AppPreferencesSource.stored,
    );
  }

  @override
  void dispose() {}
}

final class _RecoveringReadStore implements AppPreferencesStore {
  var _attempt = 0;

  @override
  Future<AppPreferencesReadResult> read() async {
    _attempt++;
    if (_attempt == 1) {
      throw const AppPreferencesStoreException(
        AppPreferencesFailure.readFailed,
        retryable: true,
      );
    }
    return const AppPreferencesReadResult(
      values: StoredAppPreferences(
        localeOverride: Locale('zh', 'CN'),
        appearanceMode: AppearanceMode.dark,
        motionPreference: MotionPreference.followSystem,
      ),
      revision: 3,
      source: AppPreferencesSource.stored,
    );
  }

  @override
  Future<AppPreferencesReadResult> update(
    AppPreferencesPatch patch, {
    required int expectedRevision,
  }) async {
    throw StateError('Update should not run during the retry test.');
  }

  @override
  void dispose() {}
}
