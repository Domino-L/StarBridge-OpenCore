import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:starbridge_flutter/app/runtime/example_scene_control.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/starbridge_shell.dart';
import 'package:starbridge_flutter/app/shell/widgets/shell_workspace_frame.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/settings/settings_page.dart';
import 'package:starbridge_flutter/features/tools/tools_page.dart';
import 'package:starbridge_flutter/shared/relay_service_banner.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';

import '../../features/friends/social_layout_test.dart' show loadFonts, size;
import '../../jp_paused_preview_test.dart' show fixtureStatus, save;

const _cn = Locale('zh', 'CN');
final _banner = find.byWidgetPredicate(
  (w) => w is RelayServiceBanner && w.services.contains(RelayService.account),
);

Future<ValueNotifier<OpenDestinationIntent?>> _mount(
  WidgetTester t,
  GlobalKey key,
  Locale locale,
  AppearanceMode mode,
) async {
  final app = AppComposition.forTest(
    windowChrome: InMemoryWindowChrome(),
    shellChrome: InMemoryShellChrome(
      initial: InMemoryShellChrome.hostConnectedProjection,
    ),
  );
  final requests = ValueNotifier<OpenDestinationIntent?>(null);
  addTearDown(() async {
    await t.pumpWidget(const SizedBox.shrink());
    requests.dispose();
    app.dispose();
  });
  await t.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
      debugShowCheckedModeBanner: false,
      locale: locale,
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [
        AppStringsDelegate(),
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: buildStarBridgeTheme(FutureRestraintStyle.resolve(mode), locale),
      // Keep the English settings rail labels on one line in the preview.
      builder: (context, child) => StarBridgeInteractionConfiguration(
        suite: InteractionSuite.standard,
        reduceMotion: true,
        child: MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(
              locale.languageCode == 'en' ? 0.9 : 1,
            ),
          ),
          child: child!,
        ),
      ),
      home: RepaintBoundary(
        key: key,
        child: Scaffold(
          body: StarBridgeShell(
            composition: app,
            navigationRequests: requests,
            exampleSceneControl: const ExampleSceneControl.hidden(),
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  return requests;
}

Future<void> _open(
  WidgetTester t,
  ValueNotifier<OpenDestinationIntent?> requests,
  String page,
) async {
  requests.value = OpenDestinationIntent('/$page');
  await t.pumpAndSettle();
  expect(
    find.byType(page == 'tools' ? ToolsPage : SettingsPage),
    findsOneWidget,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadFonts();
    final tw = FontLoader('Microsoft JhengHei UI');
    for (final file in ['msjh', 'msjhbd']) {
      tw.addFont(
        File('C:/Windows/Fonts/$file.ttc')
            .readAsBytes()
            .then((bytes) => ByteData.sublistView(bytes)),
      );
    }
    await tw.load();
  });
  tearDown(relayServices.reset);
  for (final state in [ServiceMode.paused, ServiceMode.retired]) {
    testWidgets('account ${state.name} across routes and live recovery', (
      t,
    ) async {
      size(t, const Size(1440, 960));
      final requests = await _mount(t, GlobalKey(), _cn, AppearanceMode.dark);
      await _open(t, requests, 'tools');
      final workspace = find.byType(ShellWorkspaceNavigator);
      final top = t.getTopLeft(workspace).dy;
      expect(t.getSize(_banner).height, 0);
      var updates = 0;
      final paused = state == ServiceMode.paused;
      fixtureStatus(
        RelayService.account,
        state,
        paused ? () => updates++ : null,
      );
      await t.pumpAndSettle();
      final title = find.text(paused ? '账号服务已暂停' : '账号服务已停止');
      expect(title, findsOneWidget);
      expect(t.getTopLeft(_banner).dy, top);
      expect(
        t.getBottomLeft(_banner).dy,
        lessThanOrEqualTo(t.getTopLeft(workspace).dy),
      );
      if (paused) {
        await t.tap(find.text('立即更新'));
        await t.pumpAndSettle();
        expect(updates, 1);
      } else {
        expect(find.text('立即更新'), findsNothing);
      }
      await t.tap(find.byKey(const Key('tool-exec-hangar')).hitTestable());
      await t.pumpAndSettle();
      expect(find.byKey(const Key('exec-refresh')), findsOneWidget);
      await _open(t, requests, 'settings');
      expect(title, findsOneWidget);
      await t.tap(
        find.byKey(const Key('settings-section-screenReading')).hitTestable(),
      );
      await t.pumpAndSettle();
      expect(
        t
            .widget<SuitePressable>(
              find.byKey(const Key('settings-section-screenReading')),
            )
            .semanticSelected,
        isTrue,
      );
      await t.tap(find.text('查看说明').hitTestable());
      await t.pumpAndSettle();
      expect(title, findsOneWidget);
      t.view.physicalSize = const Size(800, 900);
      await t.pumpAndSettle();
      expect(title, findsOneWidget);

      fixtureStatus(RelayService.account, ServiceMode.normal, null);
      await t.pumpAndSettle();
      expect(title, findsNothing);
      expect(t.getSize(_banner).height, 0);
    });
  }
  testWidgets('compact banner fits below 560 pixels', (t) async {
    size(t, const Size(420, 700));
    fixtureStatus(RelayService.account, ServiceMode.paused, () {});
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('en', 'US'),
        theme: buildStarBridgeTheme(
          FutureRestraintStyle.resolve(AppearanceMode.dark),
          const Locale('en', 'US'),
        ),
        home: const Scaffold(
          body: Column(
            children: [
              RelayServiceBanner([RelayService.account]),
            ],
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('Update now').hitTestable(), findsOneWidget);
  });
  final root = Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'];
  if (root == null || root.isEmpty) return;
  final folder = Directory('$root/account-banner/A');
  for (final locale in AppStrings.supportedLocales) {
    for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
      testWidgets('global banner ${locale.toLanguageTag()} ${mode.name}', (
        t,
      ) async {
        final previous = debugDisableShadows;
        debugDisableShadows = false;
        try {
          size(t, const Size(1440, 960));
          final key = GlobalKey();
          final requests = await _mount(t, key, locale, mode);
          for (final page in ['tools', 'settings']) {
            await _open(t, requests, page);
            if (page == 'settings') {
              await t.tap(
                find.byKey(const Key('settings-section-screenReading')),
              );
              await t.pumpAndSettle();
            }
            for (final state in ServiceMode.values) {
              final name =
                  '$page-${state.name}-${mode.name}-${locale.toLanguageTag()}';
              fixtureStatus(
                RelayService.account,
                state,
                state == ServiceMode.paused ? () {} : null,
              );
              await t.pumpAndSettle();
              final providers = t
                  .widgetList<Image>(find.byType(Image))
                  .map((w) => w.image)
                  .toSet();
              await t.runAsync(() async {
                for (final provider in providers) {
                  await precacheImage(
                    provider,
                    key.currentContext!,
                    onError: (e, s) => fail('$name $e'),
                  );
                }
              });
              await t.pumpAndSettle();
              expect(t.takeException(), isNull, reason: name);
              for (final raw in t.widgetList<RawImage>(find.byType(RawImage))) {
                expect(raw.image, isNotNull, reason: name);
              }
              expect(
                t.getSize(_banner).height > 0,
                state != ServiceMode.normal,
              );
              for (final p in t.renderObjectList<RenderParagraph>(
                find.byType(RichText),
              )) {
                expect(
                  p.didExceedMaxLines,
                  isFalse,
                  reason: '$name ${p.text.toPlainText()}',
                );
              }
              await t.runAsync(() async {
                await folder.create(recursive: true);
                final image =
                    await (key.currentContext!.findRenderObject()!
                            as RenderRepaintBoundary)
                        .toImage();
                await save(image, File('${folder.path}/$name.png'));
                image.dispose();
              });
              expect(t.takeException(), isNull);
            }
          }
        } finally {
          debugDisableShadows = previous;
        }
      });
    }
  }
}
