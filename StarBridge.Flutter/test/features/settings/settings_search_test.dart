import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/localization/settings_v2_strings.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/routing/local_records_entry.dart';
import 'package:starbridge_flutter/app/shell/navigation_sidebar_preference.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/features/chat_bubble_appearance/bridge_chat_bubble_appearance.dart';
import 'package:starbridge_flutter/features/chat_bubble_appearance/chat_bubble_equipment.dart';
import 'package:starbridge_flutter/features/gameplay_time/gameplay_time_controller.dart';
import 'package:starbridge_flutter/features/local_records/local_records_port.dart';
import 'package:starbridge_flutter/features/local_records/local_records_settings.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_packs.dart';
import 'package:starbridge_flutter/features/settings/general_settings_page.dart';
import 'package:starbridge_flutter/features/settings/help_support_settings_page.dart';
import 'package:starbridge_flutter/features/settings/scm_route_port.dart';
import 'package:starbridge_flutter/features/settings/settings_feature.dart';
import 'package:starbridge_flutter/features/settings/settings_models.dart';
import 'package:starbridge_flutter/features/settings/settings_page.dart';
import 'package:starbridge_flutter/features/settings/v2/settings_layout.dart';
import 'package:starbridge_flutter/features/settings/v2/settings_search_index.dart';
import 'package:starbridge_flutter/features/settings/v2/settings_search_results.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';
import 'package:starbridge_flutter/shared/guide/guide_controller.dart';
import 'package:starbridge_flutter/shared/guide/guide_scope.dart';
import 'package:starbridge_flutter/shared/guide/guide_state.dart';

import '../daily_sign/daily_sign_fakes.dart';
import '../gameplay_time/gameplay_time_test.dart' as gameplay;
import '../personal_profile/profile_wallpaper_packs_test.dart'
    show FakeWallpaperPacks;
import 'settings_entry_test.dart' show app;

// Conditional targets are intentionally indexed even when their Host capability
// is absent. The complete harness below supplies each condition; no silent skips.
const conditionalRows = <String, String>{
  'general-sidebar-hover-peek': 'NavigationSidebarPreferenceScope present',
  'settings-scm-route-mode': 'ScmRoutePort present',
  'guide-settings': 'GuideScope with available GuideState',
  'settings-chat-bubble': 'ChatBubbleEquipmentScope with equip capability',
  'general-interaction-style': 'OfficialClientProfile.advancedInteractions',
  'gameplay-time-record-switch': 'GameplayTimeController present',
  'gameplay-time-total': 'GameplayTimeController with non-null seconds',
  'gameplay-time-account-total': 'GameplayTimeController present',
  'gameplay-time-explanation':
      'GameplayTimeController; More expanded or search target',
  'gameplay-history': 'historySupported; More expanded or search target',
  'gameplay-reset': 'resetSupported; More expanded or search target',
  'local-records-switch': 'localRecordsBuilder; supported LocalRecordsPort',
  'open-local-records':
      'localRecordsBuilder and available LocalRecordsEntryScope',
  'wallpaper-storage': 'available ProfileWallpaperScope',
  'settings-wallpaper-line': 'available ProfileWallpaperScope',
  'settings-wallpaper-auto-pack': 'available ProfileWallpaperScope',
};

final class _Records implements LocalRecordsPort {
  final changes = StreamController<void>.broadcast(sync: true);
  @override
  int get generation => 1;
  @override
  Stream<void> get ownerChanges => changes.stream;
  @override
  bool get supported => true;
  @override
  Future<LocalRecordsSettings> settings() async => const LocalRecordsSettings(
    enabled: true,
    gameplayConsent: true,
    noticePending: false,
  );
  @override
  Future<LocalRecordsSettings> setEnabled(bool enabled) => settings();
  @override
  Future<void> noticeShown(int generation) async {}
  @override
  Future<LocalRecordsSummary> summary({DateTimeRangeSelection? range}) async =>
      const LocalRecordsSummary(LocalRecordsState.empty);
  @override
  Future<LocalRecordsImport> import(LocalRecordsImportAction action) async =>
      const LocalRecordsImport(running: false);
}

final class _Route implements ScmRoutePort {
  ScmRouteStatus status = const ScmRouteStatus(
    mode: ScmRouteMode.auto,
    active: ScmRouteActive.domestic,
    reason: null,
    restartRequired: false,
  );
  @override
  Future<ScmRouteStatus> read() async => status;
  @override
  Future<ScmRouteStatus> save(ScmRouteMode mode) async => status;
}

final class _GuidePort implements GuideStatePort {
  @override
  bool get supported => true;
  @override
  Future<GuideState> read() async =>
      const GuideState(available: true, eligible: true, seen: {'tip.fleet'});
  @override
  Future<GuideState> update(List<GuideOp> ops) => read();
}

