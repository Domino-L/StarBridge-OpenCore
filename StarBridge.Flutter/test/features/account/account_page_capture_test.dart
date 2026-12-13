// Real-page captures of 设置 → 账号与识别 for the board (D511: previews must
// be real Flutter renders). Runs only with
// --dart-define=ACCOUNT_CAPTURE_DIR=<dir>; otherwise it returns at once.
// Test-only fixtures, never product data.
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
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/features/game_log/game_log_header_cells.dart';
import 'package:starbridge_flutter/features/game_log/game_log_panel.dart';
import 'package:starbridge_flutter/features/game_log/game_session_overview.dart';

import '../friends/social_layout_test.dart' show loadFonts;
import '../game_log/game_log_test.dart' show Harness;

const _dir = String.fromEnvironment('ACCOUNT_CAPTURE_DIR');
const _prefix = String.fromEnvironment(
  'ACCOUNT_CAPTURE_PREFIX',
  defaultValue: 'now',
);

enum _Case { signedInIdle, signedInPlayingMismatch, signedOutLocal }

AccountHostSnapshot _snapshot(_Case c) {
  if (c == _Case.signedOutLocal) {
    return InMemoryAccountAdapter.forReview(AccountReviewState.signedOut)
        .snapshot;
  }
  final base = InMemoryAccountAdapter.forReview(
    c == _Case.signedInIdle
        ? AccountReviewState.signedIn
        : AccountReviewState.verificationRequired,
  ).snapshot;
  return base.copyWith(
    profile: const AccountProfile(
      displayName: 'Pilot_A',
      email: 'pilot.a@example.test',
      locale: 'zh-CN',
      timeZone: 'Asia/Shanghai',
    ),
    identity: AccountIdentityProjection(
      state: base.identity.state,
      sensitiveWritesAllowed: base.identity.sensitiveWritesAllowed,
      authoritativeHandle: c == _Case.signedInIdle ? 'Pilot_A' : null,
    ),
  );
}

void _game(Harness h, _Case c) {
  h
    ..enabled = true
    ..path = 'G:/StarCitizen/LIVE/Game.log'
    ..verifiedChannels.add('LIVE');
  if (c == _Case.signedInPlayingMismatch) {
    h
      ..state = 'identified'
      ..handle = 'Pilot_A'
      ..recentHandle = 'Pilot_A'
      ..match = 'match';
  } else {
    h
      ..state = 'notRunning'
      ..recentHandle = 'Pilot_A';
  }
}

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
            headerCells: [
              GameLogHeaderCell.log(controller: h.controller),
              GameLogHeaderCell.session(controller: h.controller),
            ],
          ),
        ),
      ),
    );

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

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  testWidgets('capture account and identity page', (tester) async {
    if (_dir.isEmpty) return;
    await tester.runAsync(loadFonts);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final c in _Case.values) {
      for (final (label, width, height) in [
        ('wide', 1600.0, 2000.0),
        ('narrow', 760.0, 2600.0),
      ]) {
        for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
          await tester.pumpWidget(const SizedBox.shrink());
          tester.view.physicalSize = Size(width, height);
          tester.view.devicePixelRatio = 1;
          final module = createAccountModule(
            InMemoryAccountAdapter(initial: _snapshot(c)),
          );
          final h = Harness();
          _game(h, c);
          await tester.runAsync(module.initialize);
          await tester.pumpWidget(_app(module, h, mode));
          await _settle(tester);
          await _shot(tester, '$_prefix-${c.name}-$label-${mode.name}');
          await tester.pumpWidget(const SizedBox.shrink());
          module.dispose();
          await h.close(tester);
        }
      }
    }
    expect(tester.takeException(), isNull);
  });
}
