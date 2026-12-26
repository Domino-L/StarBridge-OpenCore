import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/routing/game_telemetry_route.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/game_log/game_telemetry_copy.dart';
import 'package:starbridge_flutter/features/game_log/game_telemetry_panel.dart';
import 'package:starbridge_flutter/features/game_log/game_telemetry_port.dart';
import 'package:starbridge_flutter/features/game_log/game_telemetry_settings_page.dart';
import 'package:starbridge_flutter/features/game_log/game_telemetry_status.dart';
import 'package:starbridge_flutter/features/settings/general_settings_page.dart';
import 'package:starbridge_flutter/features/settings/settings_models.dart';
import 'package:starbridge_flutter/features/settings/settings_page.dart';
import 'package:starbridge_flutter/features/settings/v2/settings_layout.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

final class _Port implements GameTelemetryPort {
  @override
  final readings = ValueNotifier<GameTelemetryReadings?>(null);
  @override
  final trend = TelemetryTrend();
  @override
  Future<void> setReadingsVisible(bool value) async {}

  @override
  final ValueNotifier<GameTelemetryState> state = ValueNotifier(
    const GameTelemetryState(status: GameTelemetryStatus.serviceOff),
  );
  final achievements = <bool>[];
  final hints = <bool>[];

  @override
  Future<void> setAchievementsByTelemetry(bool value) async =>
      achievements.add(value);
  @override
  Future<void> setInGameHint(bool value) async => hints.add(value);
  @override
  Future<void> dismissHomeNotice() => throw UnsupportedError('home');
}

void main() {
  final copy = GameTelemetryCopy.of(const Locale('zh', 'CN'));
  final switches = find.byType(StarBridgeSwitch);
  late _Port port;
  setUp(() => port = _Port());
  tearDown(() => port.state.dispose());

  testWidgets(
    'status updates replace setup and hint without screenshot slots',
    (t) async {
      await t.pumpWidget(_app(GameTelemetrySettingsPage(port: port)));
      await t.pump(); // AppStrings loads before the first real frame
      expect(find.text(copy.serviceOff), findsOneWidget);
      expect(find.text(copy.howTitle), findsOneWidget);
      for (final step in copy.steps) {
        expect(find.text(step), findsOneWidget);
      }
      expect(switches, findsNWidgets(2));
      expect(find.byType(Image), findsNothing);
      expect(find.byIcon(Icons.image_outlined), findsNothing);
      expect(
        find.byWidgetPredicate((w) => w.runtimeType.toString() == '_Shot'),
        findsNothing,
      );
      port.state.value = const GameTelemetryState(
        status: GameTelemetryStatus.connecting,
      );
      await t.pump();
      expect(find.text(copy.connecting), findsOneWidget);
      port.state.value = const GameTelemetryState(
        status: GameTelemetryStatus.connected,
      );
      await t.pump();
      expect(find.text(copy.connected), findsOneWidget);
      expect(find.text(copy.howTitle), findsNothing);
      expect(find.text(copy.hintSwitch), findsNothing);
      expect(switches, findsOneWidget);
      expect(
        t.widget<StarBridgeSwitch>(switches).label,
        copy.achievementsSwitch,
      );
    },
  );

  testWidgets('switches send preferences and reflect only the port state', (
    t,
  ) async {
    await t.pumpWidget(_app(GameTelemetrySettingsPage(port: port)));
    await t.pump(); // AppStrings loads before the first real frame
    for (final toggle in [switches.first, switches.last]) {
      expect(t.widget<StarBridgeSwitch>(toggle).value, isTrue);
      await t.ensureVisible(toggle);
      await t.pumpAndSettle();
      await t.tap(toggle);
      await t.pumpAndSettle();
    }
    expect(port.achievements, [false]);
    expect(port.hints, [false]);
    port.state.value = const GameTelemetryState(
      achievementsByTelemetry: false,
      inGameHint: false,
    );
    await t.pumpAndSettle();
    expect(t.widgetList<StarBridgeSwitch>(switches).map((w) => w.value), [
      false,
      false,
    ]);
  });

  testWidgets('same content width and left inset as General', (t) async {
    final preferences = InMemoryAppPreferences();
    addTearDown(preferences.dispose);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    Future<Rect> measure(Widget page) async {
      await t.pumpWidget(_app(page));
      await t.pumpAndSettle();
      final layout = t.widget<SettingsPageLayout>(
        find.byType(SettingsPageLayout),
      );
      return t.getRect(find.text(layout.title).first);
    }

    for (final width in [720.0, 1280.0]) {
      t.view.physicalSize = Size(width, 900);
      final general = await measure(
        GeneralSettingsPage(preferences: preferences),
      );
      final telemetry = await measure(GameTelemetrySettingsPage(port: port));
      expect(telemetry.width, general.width);
      expect(telemetry.left, general.left);
    }
  });

  testWidgets(
    'telemetry intent opens third settings section even without Host',
    (t) async {
      t.view.physicalSize = const Size(1440, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final requests = ValueNotifier<OpenDestinationIntent?>(null);
      addTearDown(requests.dispose);
      final app = AppComposition.forShellReview(
        windowChrome: InMemoryWindowChrome(),
      );
      await t.pumpWidget(
        StarBridgeApp(composition: app, navigationRequests: requests),
      );
      await t.pumpAndSettle();
      requests.value = const OpenDestinationIntent(gameTelemetrySettingsRoute);
      await t.pumpAndSettle();
      expect(visibleSettingsSections[2], SettingsSection.gameTelemetry);
      expect(
        t.widget<SettingsPage>(find.byType(SettingsPage)).initialSection,
        SettingsSection.gameTelemetry,
      );
      final panel = t.widget<GameTelemetryPanel>(
        find.byType(GameTelemetryPanel),
      );
      expect(panel.status, GameTelemetryStatus.gameNotRunning);
      expect(panel.onAchievementsChanged, isNull);
      expect(panel.onInGameHintChanged, isNull);
      await t.pumpWidget(const SizedBox());
    },
  );
}

Widget _app(Widget home, {Locale locale = const Locale('zh', 'CN')}) {
  final tokens = StyleRegistry()
      .resolve(AppPreferences.defaults.designStyleId, AppearanceMode.dark)
      .tokens;
  return MaterialApp(
    locale: locale,
    supportedLocales: AppStrings.runtimeSupportedLocales(),
    localizationsDelegates: const [
      AppStringsDelegate(),
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    theme: buildStarBridgeTheme(tokens, locale),
    home: Scaffold(body: home),
  );
}
