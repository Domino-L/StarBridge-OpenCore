import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/app/runtime/first_use_privacy_flow.dart';
import 'package:starbridge_flutter/app/runtime/startup_prompt_queue.dart';
import 'package:starbridge_flutter/features/account/account_module.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_port.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_settings.dart';
import 'package:starbridge_flutter/features/settings/privacy_publication_port.dart';

/// D563 (12-03, user): an account never asked about status sharing is switched
/// on once with a notice; a refusal and an existing agreement are left alone.
void main() {
  Future<_Harness> start(WidgetTester tester, _Fixture port) async {
    final account = createAccountModule(
      InMemoryAccountAdapter.forReview(AccountReviewState.signedIn),
    );
    await account.initialize();
    final controller = LocalPrivacyController(port);
    final queue = StartupPromptQueue();
    final tokens = StyleRegistry()
        .resolve(AppPreferences.defaults.designStyleId, AppearanceMode.dark)
        .tokens;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildStarBridgeTheme(tokens, const Locale('zh', 'CN')),
        navigatorObservers: [queue],
        locale: const Locale('zh', 'CN'),
        supportedLocales: AppStrings.runtimeSupportedLocales(),
        localizationsDelegates: const [
          AppStringsDelegate(),
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: const Scaffold(),
      ),
    );
    final h = _Harness(account, controller, queue);
    h.flow = FirstUsePrivacyFlow(
      account: account,
      privacy: controller,
      queue: queue,
      ready: () => true,
      onAdjust: () => h.adjustments++,
    )..wake();
    await h.settle(tester);
    return h;
  }

  const notice = Key('sharing-auto-enabled-notice');

  testWidgets(
    'never asked, nothing saved: defaults saved, turned on, told once',
    (tester) async {
      final port = _Fixture(consent: null);
      final h = await start(tester, port);
      expect(port.writes, 1, reason: 'first-use starting choice saved');
      expect(port.snapshot.settings!.publicationEnabled, isTrue);
      expect(port.grants, 1);
      expect(port.consent, 1);
      expect(find.byKey(notice), findsOneWidget);
      expect(find.text('状态共享已开启'), findsOneWidget);
      await tester.tap(find.byKey(const Key('sharing-auto-enabled-close')));
      await h.settle(tester);
      expect(find.byKey(notice), findsNothing);
      // Already agreed now: another wake never grants or tells again.
      h.flow.wake();
      await h.settle(tester);
      expect(port.grants, 1);
      expect(find.byKey(notice), findsNothing);
      await h.dispose(tester);
    },
  );

  testWidgets(
    'never asked with a saved "on" choice keeps it and only applies',
    (tester) async {
      final port = _Fixture(consent: null)
        ..snapshot = LocalPrivacySnapshot(
          revision: 3,
          savedAt: DateTime.utc(2026),
          settings: LocalPrivacySettings.editorDefaults,
        );
      final h = await start(tester, port);
      expect(port.writes, 0);
      expect(port.grants, 1);
      expect(find.byKey(notice), findsOneWidget);
      await tester.tap(find.byKey(const Key('sharing-auto-enabled-settings')));
      await h.settle(tester);
      expect(h.adjustments, 1);
      await h.dispose(tester);
    },
  );

  testWidgets('someone else agreeing first never shows "turned on"', (
    tester,
  ) async {
    final port = _Fixture(consent: null)..otherWriterFirst = true;
    final h = await start(tester, port);
    expect(port.grants, 1);
    expect(port.consent, 1);
    expect(find.byKey(notice), findsNothing);
    await h.dispose(tester);
  });

  testWidgets('a withheld grant is not retried by a refresh in the same '
      'sign-in', (tester) async {
    final port = _Fixture(consent: null)
      ..withhold = true
      ..snapshot = LocalPrivacySnapshot(
        revision: 3,
        savedAt: DateTime.utc(2026),
        settings: LocalPrivacySettings.editorDefaults,
      );
    final h = await start(tester, port);
    expect(port.grants, 1);
    await h.controller.refresh();
    h.flow.wake();
    await h.settle(tester);
    expect(port.grants, 1);
    expect(find.byKey(notice), findsNothing);
    await h.dispose(tester);
  });

  testWidgets('signing out closes a notice already on screen', (tester) async {
    final port = _Fixture(consent: null);
    final h = await start(tester, port);
    expect(find.byKey(notice), findsOneWidget);
    await h.account.logout();
    await h.settle(tester);
    expect(find.byKey(notice), findsNothing);
    await h.dispose(tester);
  });

  testWidgets('invisible with nothing saved: nothing is written', (
    tester,
  ) async {
    final port = _Fixture(consent: null)..withhold = true;
    final h = await start(tester, port);
    expect(port.probes, 1);
    expect(port.writes, 0, reason: 'no starting choice saved while blocked');
    expect(port.grants, 0);
    expect(find.byKey(notice), findsNothing);
    await h.dispose(tester);
  });

  testWidgets('a refusal stays refused', (tester) async {
    final port = _Fixture(consent: 0)
      ..snapshot = LocalPrivacySnapshot(
        revision: 2,
        savedAt: DateTime.utc(2026),
        settings: LocalPrivacySettings.editorDefaults.copyWith(
          publicationEnabled: false,
        ),
      );
    final h = await start(tester, port);
    expect(port.writes, 0);
    expect(port.grants, 0);
    expect(port.consent, 0);
    expect(find.byKey(notice), findsNothing);
    await h.dispose(tester);
  });

  testWidgets('a saved "off" with no consent record is left off', (
    tester,
  ) async {
    final port = _Fixture(consent: null)
      ..snapshot = LocalPrivacySnapshot(
        revision: 2,
        savedAt: DateTime.utc(2026),
        settings: LocalPrivacySettings.editorDefaults.copyWith(
          publicationEnabled: false,
        ),
      );
    final h = await start(tester, port);
    expect(port.writes, 0);
    expect(port.grants, 0);
    expect(find.byKey(notice), findsNothing);
    await h.dispose(tester);
  });

  testWidgets('already agreed: no apply, no notice', (tester) async {
    final port = _Fixture(consent: 1)
      ..snapshot = LocalPrivacySnapshot(
        revision: 2,
        savedAt: DateTime.utc(2026),
        settings: LocalPrivacySettings.editorDefaults,
      );
    final h = await start(tester, port);
    expect(port.grants, 0);
    expect(find.byKey(notice), findsNothing);
    await h.dispose(tester);
  });

  testWidgets('an older Host without the flag never switches anything on', (
    tester,
  ) async {
    final port = _Fixture(consent: null)..reportsUnasked = false;
    final h = await start(tester, port);
    expect(port.writes, 0);
    expect(port.grants, 0);
    expect(find.byKey(notice), findsNothing);
    await h.dispose(tester);
  });
}

