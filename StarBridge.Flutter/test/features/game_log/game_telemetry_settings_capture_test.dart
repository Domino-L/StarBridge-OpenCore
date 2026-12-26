import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/game_log/game_telemetry_port.dart';
import 'package:starbridge_flutter/features/game_log/game_telemetry_settings_page.dart';
import 'package:starbridge_flutter/features/game_log/game_telemetry_status.dart';
import 'package:starbridge_flutter/features/settings/settings_models.dart';
import 'package:starbridge_flutter/features/settings/settings_page.dart';

import '../friends/social_layout_test.dart' show loadFonts;

// Board pictures of the real settings page. Writes only when STARBRIDGE_TEST_VISUAL_DIR is set.
final class _Port implements GameTelemetryPort {
  @override
  final readings = ValueNotifier<GameTelemetryReadings?>(null);
  @override
  final trend = TelemetryTrend();
  @override
  Future<void> setReadingsVisible(bool value) async {}

  _Port(GameTelemetryStatus status) : state = ValueNotifier(GameTelemetryState(status: status));
  @override
  final ValueNotifier<GameTelemetryState> state;
  @override
  Future<void> setAchievementsByTelemetry(bool value) async {}
  @override
  Future<void> setInGameHint(bool value) async {}
  @override
  Future<void> dismissHomeNotice() async {}
}

void main() {
  final directory = Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'] ?? '';
  testWidgets('telemetry settings board pictures', (tester) async {
    await loadFonts();
    const traditional = 'Microsoft JhengHei UI';
    final face = File('C:/Windows/Fonts/msjh.ttc');
    expect(face.existsSync(), isTrue);
    await tester.runAsync(() async {
      await (FontLoader(traditional)..addFont(face.readAsBytes().then(ByteData.sublistView))).load();
    });
    debugDisableShadows = false;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 1500);
    addTearDown(tester.view.reset);
    Widget none(BuildContext _) => const SizedBox.shrink();
    for (final (locale, tag, mode) in [
      (const Locale('zh', 'CN'), 'zh', AppearanceMode.dark),
      (const Locale('zh', 'CN'), 'zh', AppearanceMode.light),
      (const Locale('zh', 'TW'), 'zh-tw', AppearanceMode.dark),
      (const Locale('zh', 'TW'), 'zh-tw', AppearanceMode.light),
      (const Locale('en'), 'en', AppearanceMode.dark),
      (const Locale('en'), 'en', AppearanceMode.light),
    ]) {
      for (final status in [GameTelemetryStatus.serviceOff, GameTelemetryStatus.connected]) {
        final port = _Port(status);
        final key = GlobalKey();
        await tester.pumpWidget(MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: locale,
          supportedLocales: AppStrings.runtimeSupportedLocales(),
          localizationsDelegates: const [AppStringsDelegate(), ...GlobalMaterialLocalizations.delegates],
          theme: buildStarBridgeTheme(StyleRegistry().resolve('future-restraint-a', mode).tokens, locale),
          home: Scaffold(
            body: RepaintBoundary(
              key: key,
              child: Builder(builder: (context) => ColoredBox(
                color: context.tokens.surfaces.ground.fill,
                child: SettingsPage(
                  initialSection: SettingsSection.gameTelemetry,
                  accountAndIdentityBuilder: none,
                  generalDataBuilder: none,
                  syncPrivacyBuilder: none,
                  notificationsBuilder: none,
                  gameTelemetryBuilder: (_) => GameTelemetrySettingsPage(port: port),
                ),
              )),
            ),
          ),
        ));
        await tester.pump();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        if (directory.isNotEmpty) {
          await tester.runAsync(() async {
            final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
            final image = await boundary.toImage();
            final data = await image.toByteData(format: ui.ImageByteFormat.png);
            image.dispose();
            await Directory(directory).create(recursive: true);
            await File('$directory/settings-$tag-${mode.name}-${status.name}.png').writeAsBytes(data!.buffer.asUint8List());
          });
        }
        port.state.dispose();
      }
    }
    await tester.pumpWidget(const SizedBox());
    debugDisableShadows = true;
  });
}