Future<void> pumpSearch(
  WidgetTester tester, {
  SettingsSection initial = SettingsSection.generalData,
  Locale locale = const Locale('zh', 'CN'),
  Future<bool> Function(BuildContext)? privacyGuard,
  Future<bool> Function(BuildContext)? notificationsGuard,
  bool importedHistory = false,
}) async {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final preferences = InMemoryAppPreferences();
  final harness = gameplay.Harness(resetSupported: true);
  final records = _Records();
  final sidebar = NavigationSidebarPreference(null);
  final host = DailySignTestHost((_) => {'schemaVersion': 1, 'slots': []});
  host.session.acceptHostCapabilities([
    BridgeChatBubbleAppearance.readCapability,
    BridgeChatBubbleAppearance.equipCapability,
  ]);
  final equipment = ChatBubbleEquipment(
    BridgeChatBubbleAppearance(host.session),
  )..setAccount('test-settings-search');
  final guide = GuideController(_GuidePort());
  final online = ValueNotifier(true);
  final local = ValueNotifier(false);
  final hub = GuideHub(
    controller: guide,
    online: online,
    localMode: local,
    navigate: (_) {},
  );
  await tester.pump();
  harness.controller.value = GameplayTimeView(
    consent: 'allowed',
    gameState: 'notRunning',
    seconds: 3600,
    savedSeconds: 3600,
    accountTotalState: 'available',
    accountTotalSeconds: 7200,
    historySupported: true,
    historyState: importedHistory ? 'imported' : 'available',
  );
  final features = createSettingsFeatures(
    accountAndIdentityBuilder: (_) => const Text('account-content'),
    generalDataBuilder: (_) =>
        GeneralSettingsPage(preferences: preferences, scmRoute: _Route()),
    personalizationBuilder: (_) => GeneralSettingsPage(
      preferences: preferences,
      section: SettingsSection.personalization,
    ),
    dataRecordsBuilder: (_) => GeneralSettingsPage(
      preferences: preferences,
      section: SettingsSection.dataRecords,
      gameplayTime: harness.controller,
      localRecordsBuilder: (enabled) =>
          LocalRecordsSettingsControl(port: records, gameplayEnabled: enabled),
    ),
    syncPrivacyBuilder: (_) => const Text('privacy-content'),
    notificationsBuilder: (_) => const Text('notifications-content'),
    screenReadingBuilder: (_) => const Text('screen-content'),
    diagnosticsBuilder: (_) => const Text('diagnostics-content'),
    helpSupportBuilder: (_) => const HelpSupportSettingsPage(),
    confirmPrivacyLeave: privacyGuard,
    confirmNotificationsLeave: notificationsGuard,
  ).toList();
  final route = switch (initial) {
    SettingsSection.personalization => '/settings/personalization',
    SettingsSection.dataRecords => '/settings/data',
    SettingsSection.syncPrivacy => '/settings/privacy',
    SettingsSection.notifications => '/settings/notifications',
    _ => '/settings',
  };
  // Use the production feature factory so omitted wiring is visible to tests.
  final feature = features.singleWhere((f) => f.route == route);
  await tester.pumpWidget(
    app(
      ChatBubbleEquipmentScope(
        equipment: equipment,
        child: NavigationSidebarPreferenceScope(
          preference: sidebar,
          child: GuideScope(
            hub: hub,
            child: ProfileWallpaperScope(
              port: FakeWallpaperPacks(),
              child: LocalRecordsEntryScope(
                available: true,
                child: Focus(
                  autofocus: true,
                  child: Builder(builder: feature.buildDestination),
                ),
              ),
            ),
          ),
        ),
      ),
      locale,
      GlobalKey(),
    ),
  );
  await tester.pumpAndSettle();
  // Runs at the end of the test body (_searchTest): addTearDown is too late,
  // the binding checks for pending timers before teardowns run.
  _cleanup = () async {
    await tester.pumpWidget(const SizedBox());
    await harness.close(tester);
    equipment.dispose();
    hub.dispose();
    guide.dispose();
    online.dispose();
    local.dispose();
    host.close();
    await records.changes.close();
  };
}

final field = find.byKey(const Key('settings-search-field'));
Future<void> query(WidgetTester tester, String text) async {
  await tester.enterText(field, text);
  await tester.pumpAndSettle();
}

Future<void> submit(WidgetTester tester) async {
  await tester.testTextInput.receiveAction(TextInputAction.search);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
}

Future<void> Function()? _cleanup;

void _searchTest(String name, Future<void> Function(WidgetTester) body) =>
    testWidgets(name, (tester) async {
      try {
        await body(tester);
      } finally {
        final cleanup = _cleanup;
        _cleanup = null;
        if (cleanup != null) await cleanup();
      }
    });

