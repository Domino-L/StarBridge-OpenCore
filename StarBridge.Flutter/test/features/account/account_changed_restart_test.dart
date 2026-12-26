// STUCK-PATHS-0742 #5, D811 丙: the signed-in account's identity changed while
// the app ran. The account page shows one warning line asking for a restart,
// and only for that reason. With --dart-define=ACCOUNT_CAPTURE_DIR=<dir> it also
// writes light/dark real renders for the board. Test-only fixtures.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/routing/exit_application_intent.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/account/account_module.dart';
import 'package:starbridge_flutter/features/account/account_page.dart';
import 'package:starbridge_flutter/features/account/account_restart.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/features/onboarding/bridge_connection_mode_adapter.dart';
import 'package:starbridge_flutter/features/onboarding/connection_mode_port.dart';

import '../friends/social_layout_test.dart' show loadFonts;

const _dir = String.fromEnvironment('ACCOUNT_CAPTURE_DIR');
const _notice = '账号信息有变化，请重启星海舰桥。';
const _failed = '没能重启，请手动关闭后再打开星海舰桥。';
const _action = Key('account-message-action');

final class _Restart implements AccountRestartPort {
  @override
  bool available = true;
  int requests = 0;
  Completer<void> reply = Completer<void>();
  @override
  Future<void> prepare() {
    requests++;
    return reply.future;
  }
}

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

  testWidgets('the restart is requested once and a failure stays here', (
    tester,
  ) async {
    final port = InMemoryAccountAdapter(
      initial: InMemoryAccountAdapter.forReview(AccountReviewState.signedIn)
          .snapshot,
    );
    final module = createAccountModule(port);
    addTearDown(module.dispose);
    await tester.runAsync(module.initialize);
    final mode = _Mode(
      ConnectionModeWire.parse(
        _wire('recoveryRequired', reason: 'accountChanged'),
        1,
      ),
    );
    final restart = _Restart();
    final exits = <bool>[];
    VoidCallback? stayed;
    Widget app({bool canExit = true}) => MaterialApp(
      locale: const Locale('zh', 'CN'),
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [
        AppStringsDelegate(),
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: buildStarBridgeTheme(
        FutureRestraintStyle.resolve(AppearanceMode.dark),
        const Locale('zh', 'CN'),
      ),
      // The spinner never settles; reduced motion holds it still.
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: child!,
      ),
      home: Actions(
        actions: {
          if (canExit)
            ExitApplicationIntent: CallbackAction<ExitApplicationIntent>(
              onInvoke: (intent) {
                stayed = intent.onStayed;
                unawaited(
                  intent.beforeExit!().then((value) => exits.add(value)),
                );
                return null;
              },
            ),
        },
        child: Scaffold(
          body: SingleChildScrollView(
            child: AccountChangedRestartGate(
              mode: mode,
              restart: restart,
              child: const SizedBox(height: 40),
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(app(canExit: false));
    await tester.pumpAndSettle();
    expect(find.text(_notice), findsOneWidget);
    expect(find.byKey(_action), findsNothing);
    restart.available = false;
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.byKey(_action), findsNothing);
    restart.available = true;
    mode.snapshot = mode.snapshot;
    await tester.pumpAndSettle();
    expect(find.text('重启星海舰桥'), findsOneWidget);

    await tester.tap(find.byKey(_action));
    await tester.pump();
    await tester.tap(find.byKey(_action), warnIfMissed: false);
    await tester.pump();
    expect(restart.requests, 1);
    expect(find.text('正在重启…'), findsOneWidget);
    expect(find.text('重启星海舰桥'), findsNothing);
    expect(
      find.byKey(const Key('account-message-action-busy')),
      findsOneWidget,
    );
    restart.reply.completeError(StateError('fixture'));
    await tester.pumpAndSettle();
    expect(exits, [false]);
    expect(find.text(_failed), findsOneWidget);

    restart.reply = Completer<void>()..complete();
    await tester.tap(find.byKey(_action));
    await tester.pumpAndSettle();
    expect(restart.requests, 2);
    expect(exits, [false, true]);

    // Prepared, but a later guard kept the client open: not left greyed.
    await tester.tap(find.byKey(_action), warnIfMissed: false);
    await tester.pump();
    expect(restart.requests, 2);
    stayed!();
    await tester.pump();
    await tester.tap(find.byKey(_action));
    await tester.pumpAndSettle();
    expect(restart.requests, 3);
    expect(exits, [false, true, true]);

    mode.snapshot = const ConnectionModeSnapshot(
      state: ConnectionModeState.recoveryRequired,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(_action), findsNothing);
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
        // Without a Host that supports it the user restarts by hand.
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
