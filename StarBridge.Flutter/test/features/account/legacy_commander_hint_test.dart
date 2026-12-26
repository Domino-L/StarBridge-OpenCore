import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/legacy_commander_hint.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/account/account_module.dart';
import 'package:starbridge_flutter/features/account/account_page.dart';
import 'package:starbridge_flutter/features/account/account_view_components.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/features/communities/communities_module.dart';
import 'package:starbridge_flutter/features/communities/communities_page.dart';

import '../personal_profile/profile_polish_regression_test.dart' show app;

const _member = CommunityCard(
  name: 'Alpha',
  targetRef: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  relationship: 'member',
);
const _owner = CommunityCard(
  name: 'Beta',
  targetRef: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
  relationship: 'owner',
);
const _key = 'migration.commanderLinkHint';

void main() {
  final deadline = legacyLinkDeadline;
  for (final inline in [true, false]) {
    for (final scenario in [
      'owner',
      'no deadline',
      'member',
      'unloaded',
      'failed',
      'cached',
      'display only',
      'SCM',
    ]) {
      testWidgets('${inline ? "account" : "communities"} hint: $scenario', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final account = createAccountModule(
          scenario == 'SCM'
              ? InMemoryAccountAdapter.forReview(AccountReviewState.signedIn)
              : InMemoryAccountAdapter(
                  initial: const AccountHostSnapshot(
                    generation: 1,
                    sessionState: AccountSessionState.legacySignedIn,
                    profile: AccountProfile(displayName: 'Fixture'),
                    profileFreshness: AccountProfileFreshness.live,
                    identity: AccountIdentityProjection.unavailable(),
                    compatibility: AccountCompatibilityProjection.unavailable(),
                    localeOptions: [],
                    timeZoneOptions: [],
                  ),
                ),
        );
        addTearDown(account.dispose);
        await account.initialize();
        expect(account.projection.value.isSignedIn, scenario == 'SCM');
        final model = CommunitiesModule(UnavailableCommunities())
          ..selected = _member
          ..joinedLoaded = scenario != 'unloaded'
          ..joinedError = scenario == 'failed' ? 'readTransient' : null
          ..joinedCachedAtUtc = scenario == 'cached' ? DateTime.utc(2026) : null
          ..joined = [
            _member,
            if (scenario == 'display only')
              const CommunityCard(
                name: 'Beta',
                targetRef: '',
                organizationRef: 'display:beta',
                relationship: 'owner',
                displayOnly: true,
              )
            else if (scenario != 'member')
              _owner,
          ];
        addTearDown(model.dispose);
        final hint = LegacyCommanderHint(
          account: account.projection,
          communities: model,
          deadline: scenario == 'no deadline' ? null : deadline,
          inline: inline,
        );
        final page = inline
            ? AccountPage(module: account, legacyHint: hint)
            : CommunitiesPage(
                module: model,
                createPort: UnavailableCommunities.new,
                legacyHint: hint,
              );
        final notice = find.byWidgetPredicate(
          (widget) => widget is AccountInlineNotice && widget.textKey == _key,
        );
        for (final locale in AppStrings.supportedLocales) {
          await tester.pumpWidget(app(page, locale: locale));
          await tester.pumpAndSettle();
          if (scenario != 'owner') {
            expect(notice, findsNothing);
            break;
          }
          final strings = AppStrings.resolve(locale);
          final template = strings.text(_key);
          expect(template, contains('{date}'));
          expect(template, contains('SCM'));
          // Same word as the community page.
          expect(
            template,
            contains(
              locale.languageCode == 'en'
                  ? 'you own'
                  : strings.text('communities.relation.owner'),
            ),
          );
          // The page name, as shown in Settings. The card on it is renamed at run time.
          for (final key in [_key, 'migration.linkRequired']) {
            expect(
              strings.text(key),
              contains(strings.text('settings.accountIdentity')),
            );
          }
          final date = locale.languageCode == 'en' ? 'Jan 27' : '1月27日';
          expect(notice, findsOneWidget);
          expect(
            find.descendant(
              of: notice,
              matching: find.text(template.replaceAll('{date}', date)),
            ),
            findsOneWidget,
          );
        }
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
