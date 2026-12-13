// STUCK-PATHS-0742 #5, D811 丙: the signed-in account's identity changed while
// the app ran. The account page shows one warning line asking for a restart,
// and only for that reason. With --dart-define=ACCOUNT_CAPTURE_DIR=<dir> it also
// writes light/dark real renders for the board. Test-only fixtures.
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
import 'package:starbridge_flutter/features/account/account_module.dart';
import 'package:starbridge_flutter/features/account/account_page.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/features/onboarding/bridge_connection_mode_adapter.dart';
import 'package:starbridge_flutter/features/onboarding/connection_mode_port.dart';

import '../friends/social_layout_test.dart' show loadFonts;

const _dir = String.fromEnvironment('ACCOUNT_CAPTURE_DIR');
const _notice = '账号信息有变化，请重启星海舰桥。';

final class _Mode extends ChangeNotifier implements ConnectionModeControl {
  _Mode(this._snapshot);
  ConnectionModeSnapshot _snapshot;
  @override
  ConnectionModeSnapshot get snapshot => _snapshot;
  set snapshot(ConnectionModeSnapshot value) {
    _snapshot = value;
    notifyListeners();
  }

  @override
  bool get busy => false;
  @override
  bool get failed => false;
  @override
  bool get allowsOnlineTraffic => false;
  @override
  bool get canEnterOffline => false;
  @override
  Future<bool> enterOffline() async => false;
}

Map<String, Object?> _wire(String state, {Object? reason}) => {
  'schemaVersion': 1,
  'revision': 3,
  'state': state,
  'activeMode': null,
  'publicationSuspended': false,
  'canEnterOffline': false,
  'recoveryReason': ?reason,
};

Widget _app(
  AccountModule module,
  ConnectionModeControl mode,
  AppearanceMode look,
) => RepaintBoundary(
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
      FutureRestraintStyle.resolve(look),
      const Locale('zh', 'CN'),
    ),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: true),
      child: child!,
    ),
    home: Scaffold(
      body: AccountPage(module: module, connectionMode: mode),
    ),
  ),
);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 30)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  test('mode read carries the account-changed reason only in recovery', () {
    final changed = ConnectionModeWire.parse(
      _wire('recoveryRequired', reason: 'accountChanged'),
      1,
    );
    expect(changed.accountChangedNeedsRestart, isTrue);
    expect(
      ConnectionModeWire.parse(
        _wire('recoveryRequired'),
        1,
      ).accountChangedNeedsRestart,
      isFalse,
    );
    // An unknown reason is plain recovery, never guessed.
    expect(
      ConnectionModeWire.parse(
        _wire('recoveryRequired', reason: 'somethingElse'),
        1,
      ).accountChangedNeedsRestart,
      isFalse,
    );
    expect(
      () => ConnectionModeWire.parse(
        _wire('unavailable', reason: 'accountChanged'),
        1,
      ),
      throwsFormatException,
    );
  });

  testWidgets('account page asks for a restart only after an account change', (
    tester,
  ) async {
    await tester.runAsync(loadFonts);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    debugDisableShadows = false;
    try {
      for (final look in [AppearanceMode.light, AppearanceMode.dark]) {
        await tester.pumpWidget(const SizedBox.shrink());
        tester.view.physicalSize = const Size(1400, 1100);
        tester.view.devicePixelRatio = 1;
        final port = InMemoryAccountAdapter(
          initial: InMemoryAccountAdapter.forReview(AccountReviewState.signedIn)
              .snapshot,
        );
        final module = createAccountModule(port);
        await tester.runAsync(module.initialize);
        final mode = _Mode(
          const ConnectionModeSnapshot(
            state: ConnectionModeState.recoveryRequired,
          ),
        );
        await tester.pumpWidget(_app(module, mode, look));
        await _settle(tester);
        expect(find.text(_notice), findsNothing);

        mode.snapshot = ConnectionModeWire.parse(
          _wire('recoveryRequired', reason: 'accountChanged'),
          1,
        );
        await _settle(tester);
        expect(find.text(_notice), findsOneWidget);
        // No restart button in 0.7.4.2 (D811 丙): the user restarts the app.
        expect(find.text('重启星海舰桥'), findsNothing);
        // The rest of the page is greyed and does not take taps.
        expect(
          find.descendant(
            of: find.byType(AccountChangedRestartGate),
            matching: find.byWidgetPredicate(
              (w) => w is AbsorbPointer && w.absorbing,
            ),
          ),
          findsOneWidget,
        );
        if (_dir.isNotEmpty) {
          await tester.runAsync(() async {
            final boundary = tester.renderObject<RenderRepaintBoundary>(
              find.byKey(const Key('account-capture')),
            );
            final image = await boundary.toImage(pixelRatio: 1);
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            await Directory(_dir).create(recursive: true);
            await File('$_dir/account-changed-${look.name}.png')
                .writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }

        mode.snapshot = const ConnectionModeSnapshot(
          state: ConnectionModeState.online,
        );
        await _settle(tester);
        expect(find.text(_notice), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
        module.dispose();
      }
    } finally {
      debugDisableShadows = true;
    }
    expect(tester.takeException(), isNull);
  });
}
