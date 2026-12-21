import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/features/onboarding/first_use_setup_entry.dart';
import 'package:starbridge_flutter/features/settings/general_settings_page.dart';
import 'package:starbridge_flutter/features/settings/help_support_settings_page.dart';
import 'package:starbridge_flutter/features/settings/settings_capability_row.dart';
import 'package:starbridge_flutter/features/settings/settings_entry_dialog.dart';
import 'package:starbridge_flutter/features/settings/settings_models.dart';
import 'package:starbridge_flutter/features/settings/settings_page.dart';
import 'package:starbridge_flutter/features/settings/v2/settings_layout.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

import 'settings_entry_test.dart' show app;

void main() {
  for (final (route, section, present, absent) in [
    (
      '/settings/personalization',
      SettingsSection.personalization,
      'general-appearance-light',
      'local-data-storage',
    ),
    (
      '/settings/data',
      SettingsSection.dataRecords,
      'local-data-storage',
      'general-appearance-light',
    ),
  ]) {
    testWidgets('$route opens its real section', (tester) async {
      final composition = AppComposition.forTest(
        windowChrome: InMemoryWindowChrome(),
      );
      addTearDown(composition.dispose);
      await tester.pumpWidget(
        app(
          Builder(
            builder: (context) =>
                composition.features.byRoute(route).buildDestination(context),
          ),
          const Locale('zh', 'CN'),
          GlobalKey(),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<SettingsPage>(find.byType(SettingsPage)).initialSection,
        section,
      );
      expect(
        find.byKey(
          present == 'general-appearance-light'
              ? Key(present)
              : settingsRowKey(present),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(
          absent == 'general-appearance-light'
              ? Key(absent)
              : settingsRowKey(absent),
        ),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final state in [
    AccountReviewState.signedIn,
    AccountReviewState.signedOut,
  ]) {
    testWidgets('account owns one redemption entry in $state', (tester) async {
      final composition = AppComposition.forTest(
        windowChrome: InMemoryWindowChrome(),
        accountPort: InMemoryAccountAdapter.forReview(state),
      );
      addTearDown(composition.dispose);
      await composition.account.refresh();
      await tester.pumpWidget(
        app(
          FirstUseSetupEntry(
            open: (_) async {},
            child: Builder(
              builder: (context) => composition.features
                  .byRoute('/settings/account')
                  .buildDestination(context),
            ),
          ),
          const Locale('zh', 'CN'),
          GlobalKey(),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('settings-capability-entitlement-redemption')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('first-use-account-entry')), findsNothing);
      final row = find.byWidgetPredicate(
        (w) => w is SettingsCapabilityRow && w.id == 'entitlement-redemption',
      );
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      if (state == AccountReviewState.signedIn) {
        expect(
          tester.getTopLeft(row).dy,
          lessThan(tester.getTopLeft(find.text('这台电脑')).dy),
        );
      }
      // Uses the original redemption dialog, without submitting anything.
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('help has exactly one update entry and reuses its opener', (
    tester,
  ) async {
    var opens = 0;
    await tester.pumpWidget(
      app(
        SettingsEntryOverrides(
          openers: {
            'application-updates': (_) async {
              opens++;
            },
          },
          child: const HelpSupportSettingsPage(),
        ),
        const Locale('zh', 'CN'),
        GlobalKey(),
      ),
    );
    await tester.pumpAndSettle();
    final update = find.byKey(const Key('help-check-updates'));
    expect(update, findsOneWidget);
    expect(
      find.byKey(const Key('settings-capability-application-updates')),
      findsNothing,
    );
    await tester.ensureVisible(update);
    await tester.pumpAndSettle();
    await tester.tap(update);
    await tester.pumpAndSettle();
    expect(opens, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('first use borrows general and only the appearance group', (
    tester,
  ) async {
    final preferences = InMemoryAppPreferences();
    addTearDown(preferences.dispose);
    await tester.pumpWidget(
      app(
        GeneralSettingsPage(preferences: preferences, firstUse: true),
        const Locale('zh', 'CN'),
        GlobalKey(),
      ),
    );
    await tester.pumpAndSettle();
    for (final id in [
      'general-language',
      'general-appearance-mode',
      'general-launch-at-startup',
    ]) {
      expect(find.byKey(settingsRowKey(id)), findsOneWidget);
    }
    for (final id in [
      'general-holiday-appearance',
      'general-reduce-motion',
      'local-data-storage',
    ]) {
      expect(find.byKey(settingsRowKey(id)), findsNothing);
    }
    final light = find.byKey(const Key('general-appearance-light'));
    await tester.ensureVisible(light);
    await tester.pumpAndSettle();
    await tester.tap(light);
    await tester.pumpAndSettle();
    expect(preferences.projection.value.effective.appearanceMode.name, 'light');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'local data unavailable rows keep their reason and have no action',
    (tester) async {
      final preferences = InMemoryAppPreferences();
      addTearDown(preferences.dispose);
      await tester.pumpWidget(
        app(
          GeneralSettingsPage(
            preferences: preferences,
            section: SettingsSection.dataRecords,
          ),
          const Locale('zh', 'CN'),
          GlobalKey(),
        ),
      );
      await tester.pumpAndSettle();
      for (final id in ['local-data-management', 'local-data-storage']) {
        final row = tester.widget<SettingsRow>(
          find.byWidgetPredicate((w) => w is SettingsRow && w.id == id),
        );
        expect(row.enabled, isFalse);
        expect(row.onActivate, isNull);
        expect(row.hint, isNotEmpty);
      }
    },
  );
}
