// Preview-only: settings v2 pages with every Host/scope
// gated block present, for the before/after comparison.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/onboarding/first_use_setup_entry.dart';
import 'package:starbridge_flutter/features/settings/help_support_settings_page.dart';
import 'package:starbridge_flutter/features/settings/v2/settings_search_index.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/routing/local_records_entry.dart';
import 'package:starbridge_flutter/app/shell/navigation_sidebar_preference.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/chat_bubble_appearance/bridge_chat_bubble_appearance.dart';
import 'package:starbridge_flutter/features/chat_bubble_appearance/chat_bubble_equipment.dart';
import 'package:starbridge_flutter/features/gameplay_time/gameplay_time_controller.dart';
import 'package:starbridge_flutter/features/local_records/local_records_port.dart';
import 'package:starbridge_flutter/features/local_records/local_records_settings.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_wallpaper_packs.dart';
import 'package:starbridge_flutter/features/settings/general_settings_page.dart';
import 'package:starbridge_flutter/features/settings/scm_route_port.dart';
import 'package:starbridge_flutter/features/settings/settings_models.dart';
import 'package:starbridge_flutter/features/settings/settings_page.dart';
import 'package:starbridge_flutter/shared/guide/guide_controller.dart';
import 'package:starbridge_flutter/shared/guide/guide_scope.dart';
import 'package:starbridge_flutter/shared/guide/guide_state.dart';

import '../features/daily_sign/daily_sign_fakes.dart';
import '../features/friends/social_layout_test.dart' show loadFonts;
import '../features/gameplay_time/gameplay_time_test.dart' as gameplay;
import '../features/personal_profile/profile_wallpaper_packs_test.dart'
    show FakeWallpaperPacks;
import 'settings_v2_kit.dart';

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

const _hour = 3600;