final class _Harness {
  _Harness(this.account, this.controller, this.queue);
  final AccountModule account;
  final LocalPrivacyController controller;
  final StartupPromptQueue queue;
  late FirstUsePrivacyFlow flow;
  int adjustments = 0;

  Future<void> settle(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  }

  Future<void> dispose(WidgetTester tester) async {
    flow.dispose();
    queue.dispose();
    controller.dispose();
    account.dispose();
    await tester.pumpWidget(const SizedBox());
  }
}

/// Upgraded install: the Host never asks the first-use question (false) and
/// reports whether consent was ever recorded.
final class _Fixture implements LocalPrivacyPort, PrivacyPublicationPort {
  _Fixture({required this.consent});
  final events = StreamController<void>.broadcast();
  LocalPrivacySnapshot snapshot = const LocalPrivacySnapshot(revision: 0);
  int? consent;
  bool reportsUnasked = true;

  /// Another writer (the main fleet dialog) agrees just before this apply.
  bool otherWriterFirst = false;

  /// The Host withholds the grant (invisible): consent stays never-asked.
  bool withhold = false;
  int writes = 0, grants = 0, probes = 0;
  @override
  Stream<void> get invalidations => events.stream;
  @override
  bool get publicationSupported => true;
  @override
  Future<LocalPrivacySnapshot> read() async => snapshot;
  @override
  Future<LocalPrivacySnapshot> save(LocalPrivacySettings settings) async {
    writes++;
    return snapshot = LocalPrivacySnapshot(
      revision: snapshot.revision + 1,
      savedAt: DateTime.now(),
      settings: settings,
    );
  }

  @override
  Future<PrivacyPublicationView> publication(
    String action, {
    int? revision,
    bool firstOfficialDefault = false,
  }) async {
    var granted = false;
    if (action == 'applyGrantingUnasked' && snapshot.settings == null) {
      // Probe before anything is saved: the Host only says whether it would grant.
      probes++;
      return PrivacyPublicationView(
        'inactive',
        firstUseRequired: false,
        consentUnasked: consent == null,
        grantBlocked: withhold || consent != null ? true : null,
      );
    }
    if (action == 'applyGrantingUnasked') {
      grants++;
      if (otherWriterFirst) consent = 1;
      // Mirrors the Host: only a never-asked, saved-on choice is granted.
      if (!withhold &&
          consent == null &&
          snapshot.settings?.publicationEnabled == true) {
        consent = 1;
        granted = true;
      }
    }
    return PrivacyPublicationView(
      consent == 1 ? 'applied' : 'inactive',
      firstUseRequired: false,
      consentUnasked: reportsUnasked ? consent == null : null,
      errorCode: consent == 1 ? null : 'privacy_publication.consent_required',
      consentGranted: granted ? true : null,
    );
  }

  @override
  Future<void> close() => events.close();
}
