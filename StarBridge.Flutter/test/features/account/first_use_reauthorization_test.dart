// TODO 88 (0.7.4 option A): on the First Use installation lane the Host
// refuses account.login with firstUse.candidate_not_attached. "Update SCM
// authorization" must say to restart instead of failing silently.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/account/account_payload_decoder.dart';
import 'package:starbridge_flutter/features/account/account_port.dart';
import 'package:starbridge_flutter/features/account/bridge_account_failure.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_request_operation.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

import '../../support/standard_interaction.dart';
import '../friends/social_layout_test.dart' show loadFonts;

const _lane = 'firstUse.candidate_not_attached';
const _dir = String.fromEnvironment('STARBRIDGE_TEST_VISUAL_DIR');
const _tag = String.fromEnvironment('SB_SHOT_TAG', defaultValue: 'shot');
const _root = Key('first-use-reauth-root');
const _card = Key('account-authorization-upgrade-card');
const _action = Key('account-authorization-upgrade-sign-in');
const _menu = Key('account-authorization-upgrade');
const _toast = Key('starbridge-notification-toast');

final class _LanePort implements AccountPort {
  _LanePort({this.code = _lane});

  final String code;
  final _events = StreamController<AccountInvalidation>.broadcast();
  final commands = <AccountPortCommand>[];

  AccountHostSnapshot get _snapshot => AccountHostSnapshot(
    generation: 1,
    sessionState: AccountSessionState.signedIn,
    profileFreshness: AccountProfileFreshness.live,
    profile: const AccountProfile(displayName: 'Fixture'),
    identity: const AccountIdentityProjection.unavailable(),
    compatibility: const AccountCompatibilityProjection.unavailable(),
    localeOptions: const [],
    timeZoneOptions: const [],
    missingAuthorizationScopes:
        AccountPayloadDecoder.missingAuthorizationScopes({
          'authorizationUpgrade': {
            'required': true,
            'missing': ['profile.write'],
          },
        }),
  );

  @override
  Stream<AccountInvalidation> get invalidations => _events.stream;

  void invalidate() => _events.add(const AccountInvalidation(generation: 1));

  @override
  Future<AccountPortResult> read() async =>
      AccountPortResult.completed(_snapshot);

  @override
  Future<AccountPortResult> execute(AccountPortCommand command) async {
    commands.add(command);
    if (command is BeginAccountLogin || command is LogoutAccount) {
      return AccountPortResult.failed(
        mapAccountBridgeFailure(BridgeClientException(code)),
      );
    }
    return AccountPortResult.completed(_snapshot);
  }

  @override
  Future<void> close() => _events.close();
}

Future<void> _pump(WidgetTester tester, AccountPort port, Locale locale) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1280, 720);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final preferences = await pinInteraction(
    InMemoryAppPreferences(
      initial: AppPreferences.defaults.copyWith(locale: locale),
    ),
    InteractionStyle.standard,
  );
  final composition = AppComposition.forTest(
    windowChrome: InMemoryWindowChrome(),
    accountPort: port,
    preferences: preferences,
  );
  await tester.pumpWidget(
    RepaintBoundary(
      key: _root,
      child: StarBridgeApp(composition: composition),
    ),
  );
  await tester.pumpAndSettle();
  await _closeToasts(tester);
  await tester.tap(find.byKey(const Key('account-command')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('account-menu-account-and-identity')));
  await tester.pumpAndSettle();
}

Future<void> _closeToasts(WidgetTester tester) async {
  while (find
      .byKey(const Key('starbridge-notification-close'))
      .evaluate()
      .isNotEmpty) {
    await tester.tap(
      find.byKey(const Key('starbridge-notification-close')).first,
    );
    await tester.pumpAndSettle();
  }
}

Future<void> _shot(WidgetTester tester, String name) async {
  if (_dir.isEmpty) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_root),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = await Directory(_dir).create(recursive: true);
    await File('${dir.path}/$name-$_tag.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  setUpAll(loadFonts);
  for (final locale in AppStrings.supportedLocales) {
    final tag = locale.toLanguageTag();
    final restart = AppStrings.resolve(locale)
        .text('account.authorizationUpgrade.restartRequired');

    testWidgets('settings card says to restart on the First Use lane ($tag)', (
      tester,
    ) async {
      final port = _LanePort();
      addTearDown(() => unawaited(port.close()));
      await _pump(tester, port, locale);
      await _closeToasts(tester);
      await _shot(tester, 'settings-$tag-1-card');
      await tester.tap(find.byKey(_action));
      await tester.pumpAndSettle();
      await _shot(tester, 'settings-$tag-2-after-click');

      expect(port.commands.whereType<BeginAccountLogin>(), hasLength(1));
      expect(
        find.descendant(of: find.byKey(_card), matching: find.text(restart)),
        findsOneWidget,
      );
      expect(find.byKey(_action), findsNothing);
      // The card and the notice say it; the error panel does not repeat it.
      expect(find.text(restart), findsNWidgets(2));
      expect(
        find.descendant(of: find.byKey(_toast), matching: find.text(restart)),
        findsOneWidget,
      );

      // A later read clears the failure; the card still remembers the lane.
      await _closeToasts(tester);
      port.invalidate();
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: find.byKey(_card), matching: find.text(restart)),
        findsOneWidget,
      );
      expect(find.byKey(_action), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('account menu says to restart on the First Use lane ($tag)', (
      tester,
    ) async {
      final port = _LanePort();
      addTearDown(() => unawaited(port.close()));
      await _pump(tester, port, locale);
      await _closeToasts(tester);
      for (var attempt = 1; attempt <= 2; attempt++) {
        await tester.tap(find.byKey(const Key('account-command')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(_menu));
        await tester.pumpAndSettle();
        if (attempt == 1) await _shot(tester, 'menu-$tag-after-click');
        expect(
          port.commands.whereType<BeginAccountLogin>(),
          hasLength(attempt),
        );
        // Every click answers: the Host refuses again and the toast says why.
        expect(
          find.descendant(of: find.byKey(_toast), matching: find.text(restart)),
          findsOneWidget,
        );
        await _closeToasts(tester);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  // The lane refuses sign-out with the same code; that is not an
  // authorization update and keeps its own message.
  testWidgets('a refused sign-out does not say to restart for authorization', (
    tester,
  ) async {
    final port = _LanePort();
    addTearDown(() => unawaited(port.close()));
    await _pump(tester, port, const Locale('zh', 'CN'));
    await _closeToasts(tester);
    final logout = find.byKey(const Key('account-logout'));
    await tester.ensureVisible(logout);
    await tester.pumpAndSettle();
    await tester.tap(logout);
    await tester.pumpAndSettle();
    final restart = AppStrings.resolve(const Locale('zh', 'CN'))
        .text('account.authorizationUpgrade.restartRequired');
    expect(port.commands.whereType<LogoutAccount>(), hasLength(1));
    expect(find.text(restart), findsNothing);
    expect(find.byKey(_toast), findsNothing);
    expect(find.byKey(_action), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('other sign-in failures keep the sign-in button', (tester) async {
    final port = _LanePort(code: 'bridge.timeout');
    addTearDown(() => unawaited(port.close()));
    await _pump(tester, port, const Locale('zh', 'CN'));
    await _closeToasts(tester);
    await tester.tap(find.byKey(_action));
    await tester.pumpAndSettle();
    final restart = AppStrings.resolve(const Locale('zh', 'CN'))
        .text('account.authorizationUpgrade.restartRequired');
    expect(find.byKey(_action), findsOneWidget);
    expect(find.text(restart), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
