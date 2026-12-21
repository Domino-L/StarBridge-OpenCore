import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/brand/scm_success_motion.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_compact_select.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/account/account_migration_controller.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/account/account_module.dart';
import 'package:starbridge_flutter/features/account/account_page.dart';
import 'package:starbridge_flutter/features/account/account_port.dart';
import 'package:starbridge_flutter/features/account/account_view_components.dart';
import 'package:starbridge_flutter/features/account/account_signed_in_view.dart';
import 'package:starbridge_flutter/features/account/account_profile_preferences_card.dart';
import 'package:starbridge_flutter/features/settings/settings_page.dart';
import 'package:starbridge_flutter/features/settings/v2/settings_layout.dart';
import 'package:starbridge_flutter/features/settings/settings_models.dart';
import 'package:starbridge_flutter/features/account/game_identity_verification.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';

import '../gameplay_time/gameplay_time_test.dart' show app;
import '../settings/settings_entry_test.dart' as settings show app;
import 'account_migration_test.dart' show FakeMigration, reading;

class _Identity extends Fake implements GameIdentityVerificationPort {
  @override
  bool get supportsGameIdentityVerification => true;

  @override
  Stream<void> get supportChanges => const Stream.empty();
}

class _Preferences implements AccountPort {
  final delegate = InMemoryAccountAdapter.forReview(
    AccountReviewState.signedIn,
  );
  final writes = <SaveAccountPreferences>[];
  final pending = Completer<AccountPortResult>();

  @override
  Stream<AccountInvalidation> get invalidations => delegate.invalidations;
  @override
  Future<AccountPortResult> read() => delegate.read();
  @override
  Future<AccountPortResult> execute(AccountPortCommand command) {
    writes.add(command as SaveAccountPreferences);
    return pending.future;
  }

  @override
  Future<void> close() => delegate.close();
}

