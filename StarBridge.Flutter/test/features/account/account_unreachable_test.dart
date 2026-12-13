// STUCK-PATHS-0742 #1, D807 option 乙: the browser sign-in succeeded but the
// account service could not be reached. The account page says so plainly and
// keeps a retry button; retry runs sign-in again (the host skips the browser).
// With --dart-define=ACCOUNT_CAPTURE_DIR=<dir> it also writes light/dark
// real renders for the board. Test-only fixtures, never product data.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/account/account_module.dart';
import 'package:starbridge_flutter/features/account/account_page.dart';
import 'package:starbridge_flutter/features/account/account_port.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/features/game_log/game_log_panel.dart';
import 'package:starbridge_flutter/features/game_log/game_session_overview.dart';

import '../friends/social_layout_test.dart' show loadFonts;
import '../game_log/game_log_test.dart' show Harness;

const _dir = String.fromEnvironment('ACCOUNT_CAPTURE_DIR');
const _unreachable = AccountFailure(
  code: 'firstUse.account_unreachable',
  messageKey: 'account.error.unavailable',
  retryable: true,
);

Widget _app(AccountModule module, Harness h, AppearanceMode mode) =>
    RepaintBoundary(
      key: const Key('account-capture'),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: const Locale('zh', 'CN'),
        supportedLocales: AppStrings.supportedLocales,
        localizationsDelegates: const [
          AppStringsDelegate(),
          ...GlobalMaterialLocalizations.delegates,
        ],
        theme: buildStarBridgeTheme(
          FutureRestraintStyle.resolve(mode),
          const Locale('zh', 'CN'),
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: Scaffold(
          body: AccountPage(
            module: module,
            localStatus: GameSessionOverview(controller: h.controller),
            localRecognition: GameLogPanel(controller: h.controller),
          ),
        ),
      ),
    );

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _shot(WidgetTester tester, String name) =>
    tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const Key('account-capture')),
      );
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(_dir).create(recursive: true);
      await File('$_dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });

void main() {
  testWidgets('unreachable account keeps a plain retry', (tester) async {
    await tester.runAsync(loadFonts);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDisableShadows = false;
    try {
      for (final mode in [AppearanceMode.light, AppearanceMode.dark]) {
        await tester.pumpWidget(const SizedBox.shrink());
        tester.view.physicalSize = const Size(1400, 1100);
        tester.view.devicePixelRatio = 1;
        final port = InMemoryAccountAdapter(
          initial: InMemoryAccountAdapter.forReview(
            AccountReviewState.signedOut,
          ).snapshot,
        );
        final module = createAccountModule(port);
        final h = Harness()
          ..enabled = true
          ..path = 'G:/StarCitizen/LIVE/Game.log'
          ..verifiedChannels.add('LIVE')
          ..state = 'notRunning';
        await tester.runAsync(module.initialize);
        port.nextFailure = _unreachable;
        await tester.runAsync(module.beginLogin);
        await tester.pumpWidget(_app(module, h, mode));
        await _settle(tester);

        expect(find.textContaining('账号暂时连不上，稍后点重试。'), findsOneWidget);
        expect(find.text('重试'), findsWidgets);
        if (_dir.isNotEmpty) {
          await _shot(tester, 'account-unreachable-${mode.name}');
        }

        // Retry signs in again through the same login command.
        final before = port.commands.whereType<BeginAccountLogin>().length;
        await tester.tap(find.text('重试').first);
        await _settle(tester);
        expect(
          port.commands.whereType<BeginAccountLogin>().length,
          before + 1,
        );
        expect(find.textContaining('账号暂时连不上，稍后点重试。'), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        module.dispose();
        await h.close(tester);
      }
    } finally {
      debugDisableShadows = true;
    }
    expect(tester.takeException(), isNull);
  });
}
