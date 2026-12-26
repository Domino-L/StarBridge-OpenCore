import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../app/presence/manual_presence_widgets.dart';
import '../../app/presence/own_presence_builder.dart';
import '../../app/shell/chrome/presence_label.dart';
import '../../app/shell/chrome/shell_chrome_projection.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'personal_profile_models.dart';
import 'personal_profile_public_facts.dart';
import 'personal_profile_public_header.dart';
import 'personal_profile_showcase_bodies.dart';
import 'personal_profile_showcase_copy.dart';
import 'personal_profile_showcase_frame.dart';
import 'personal_profile_trade_strip.dart';
import 'profile_next_bands.dart';

/// Right rail of the Steam-style page: status, trading hours (always public),
/// organizations (always, user 11-08) and stats.
class PersonalProfileSideRail extends StatelessWidget {
  const PersonalProfileSideRail({
    required this.projection,
    required this.isSelf,
    this.presence,
    this.trade,
    this.publicOnly = false,
    this.preview = false,
    this.gameplayHours,
    this.ownerFacts,
    this.tradeIncludesSummary = false,
    super.key,
  });

  final PersonalProfileProjection projection;
  final bool isSelf;
  final ValueListenable<ShellChromeProjection>? presence;

  /// The trading-hours block from the composition layer; null hides it.
  final Widget? trade;
  final bool publicOnly, preview;
  final int? gameplayHours;
  final PersonalProfilePublicFacts? ownerFacts;

  /// The owner/preview composition already appends facts to its async strip.
  final bool tradeIncludesSummary;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    String copy(String key) => profileShowcaseCopy(context, key);
    final numbers = MaterialLocalizations.of(context);
    final rawTrade = this.trade;
    final existingReputation = !publicOnly && rawTrade is ProfileTradeStrip
        ? rawTrade.data?.reputation
        : null;
    final trade = rawTrade is ProfileTradeStrip && existingReputation != null
        ? ProfileTradeStrip(
            data: rawTrade.data,
            isSelf: rawTrade.isSelf,
            onEdit: rawTrade.onEdit,
            showReputation: false,
          )
        : rawTrade;
    final facts = projection.publicFacts;
    final hangar = projection.hangarSummary;
    final stats = <(String, String)>[
      if (!publicOnly && projection.favoriteShips.isNotEmpty)
        (copy('favoriteCount'), '${projection.favoriteShips.length}'),
      if (!publicOnly && hangar.isAvailable && hangar.manufacturerCount > 0)
        (
          copy('manufacturers'),
          numbers.formatDecimal(hangar.manufacturerCount),
        ),
    ];
    final lastOnline = publicOnly ? null : facts?.lastOnlineDay;
    final accountFacts = publicOnly
        ? (projection.restricted ? facts : ownerFacts)
        : ownerFacts ?? projection.accountFacts;
    final showAccount =
        accountFacts != null && personalProfileHasAccountFacts(accountFacts);
    final tradeFacts = accountFacts ?? (publicOnly ? null : facts);
    final showTradeFacts =
        tradeFacts != null && personalProfileHasTradeFacts(tradeFacts);
    final Widget? tradeSection = trade == null && !showTradeFacts
        ? null
        : publicOnly && !showTradeFacts
        ? trade
        : ProfileOwnerTradeFactsScope(
            facts: tradeFacts,
            child:
                tradeIncludesSummary &&
                    trade != null &&
                    rawTrade is! ProfileTradeStrip
                ? trade
                : Builder(
                    builder: (context) =>
                        ProfileOwnerTradeFactsScope.supplement(
                          context,
                          strip: trade,
                          formattedReputation: existingReputation,
                        ),
                  ),
          );
    final showPlayStyle =
        !publicOnly &&
        projection.moduleLayout.any(
          (item) =>
              item.moduleId == PersonalProfileModuleIds.skilledRoles &&
              item.isVisible,
        );
    final playStyle = showPlayStyle
        ? buildProfilePlayStyleBand(
            context,
            projection: projection,
            isSelf: isSelf,
          )
        : null;
    final sections = <Widget>[
      if (!publicOnly && !projection.restricted) ...[
        if (projection.showcaseData.salute case final summary?
            when projection.showcaseData.saluteVisible)
          ProfileSaluteBand(
            summary: summary,
            isSelf: isSelf,
            preview: preview,
            businessSubjectId: projection.showcaseData.businessSubjectId,
          ),
        if (projection.showcaseData.achievementProgressVisible &&
            (isSelf || preview
                ? projection.showcaseData.salute != null
                : projection.showcaseData.achievementProgress.isNotEmpty))
          ProfileProgressSection(
            data: projection.showcaseData,
            owner: isSelf || preview,
          ),
      ],
      if (!publicOnly)
        ProfileGameplayShowcase(
          projection: projection,
          accountHours: gameplayHours,
          showLocalRecords: isSelf,
        ),
      if (presence != null)
        ProfileShowcaseBand(
          key: const Key('profile-rail-status'),
          title: copy('onlineTitle'),
          child: OwnPresenceBuilder(
            presence: presence!,
            builder: (context, current, presenceKey, showsGame) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  manualPresenceText(context, presenceKey),
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: manualPresenceColor(tokens.colors, presenceKey),
                  ),
                ),
                if (showsGame)
                  ProfileCaption(
                    gamePresenceLabel(AppStrings.of(context), current),
                  ),
              ],
            ),
          ),
        )
      else if (lastOnline != null)
        ProfileShowcaseBand(
          key: const Key('profile-rail-status'),
          title: copy('onlineTitle'),
          child: ProfileCaption(
            copy('lastOnline').replaceAll(
              '{date}',
              personalProfileFactDate(context, lastOnline),
            ),
          ),
        ),
      if (trade != null || showTradeFacts || showAccount)
        ProfileShowcaseBand(
          key: const Key('profile-rail-trade'),
          title: copy('tradeTitle'),
          trailing: !publicOnly || showTradeFacts || showAccount
              ? Text(copy('fromScm'))
              : null,
          child: personalProfileTradeThenAccount(
            context,
            trade: tradeSection,
            account: showAccount
                ? PersonalProfilePublicFactsBlock(
                    key: Key(
                      isSelf
                          ? 'profile-owner-account-facts'
                          : 'profile-visitor-account-facts',
                    ),
                    facts: accountFacts,
                    showTrade: false,
                  )
                : null,
          ),
        ),
      ?playStyle,
      if (!publicOnly)
        ProfileShowcaseBand(
          key: const Key('profile-rail-organizations'),
          title: copy('orgTitle'),
          child: ProfileOrganizationList(
            projection: projection,
            isSelf: isSelf,
          ),
        ),
      if (stats.isNotEmpty)
        ProfileShowcaseBand(
          key: const Key('profile-rail-stats'),
          title: copy('statsTitle'),
          child: Column(
            children: [
              for (final (label, value) in stats)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          label,
                          style: TextStyle(
                            fontSize: 13,
                            color: tokens.colors.textSecondary,
                          ),
                        ),
                      ),
                      Text(
                        value,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: tokens.colors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
    ];
    return Column(
      key: const Key('profile-side-rail'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var index = 0; index < sections.length; index++) ...[
          if (index > 0) SizedBox(height: tokens.space.md),
          sections[index],
        ],
      ],
    );
  }
}