Future<void> _mount(
  WidgetTester tester,
  AccountModule module, {
  AccountMigrationController? migration,
  Locale locale = const Locale('zh', 'CN'),
}) async {
  await tester.pumpWidget(
    app(
      SizedBox(
        height: 600,
        child: AccountPage(
          module: module,
          gameIdentity: _Identity(),
          migration: migration,
        ),
      ),
      locale: locale,
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(ScmSuccessMotion.verifyArtwork);
  // D954 甲: one 760 column at every width, like the other settings pages.
  for (final (width, workspace) in [
    (1280.0, true),
    (1920.0, true),
    (1399.0, false),
    (1400.0, false),
    (2560.0, false),
  ]) {
    testWidgets('Windows geometry at $width, settings rail $workspace', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 1040);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final module = createAccountModule(
        InMemoryAccountAdapter.forReview(AccountReviewState.signedIn),
      );
      addTearDown(module.dispose);
      await module.initialize();
      final page = AccountPage(
        module: module,
        localStatus: const SizedBox(height: 80, key: Key('game-status')),
        localRecognition: const SizedBox(height: 160, key: Key('game-log')),
      );
      final child = workspace
          ? SettingsPage(
              initialSection: SettingsSection.accountIdentity,
              accountAndIdentityBuilder: (_) => page,
              generalDataBuilder: (_) => const SizedBox(),
              syncPrivacyBuilder: (_) => const SizedBox(),
              notificationsBuilder: (_) => const SizedBox(),
            )
          : page;
      await tester.pumpWidget(
        settings.app(child, const Locale('zh', 'CN'), GlobalKey()),
      );
      await tester.pumpAndSettle();
      final header = tester.getRect(find.byType(AccountHeader));
      final prefs = tester.getRect(find.byType(AccountProfilePreferencesCard));
      final legacy = tester.getRect(
        find.byKey(const Key('account-legacy-group')),
      );
      final identity = tester.getRect(
        find.byKey(const Key('account-identity-group')),
      );
      final device = tester.getRect(
        find.byKey(const Key('account-device-group')),
      );
      expect(header.width, settingsContentMaxWidth);
      final game = tester.getRect(find.byKey(const Key('game-status')));
      final log = tester.getRect(find.byKey(const Key('game-log')));
      // Banner, RSI 游戏身份, 当前游戏, 本机游戏识别, SCM 资料偏好 (user's
      // arrow on D954), 这台电脑, then 旧数据 last.
      final order = [header, identity, game, log, prefs, device, legacy];
      for (var i = 1; i < order.length; i++) {
        expect(order[i].top, greaterThan(order[i - 1].bottom), reason: '$i');
        expect(order[i].left, header.left, reason: '$i');
        expect(order[i].width, header.width, reason: '$i');
      }
      await tester.pumpWidget(const SizedBox());
    }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  }
  for (final (id, original, changed) in [
    ('account-locale', 'zh-CN', 'en-US'),
    ('account-time-zone', 'Asia/Shanghai', 'America/Regina'),
  ]) {
    for (final success in [true, false]) {
      testWidgets(
        '$id sends one patch, locks both fields and ${success ? "confirms" : "reverts"}',
        (tester) async {
          final port = _Preferences();
          final module = createAccountModule(port);
          addTearDown(module.dispose);
          await module.initialize();
          await _mount(tester, module);
          StarBridgeCompactSelect<String> field(String name) =>
              tester.widget<StarBridgeCompactSelect<String>>(
                find.byKey(Key('$name-field')),
              );
          expect(field(id).value, original);
          final control = find.byKey(Key('$id-control'));
          await tester.ensureVisible(control);
          await tester.tap(control);
          await tester.pumpAndSettle();
          final item = find.byKey(ValueKey<Object>((id, changed)));
          await tester.ensureVisible(item);
          await tester.tap(item);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          final command = port.writes.single;
          final language = id == 'account-locale';
          expect(command.patch.localeSpecified, language);
          expect(command.patch.timeZoneSpecified, !language);
          expect(
            language ? command.patch.locale : command.patch.timeZone,
            changed,
          );
          expect(field(id).value, changed);
          expect(field('account-locale').onSelected, isNull);
          expect(field('account-time-zone').onSelected, isNull);
          final pending = find.byKey(const Key('account-preferences-pending'));
          expect(pending, findsOneWidget);
          port.pending.complete(
            success
                ? await port.delegate.execute(command)
                : const AccountPortResult.failed(
                    AccountFailure(
                      code: 'refused',
                      messageKey: 'account.preferences.readOnly',
                      retryable: true,
                    ),
                  ),
          );
          await tester.pumpAndSettle();
          expect(field(id).value, success ? changed : original);
          expect(field(id).onSelected, isNotNull);
          expect(pending, findsNothing);
          expect(port.writes, hasLength(1));
          expect(
            find.descendant(
              of: find.byType(AccountProfilePreferencesCard),
              matching: find.text(
                success ? '资料偏好已保存，并由 SCM 重新读取确认。' : '当前版本仅支持查看资料偏好。',
              ),
            ),
            findsOneWidget,
          );
          expect(
            find.byKey(const Key('account-message-action')),
            success ? findsNothing : findsOneWidget,
          );
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }

  for (final state in AccountIdentityState.values) {
    testWidgets('RSI status and actions for $state', (tester) async {
      final port = InMemoryAccountAdapter.forReview(
        AccountReviewState.signedIn,
      );
      final module = createAccountModule(
        InMemoryAccountAdapter(
          initial: port.snapshot.copyWith(
            identity: AccountIdentityProjection(
              state: state,
              sensitiveWritesAllowed: state == AccountIdentityState.match,
            ),
          ),
        ),
      );
      addTearDown(module.dispose);
      await module.initialize();
      await _mount(tester, module);
      final group = find.byKey(const Key('account-identity-group'));
      final context = tester.element(group);
      final strings = AppStrings.of(context);
      for (final key in [
        accountIdentityPresentation(state, context.tokens).bodyKey,
        state == AccountIdentityState.match
            ? 'account.identity.writesAllowed'
            : 'account.identity.writesBlocked',
      ]) {
        expect(
          find.descendant(of: group, matching: find.text(strings.text(key))),
          findsOneWidget,
        );
      }
      final verify = find.byKey(const Key('account-verify-game-identity'));
      if (const {
        AccountIdentityState.verificationRequired,
        AccountIdentityState.reverifyRequired,
        AccountIdentityState.revoked,
      }.contains(state)) {
        await tester.ensureVisible(verify);
        expect(verify.hitTestable(), findsOneWidget);
      } else {
        expect(verify, findsNothing);
      }
      await tester.pumpWidget(const SizedBox());
      await port.close();
    });
  }

  testWidgets(
    'offered migration refresh and compatibility fallback stay in Old data',
    (tester) async {
      final module = createAccountModule(
        InMemoryAccountAdapter.forReview(AccountReviewState.signedIn),
      );
      addTearDown(module.dispose);
      await module.initialize();
      final port = FakeMigration()
        ..next = reading(state: 'none', resultPending: false);
      final controller = AccountMigrationController(port, module.projection);
      addTearDown(controller.dispose);
      await _mount(tester, module, migration: controller);
      final refresh = find.byKey(const Key('account-migrate-refresh'));
      expect(find.byKey(const Key('account-migrate-start')), findsOneWidget);
      port.next = reading(available: false);
      await tester.ensureVisible(refresh);
      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(port.refreshes, 1);
      expect(
        find.byKey(const Key('account-compatibility-refresh')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('account-compatibility-link')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('account-legacy-group')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'retry remains reachable for a linked account awaiting the relay',
    (tester) async {
      final base = InMemoryAccountAdapter.forReview(
        AccountReviewState.signedIn,
      );
      final port = InMemoryAccountAdapter(
        initial: base.snapshot.copyWith(
          compatibility: const AccountCompatibilityProjection(
            identityState: AccountCompatibilityIdentityState.linked,
            relayState: AccountCompatibilityRelayState.authorizationRequired,
            storedLegacyCredentialAvailable: false,
            legacyFeaturesAvailable: false,
            availableActions: [AccountCompatibilityAction.retry],
          ),
        ),
      );
      final module = createAccountModule(port);
      addTearDown(module.dispose);
      await module.initialize();
      await _mount(tester, module);
      final retry = find.byKey(const Key('account-compatibility-retry'));
      final before = port.readCount;
      await tester.ensureVisible(retry);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(port.readCount, before + 1);
      expect(port.commands, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await base.close();
    },
  );

  for (final locale in const [
    Locale('zh', 'CN'),
    Locale('zh', 'TW'),
    Locale('en'),
  ]) {
    testWidgets('account groups and selects localize for $locale', (
      tester,
    ) async {
      final module = createAccountModule(
        InMemoryAccountAdapter.forReview(AccountReviewState.signedIn),
      );
      addTearDown(module.dispose);
      await module.initialize();
      await _mount(tester, module, locale: locale);
      final strings = AppStrings.resolve(locale);
      for (final key in [
        'account.preferences.title',
        'account.preferences.body',
        'account.legacy.group',
        'account.session.title',
        'account.page.description',
        'account.preferences.locale',
        'account.preferences.timeZone',
      ]) {
        expect(strings.text(key), isNot(key));
        expect(find.text(strings.text(key)), findsOneWidget);
      }
      if (locale.languageCode == 'zh') {
        expect(find.textContaining('English'), findsNothing);
        expect(find.textContaining('Shanghai'), findsNothing);
      }
      await tester.pumpWidget(const SizedBox());
    });
  }
}
