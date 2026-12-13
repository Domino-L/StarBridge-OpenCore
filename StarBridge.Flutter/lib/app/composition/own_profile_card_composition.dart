import 'package:flutter/widgets.dart';

import '../../features/common/own_profile_card.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../localization/app_strings.dart';
import '../shell/chrome/presence_label.dart';
import 'app_composition.dart';

/// Presentation wiring only: the own mini card borrows what the top-bar menu
/// already shows; it owns no read or subscription.
Widget composeOwnProfileCard(AppComposition composition, Widget child) {
  final account = composition.account.projection;
  final chrome = composition.shellChrome.projection;
  final profile = composition.personalProfile.projection;
  final manual = composition.manualPresence?.source.controller;
  return OwnProfileCardScope(
    changes: Listenable.merge([account, chrome, profile, ?manual]),
    read: (context) {
      final strings = AppStrings.of(context);
      final projection = chrome.value;
      final offline = manual?.isOffline ?? false;
      if (!projection.accountSignedIn && !offline) return null;
      return OwnProfileCard(
        handle: account.value.identity.authoritativeHandle ?? '',
        wallpaperId: profile.value.wallpaperId,
        avatarImageData: projection.accountAvatarImageData,
        presenceKey: ownPresenceKey(projection, manual, offline: offline),
        status: ownStatusLine(strings, projection, offline: offline),
        statusTone: switch (projection.accountIssue) {
          null => null,
          final issue => connectionIssueColor(context.tokens, issue),
        },
      );
    },
    child: child,
  );
}