void main() {
  test('three-language matching, ranking, paths, limits and copy coverage', () {
    expect(settingsV2ZhCn.keys.toSet(), settingsV2ZhTw.keys.toSet());
    expect(settingsV2ZhCn.keys.toSet(), settingsV2En.keys.toSet());
    for (final locale in AppStrings.supportedLocales) {
      final strings = AppStrings.resolve(locale);
      for (final entry in settingsSearchIndex) {
        for (final key in [
          entry.titleKey,
          entry.groupKey,
          entry.section.labelKey,
        ]) {
          expect(strings.text(key), isNot(key), reason: '$locale: $key');
        }
      }
      for (final term in ['外观', '外觀', '  APPEARANCE  ']) {
        final hits = searchSettings(term, strings);
        final mode = hits.singleWhere(
          (h) => h.rowId == 'general-appearance-mode',
        );
        expect(mode.section, SettingsSection.personalization);
        expect(mode.title, strings.text('settings.v2.group.appearance'));
        expect(
          mode.path,
          '${strings.text('settings.personalization')} › ${strings.text('settings.v2.group.appearance')}',
        );
      }
      expect(
        searchSettings('常规与数据', strings).first.section,
        SettingsSection.generalData,
      );
      expect(searchSettings('常规与数据', strings).first.rowId, isNull);
      expect(searchSettings(' ', strings), isEmpty);
      expect(searchSettings('no-such-setting-xyz', strings), isEmpty);
      expect(searchSettings('a', strings).length, 20);
      final light = searchSettings('light', strings);
      expect(
        light.first.rowId,
        'general-appearance-mode',
      ); // title prefix beats aliases
      final motion = searchSettings('motion', strings);
      expect(
        motion.first.rowId,
        'general-reduce-motion',
      ); // title contains beats group
    }
    final ids = settingsSearchIndex.map((e) => (e.section, e.rowId)).toList();
    expect(ids.toSet().length, ids.length);
    expect(
      conditionalRows.keys.every(
        (id) => settingsSearchIndex.any((e) => e.rowId == id),
      ),
      isTrue,
    );
  });

  _searchTest('every factory destination wires the same search builder', (
    tester,
  ) async {
    Widget content(BuildContext _) => const SizedBox();
    final features = createSettingsFeatures(
      accountAndIdentityBuilder: content,
      generalDataBuilder: content,
      syncPrivacyBuilder: content,
      notificationsBuilder: content,
      personalizationBuilder: content,
      dataRecordsBuilder: content,
      screenReadingBuilder: content,
    ).toList();
    expect(features, hasLength(8));
    for (final feature in features) {
      await tester.pumpWidget(
        app(
          Builder(builder: feature.buildDestination),
          const Locale('zh', 'CN'),
          GlobalKey(),
        ),
      );
      await tester.pumpAndSettle();
      final page = tester.widget<SettingsPage>(find.byType(SettingsPage));
      expect(
        page.searchResultsBuilder,
        buildSettingsSearchResults,
        reason: feature.route,
      );
    }
    await tester.pumpWidget(const SizedBox());
  });
  _searchTest('Ctrl F focuses; Esc clears; empty state is localized', (
    tester,
  ) async {
    await pumpSearch(tester);
    final searchFocus = tester.widget<TextField>(field).focusNode!;
    final otherFocus = tester
        .widgetList<Focus>(
          find.descendant(
            of: find.byType(SettingsPage),
            matching: find.byType(Focus),
          ),
        )
        .map((focus) => focus.focusNode)
        .whereType<FocusNode>()
        .firstWhere((node) => node != searchFocus && node.canRequestFocus);
    otherFocus.requestFocus();
    await tester.pump();
    expect(searchFocus.hasFocus, isFalse);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isTrue);
    await query(tester, 'no-such-setting-xyz');
    expect(find.text(settingsV2ZhCn['settings.search.empty']!), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    expect(find.byType(SettingsSearchResults), findsNothing);
  });

  for (final term in ['外观', '外觀', 'appearance']) {
    _searchTest('$term finds current-language appearance title', (
      tester,
    ) async {
      await pumpSearch(tester);
      await query(tester, term);
      final hits = tester
          .widget<SettingsSearchResults>(find.byType(SettingsSearchResults))
          .hits;
      expect(
        hits.any(
          (h) =>
              h.title == '明暗模式' && h.section == SettingsSection.personalization,
        ),
        isTrue,
      );
      expect(find.text('个性化 › 明暗模式'), findsOneWidget);
    });
  }

  _searchTest('Enter opens first hit, switches, scrolls and clears highlight', (
    tester,
  ) async {
    await pumpSearch(tester);
    await query(tester, 'performance');
    expect(
      tester
          .widget<SettingsSearchResults>(find.byType(SettingsSearchResults))
          .hits
          .first
          .rowId,
      'general-performance-mode',
    );
    await submit(tester);
    final target = find.byKey(settingsRowKey('general-performance-mode'));
    expect(target, findsOneWidget);
    expect(target.hitTestable(), findsOneWidget);
    expect(find.byKey(settingsRowKey('general-language')), findsNothing);
    expect(
      tester
          .widget<SettingsRowHighlight>(find.byType(SettingsRowHighlight))
          .rowId,
      'general-performance-mode',
    );
    final paint =
        tester.widget<AnimatedContainer>(target).decoration as BoxDecoration;
    expect(paint.color, isNotNull);
    await tester.pump(const Duration(milliseconds: 1700));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<SettingsRowHighlight>(find.byType(SettingsRowHighlight))
          .rowId,
      isNull,
    );
    expect(
      (tester.widget<AnimatedContainer>(target).decoration as BoxDecoration)
          .color,
      isNull,
    );
  });

  _searchTest('search expands a collapsed More target', (tester) async {
    await pumpSearch(
      tester,
      initial: SettingsSection.dataRecords,
      importedHistory: true,
    );
    expect(find.byKey(settingsRowKey('gameplay-reset')), findsNothing);
    await query(tester, 'reset');
    await submit(tester);
    expect(
      find.byKey(settingsRowKey('gameplay-reset')).hitTestable(),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 2));
  });

  for (final initial in [
    SettingsSection.syncPrivacy,
    SettingsSection.notifications,
  ]) {
    _searchTest('search uses $initial leave guard on deny and accept', (
      tester,
    ) async {
      var calls = 0;
      var allow = false;
      Future<bool> guard(BuildContext _) async {
        calls++;
        return allow;
      }

      await pumpSearch(
        tester,
        initial: initial,
        privacyGuard: initial == SettingsSection.syncPrivacy ? guard : null,
        notificationsGuard: initial == SettingsSection.notifications
            ? guard
            : null,
      );
      await query(tester, 'performance');
      await submit(tester);
      expect(calls, 1);
      expect(find.byType(SettingsSearchResults), findsOneWidget);
      expect(
        find.byKey(settingsRowKey('general-performance-mode')),
        findsNothing,
      );
      allow = true;
      await tester.tap(field);
      await submit(tester);
      expect(calls, 2);
      expect(
        find.byKey(settingsRowKey('general-performance-mode')),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 2));
    });
  }

  for (final section in [
    SettingsSection.generalData,
    SettingsSection.personalization,
    SettingsSection.dataRecords,
  ]) {
    _searchTest('every index target exists on $section with full scopes', (
      tester,
    ) async {
      await pumpSearch(tester, initial: section);
      final entries = settingsSearchIndex.where(
        (e) => e.section == section && e.rowId != null,
      );
      for (final entry in entries) {
        expect(
          find.byKey(settingsRowKey(entry.rowId!)),
          findsOneWidget,
          reason:
              '${entry.rowId}: ${conditionalRows[entry.rowId] ?? 'unconditional'}',
        );
      }
      for (final row in tester.widgetList<SettingsRow>(
        find.byType(SettingsRow),
      )) {
        if (row.id != null) {
          expect(entries.any((e) => e.rowId == row.id), isTrue, reason: row.id);
        }
      }
    });
  }

  _searchTest('help search highlights the visible version and privacy rows', (
    tester,
  ) async {
    await pumpSearch(tester);
    for (final (term, id, content) in [
      ('应用更新', 'help-updates', '当前版本'),
      ('关于应用', 'help-notices', '隐私与使用说明'),
    ]) {
      await query(tester, term);
      await submit(tester);
      expect(find.byKey(settingsRowKey(id)), findsOneWidget);
      final row = find.byKey(settingsRowKey(id));
      final label = find.descendant(of: row, matching: find.text(content));
      expect(label, findsOneWidget);
      expect(row.hitTestable(), findsOneWidget);
      final paint =
          tester.widget<AnimatedContainer>(row).decoration as BoxDecoration;
      expect(paint.color, isNotNull);
      await tester.pump(const Duration(seconds: 2));
    }
    // No first-use setup on this device: search does not offer it either.
    await query(tester, '首次使用设置');
    expect(find.byKey(const Key('settings-search-hit-0')), findsNothing);
    expect(find.byKey(const Key('first-use-setup-entry')), findsNothing);
  });

  _searchTest('redemption target exists on the real signed-out account page', (
    tester,
  ) async {
    final composition = AppComposition.forTest(
      windowChrome: InMemoryWindowChrome(),
      accountPort: InMemoryAccountAdapter.forReview(
        AccountReviewState.signedOut,
      ),
    );
    addTearDown(composition.dispose);
    await composition.account.refresh();
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => composition.features
              .byRoute('/settings/account')
              .buildDestination(context),
        ),
        const Locale('zh', 'CN'),
        GlobalKey(),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(settingsRowKey('entitlement-redemption')),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });
}
