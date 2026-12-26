// 旧账号指挥官关联 SCM 的截止日（D1916：2027-01-27）。
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../features/account/account_models.dart';
import '../../features/account/account_view_components.dart';
import '../../features/communities/communities_module.dart';

final DateTime legacyLinkDeadline = DateTime(2027, 1, 27);

class LegacyCommanderHint extends StatelessWidget {
  const LegacyCommanderHint({
    required this.account,
    required this.communities,
    required this.deadline,
    this.inline = false,
    super.key,
  });

  final ValueListenable<AccountProjection> account;
  final CommunitiesModule communities;
  final DateTime? deadline;
  final bool inline;

  bool get _visible =>
      account.value.sessionState == AccountSessionState.legacySignedIn &&
      communities.joinedLoaded &&
      !communities.joinedBusy &&
      communities.joinedError == null &&
      communities.joinedCachedAtUtc == null &&
      communities.joined.any(
        (row) => !row.displayOnly && row.relationship == 'owner',
      );

  @override
  Widget build(BuildContext context) {
    final day = deadline;
    if (day == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: Listenable.merge([account, communities]),
      builder: (context, _) {
        if (!_visible) return const SizedBox.shrink();
        final tokens = context.tokens;
        final date = MaterialLocalizations.of(context).formatShortMonthDay(day);
        return Padding(
          padding: inline
              ? EdgeInsets.only(top: tokens.space.sm)
              : const EdgeInsets.only(bottom: 8),
          child: AccountInlineNotice(
            icon: StarBridgeIconSemantic.warning,
            textKey: 'migration.commanderLinkHint',
            formatText: (text) => text.replaceAll('{date}', date),
            color: tokens.colors.warning,
            background: tokens.colors.warningSoft,
          ),
        );
      },
    );
  }
}