Future<void> _render(
  WidgetTester tester, {
  required AppearanceMode mode,
  SettingsSection section = SettingsSection.generalData,
  required Size size,
  required String name,
  bool measure = false,
  Finder Function()? scrollTo,
  String? query,
}) async {
  final preferences = InMemoryAppPreferences();
  final harness = gameplay.Harness(resetSupported: true);
  final records = _Records();
  final route = _Route();
  final wallpapers = FakeWallpaperPacks();
  final sidebar = NavigationSidebarPreference(null);
  final host = DailySignTestHost(
    (_) => {
      'schemaVersion': 1,
      'slots': [
        {
          'schemaVersion': 1,
          'slot': 'chat_bubble',
          'itemId': 'bubble.verdict',
          'version': 7,
        },
      ],
    },
  );
  host.session.acceptHostCapabilities([
    BridgeChatBubbleAppearance.readCapability,
    BridgeChatBubbleAppearance.equipCapability,
  ]);
  final equipment = ChatBubbleEquipment(
    BridgeChatBubbleAppearance(host.session),
  )..setAccount('preview');
  final guideController = GuideController(_GuidePort());
  final online = ValueNotifier(true);
  final local = ValueNotifier(false);
  final hub = GuideHub(
    controller: guideController,
    online: online,
    localMode: local,
    navigate: (_) {},
  );
  await tester.pump();
  harness.controller.value = GameplayTimeView(
    consent: 'allowed',
    gameState: 'notRunning',
    seconds: 633 * _hour + 420,
    savedSeconds: 633 * _hour + 420,
    accountTotalState: 'available',
    accountTotalSeconds: 633 * _hour + 1200,
    historySupported: true,
    historyState: 'imported',
    historicalSeconds: 604 * _hour + 2040,
  );
  await pumpV2(
    tester,
    ChatBubbleEquipmentScope(
      equipment: equipment,
      child: NavigationSidebarPreferenceScope(
        preference: sidebar,
        child: GuideScope(
          hub: hub,
          child: ProfileWallpaperScope(
            port: wallpapers,
            child: LocalRecordsEntryScope(
              available: true,
              child: SettingsPage(
                initialSection: section,
                searchResultsBuilder: buildSettingsSearchResults,
                personalizationBuilder: (_) => GeneralSettingsPage(
                  preferences: preferences,
                  section: SettingsSection.personalization,
                ),
                dataRecordsBuilder: (_) => GeneralSettingsPage(
                  preferences: preferences,
                  section: SettingsSection.dataRecords,
                  gameplayTime: harness.controller,
                  localRecordsBuilder: (gameplayEnabled) =>
                      LocalRecordsSettingsControl(
                        port: records,
                        gameplayEnabled: gameplayEnabled,
                      ),
                ),
                accountAndIdentityBuilder: (_) => const SizedBox(),
                generalDataBuilder: (_) => GeneralSettingsPage(
                  preferences: preferences,
                  gameplayTime: harness.controller,
                  scmRoute: route,
                  localRecordsBuilder: (gameplayEnabled) =>
                      LocalRecordsSettingsControl(
                        port: records,
                        gameplayEnabled: gameplayEnabled,
                      ),
                ),
                syncPrivacyBuilder: (_) => const SizedBox(),
                notificationsBuilder: (_) => const SizedBox(),
                screenReadingBuilder: (_) => const SizedBox(),
                // A device that already finished first-use setup.
                helpSupportBuilder: (_) => FirstUseSetupEntry(
                  open: (_) async {},
                  manualEntryAvailable: ValueNotifier(false),
                  child: const HelpSupportSettingsPage(),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
    mode: mode,
    size: size,
  );
  await tester.pump(const Duration(seconds: 1));
  await tester.pumpAndSettle();
  if (measure) _measure(tester, size);
  if (query != null) {
    await tester.enterText(
      find.byKey(const Key('settings-search-field')),
      query,
    );
    await tester.pumpAndSettle();
  }
  if (scrollTo != null) {
    await Scrollable.ensureVisible(
      tester.element(scrollTo().first),
      alignment: 0,
    );
    await tester.pumpAndSettle();
  }
  // Pages switched in after the first pump (e.g. help header logos) decode
  // their images asynchronously: wait for every image before capturing.
  await tester.runAsync(() async {
    for (final element in find.byType(Image).evaluate()) {
      await precacheImage((element.widget as Image).image, element);
    }
  });
  await tester.pumpAndSettle();
  await captureV2(tester, name);
  await tester.pumpWidget(const SizedBox());
  harness.controller.dispose();
  equipment.dispose();
  hub.dispose();
  guideController.dispose();
  host.close();
  await records.changes.close();
  await tester.pump(const Duration(seconds: 6));
  for (var e = tester.takeException(); e != null; e = tester.takeException()) {
    if (!e.toString().contains('ListTile background color')) throw e;
  }
}

void _measure(WidgetTester tester, Size size) {
  // ignore_for_file: avoid_print
  for (final e in find.byType(Scrollable).evaluate()) {
    final s = (e as StatefulElement).state as ScrollableState;
    final p = s.position;
    print(
      'SCROLLABLE viewport=${p.viewportDimension} '
      'maxScroll=${p.maxScrollExtent} content='
      '${p.viewportDimension + p.maxScrollExtent} surface=${size.height}',
    );
  }
  final page = tester.getSize(find.byType(GeneralSettingsPage));
  print('GeneralSettingsPage size=$page');
  final labels = <String, Finder>{
    '界面语言': find.text('界面语言'),
    '明暗模式/外观': find.textContaining('外观').first,
    '深色': find.text('深色'),
    '浅色': find.text('浅色'),
    '节日外观': find.textContaining('节日'),
    '减少动态效果': find.textContaining('减少动态'),
    '性能模式': find.textContaining('性能模式'),
    '网络线路': find.textContaining('线路'),
    '游戏时长 panel': find.byKey(const Key('gameplay-time-panel')),
    '本机详细记录 switch': find.byKey(const Key('local-records-switch')),
    '背景下载/wallpaper': find.text('背景下载'),
    '本地数据': find.textContaining('本地数据'),
    '数据保存位置': find.textContaining('保存位置'),
    '兑换码': find.textContaining('兑换码'),
    '应用更新': find.textContaining('应用更新'),
    '关于应用': find.textContaining('关于'),
  };
  labels.forEach((k, f) {
    final n = f.evaluate().length;
    if (n == 0) {
      print('Y $k = NOT FOUND');
    } else {
      print('Y $k = ${tester.getTopLeft(f.first).dy} (matches $n)');
    }
  });
  print('Switch=${find.byType(Switch).evaluate().length}');
  print(
    'Text in content=${find.descendant(of: find.byType(GeneralSettingsPage), matching: find.byType(Text)).evaluate().length}',
  );
  print(
    'StarBridgeActionButton='
    '${find.byType(StarBridgeActionButton).evaluate().length}',
  );
}

void main() {
  setUpAll(loadFonts);
  setUp(() {
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      // Known framework lint in the current client; not a render problem.
      if (details.exceptionAsString().contains('ListTile background color')) {
        return;
      }
      previous?.call(details);
    };
    addTearDown(() => FlutterError.onError = previous);
  });
  for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
    final tag = mode == AppearanceMode.dark ? 'dark' : 'light';
    for (final (name, section) in [
      ('1-general', SettingsSection.generalData),
      ('2-personalization', SettingsSection.personalization),
      ('4-data', SettingsSection.dataRecords),
    ]) {
      for (final (suffix, height) in [('', 800.0), ('-full', 2400.0)]) {
        testWidgets('impl $name$suffix $tag', (tester) async {
          await _render(
            tester,
            mode: mode,
            section: section,
            size: Size(1280, height),
            name: 'impl-$name$suffix-$tag.png',
          );
        });
      }
    }
    testWidgets('impl 6-help $tag', (tester) async {
      await _render(
        tester,
        mode: mode,
        section: SettingsSection.aboutLegal,
        size: const Size(1280, 800),
        name: 'impl-6-help-$tag.png',
      );
      expect(find.byKey(const Key('first-use-setup-entry')), findsNothing);
    });
    for (final query in ['外观', '通知', 'zzz']) {
      testWidgets('impl 5-search $query $tag', (tester) async {
        await _render(
          tester,
          mode: mode,
          size: const Size(1280, 800),
          query: query,
          name: 'impl-5-search-${query == 'zzz' ? 'empty' : query}-$tag.png',
        );
      });
    }
  }
}
