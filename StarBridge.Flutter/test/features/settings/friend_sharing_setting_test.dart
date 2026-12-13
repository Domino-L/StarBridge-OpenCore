import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/settings/friend_sharing_setting.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';

import 'friend_sharing_controller_test.dart' show Harness;
import 'local_privacy_page_test.dart' show app;
import 'community_sharing_test.dart' show SharingFixture;

import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/features/settings/privacy_publication_port.dart';
import 'package:starbridge_flutter/features/settings/sharing_consent_view.dart';

void main() {
  testWidgets(
    'CONSENT-STATE #40: paused friend fields stay visible and narrowing stays enabled',
    (tester) async {
      final h = Harness();
      await tester.pumpAndSettle();
      expect(h.controller.canEdit, isTrue);
      await h.controller.saveFields(8);
      final privacy = LocalPrivacyController(SharingFixture());
      privacy.publicationView = const PrivacyPublicationView(
        'inactive',
        errorCode: 'privacy_local.sharing_paused',
      );
      sharingConsentViews[h.session] = SharingConsentView(privacy);
      await tester.pumpWidget(
        app(
          SingleChildScrollView(
            child: FriendSharingSetting(session: h.session),
          ),
          locale: const Locale('en'),
        ),
      );
      await tester.pumpAndSettle();
      final expand = find.byKey(const Key('friend-sharing-location'));
      final close = find.byKey(const Key('friend-sharing-ship'));
      expect(expand, findsOneWidget);
      expect(tester.widget<SwitchListTile>(expand).onChanged, isNull);
      expect(tester.widget<SwitchListTile>(close).onChanged, isNotNull);
      expect(
        find.text(
          'Sharing is paused. Resume it in Settings › Privacy and sharing to share.',
        ),
        findsWidgets,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      privacy.dispose();
      await tester.runAsync(h.close);
    },
  );
  for (final locale in const [
    Locale('zh', 'CN'),
    Locale('zh', 'TW'),
    Locale('en', 'US'),
  ]) {
    for (final mode in AppearanceMode.values) {
      testWidgets('six real sharing controls at narrow width $locale $mode', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final h = Harness();
        final tokens = StyleRegistry()
            .resolve(AppPreferences.defaults.designStyleId, mode)
            .tokens;
        await tester.pumpWidget(
          MaterialApp(
            locale: locale,
            supportedLocales: AppStrings.runtimeSupportedLocales(),
            localizationsDelegates: const [
              AppStringsDelegate(),
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            theme: buildStarBridgeTheme(tokens, locale),
            home: Scaffold(
              body: SingleChildScrollView(
                child: FriendSharingSetting(session: h.session),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        // The separate last-online switch is gone (follows presence, user 11-14).
        expect(find.byType(SwitchListTile), findsNWidgets(5));
        expect(tester.takeException(), isNull);
        final control = find.byKey(const Key('friend-sharing-ship'));
        await tester.ensureVisible(control);
        await tester.tap(
          find
              .ancestor(of: control, matching: find.byType(StarBridgeSwitch))
              .first,
        );
        await tester.pumpAndSettle();
        expect(h.writes.length, 1);
        expect(h.writes.single.payload['fields'], 8);
        expect(tester.widget<SwitchListTile>(control).value, isTrue);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(h.close);
      });
    }
  }
}
