import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart';

import '../../localization/app_strings.dart';

enum ConnectionVisualState { normal, pending, limited, disconnected, stale }

enum ConnectionStatusDomain { host, game, identity, network }

enum ConnectionIssueAction { retry }

enum GamePresenceState { unknown, notRunning, running }

@immutable
final class ConnectionIssueProjection {
  const ConnectionIssueProjection({
    required this.domain,
    required this.titleKey,
    required this.detailKey,
    required this.state,
    this.detailSource,
    this.action = ConnectionIssueAction.retry,
  }) : assert(state != ConnectionVisualState.normal);

  final ConnectionStatusDomain domain;
  final String titleKey;
  final String detailKey;

  // Keep the code and a stable resolver together so locale changes need no
  // new account event and repeated projections still compare equal.
  final ({String code, String Function(Locale, String) resolve})? detailSource;

  final ConnectionVisualState state;
  final ConnectionIssueAction action;

  String detail(AppStrings strings) {
    final source = detailSource;
    return source == null
        ? strings.text(detailKey)
        : source.resolve(strings.locale, source.code);
  }

  @override
  bool operator ==(Object other) =>
      other is ConnectionIssueProjection &&
      other.domain == domain &&
      other.titleKey == titleKey &&
      other.detailKey == detailKey &&
      other.detailSource == detailSource &&
      other.state == state &&
      other.action == action;

  @override
  int get hashCode =>
      Object.hash(domain, titleKey, detailKey, detailSource, state, action);
}

@immutable
final class OverlaySceneOption {
  const OverlaySceneOption({
    required this.id,
    required this.labelKey,
    this.label,
    this.enabled = true,
  });

  final String id;
  final String labelKey;
  final String? label;
  final bool enabled;

  @override
  bool operator ==(Object other) =>
      other is OverlaySceneOption &&
      other.id == id &&
      other.labelKey == labelKey &&
      other.label == label &&
      other.enabled == enabled;

  @override
  int get hashCode => Object.hash(id, labelKey, label, enabled);
}

@immutable
final class OverlaySceneProjection {
  const OverlaySceneProjection({
    required this.options,
    required this.preferredSceneId,
    required this.actualSceneId,
    required this.canChange,
    this.fallbackReasonKey,
    this.selectionOrigin = 'account',
  });

  final List<OverlaySceneOption> options;
  final String? preferredSceneId;
  final String? actualSceneId;
  final bool canChange;
  final String? fallbackReasonKey;
  final String selectionOrigin;

  @override
  bool operator ==(Object other) =>
      other is OverlaySceneProjection &&
      listEquals(other.options, options) &&
      other.preferredSceneId == preferredSceneId &&
      other.actualSceneId == actualSceneId &&
      other.canChange == canChange &&
      other.fallbackReasonKey == fallbackReasonKey &&
      other.selectionOrigin == selectionOrigin;

  @override
  int get hashCode => Object.hash(
    Object.hashAll(options),
    preferredSceneId,
    actualSceneId,
    canChange,
    fallbackReasonKey,
    selectionOrigin,
  );

  OverlaySceneOption? optionById(String? id) {
    if (id == null) {
      return null;
    }
    for (final option in options) {
      if (option.id == id) {
        return option;
      }
    }
    return null;
  }

  OverlaySceneProjection copyWith({
    String? preferredSceneId,
    String? actualSceneId,
    bool? canChange,
    String? fallbackReasonKey,
  }) {
    return OverlaySceneProjection(
      options: options,
      preferredSceneId: preferredSceneId ?? this.preferredSceneId,
      actualSceneId: actualSceneId ?? this.actualSceneId,
      canChange: canChange ?? this.canChange,
      fallbackReasonKey: fallbackReasonKey,
      selectionOrigin: selectionOrigin,
    );
  }
}

@immutable
final class ShellChromeProjection {
  const ShellChromeProjection({
    required this.overlay,
    required this.accountLabel,
    required this.presenceKey,
    required this.syncKey,
    required this.friendAttentionCount,
    required this.notificationCount,
    this.accountSignedIn = false,
    this.accountNeedsAuthorizationUpgrade = false,
    this.accountIdentityUnconfirmed = false,
    this.accountAvatarImageData,
    this.accountBusy = false,
    this.accountActivityKey,
    this.connectionIssueUsesAccountAction = false,
    this.connectionIssue,
    this.accountIssue,
    this.gamePresence = GamePresenceState.unknown,
    this.gameVersion,
  });

  final ConnectionIssueProjection? connectionIssue;
  final ConnectionIssueProjection? accountIssue;
  final OverlaySceneProjection overlay;
  final String accountLabel;
  final String? accountAvatarImageData;
  final String presenceKey;
  final GamePresenceState gamePresence;
  final String? gameVersion;
  String get gamePresenceKey => switch (gamePresence) {
    GamePresenceState.running => 'presence.inGame',
    GamePresenceState.notRunning => 'presence.notInGame',
    GamePresenceState.unknown => 'presence.gameUnknown',
  };
  String get displayPresenceKey =>
      accountSignedIn && gamePresence == GamePresenceState.running
      ? 'presence.inGame'
      : presenceKey;
  final String syncKey;
  final int friendAttentionCount;
  final int notificationCount;
  final bool accountSignedIn;
  final bool accountNeedsAuthorizationUpgrade;
  // Presentation only: uncertainty is not evidence of logout or authentication.
  final bool accountIdentityUnconfirmed;
  final bool accountBusy;

  /// What the account is busy with (string key), shown while not signed in.
  final String? accountActivityKey;
  final bool connectionIssueUsesAccountAction;

  /// By content: the top bar, account menu and home page all listen, so a poll
  /// that found nothing new must not rebuild them and draw a frame.
  @override
  bool operator ==(Object other) =>
      other is ShellChromeProjection &&
      other.connectionIssue == connectionIssue &&
      other.accountIssue == accountIssue &&
      other.overlay == overlay &&
      other.accountLabel == accountLabel &&
      other.accountAvatarImageData == accountAvatarImageData &&
      other.presenceKey == presenceKey &&
      other.gamePresence == gamePresence &&
      other.gameVersion == gameVersion &&
      other.syncKey == syncKey &&
      other.friendAttentionCount == friendAttentionCount &&
      other.notificationCount == notificationCount &&
      other.accountSignedIn == accountSignedIn &&
      other.accountNeedsAuthorizationUpgrade ==
          accountNeedsAuthorizationUpgrade &&
      other.accountIdentityUnconfirmed == accountIdentityUnconfirmed &&
      other.accountBusy == accountBusy &&
      other.accountActivityKey == accountActivityKey &&
      other.connectionIssueUsesAccountAction ==
          connectionIssueUsesAccountAction;

  @override
  int get hashCode => Object.hash(
    connectionIssue,
    accountIssue,
    overlay,
    accountLabel,
    accountAvatarImageData,
    presenceKey,
    gamePresence,
    gameVersion,
    syncKey,
    friendAttentionCount,
    notificationCount,
    accountSignedIn,
    accountNeedsAuthorizationUpgrade,
    accountIdentityUnconfirmed,
    accountBusy,
    accountActivityKey,
    connectionIssueUsesAccountAction,
  );

  ShellChromeProjection copyWith({
    OverlaySceneProjection? overlay,
    String? accountLabel,
    String? accountAvatarImageData,
    bool clearAccountAvatar = false,
    String? presenceKey,
    GamePresenceState? gamePresence,
    String? gameVersion,
    bool clearGameVersion = false,
    String? syncKey,
    int? friendAttentionCount,
    int? notificationCount,
    bool? accountSignedIn,
    bool? accountNeedsAuthorizationUpgrade,
    bool? accountIdentityUnconfirmed,
    bool? accountBusy,
    String? accountActivityKey,
    bool clearAccountActivity = false,
    bool? connectionIssueUsesAccountAction,
    ConnectionIssueProjection? connectionIssue,
    bool clearConnectionIssue = false,
    ConnectionIssueProjection? accountIssue,
    bool clearAccountIssue = false,
  }) {
    return ShellChromeProjection(
      overlay: overlay ?? this.overlay,
      accountLabel: accountLabel ?? this.accountLabel,
      accountAvatarImageData: clearAccountAvatar
          ? null
          : accountAvatarImageData ?? this.accountAvatarImageData,
      presenceKey: presenceKey ?? this.presenceKey,
      gamePresence: gamePresence ?? this.gamePresence,
      gameVersion: clearGameVersion ? null : gameVersion ?? this.gameVersion,
      syncKey: syncKey ?? this.syncKey,
      friendAttentionCount: friendAttentionCount ?? this.friendAttentionCount,
      notificationCount: notificationCount ?? this.notificationCount,
      accountSignedIn: accountSignedIn ?? this.accountSignedIn,
      accountNeedsAuthorizationUpgrade:
          accountNeedsAuthorizationUpgrade ??
          this.accountNeedsAuthorizationUpgrade,
      accountIdentityUnconfirmed:
          accountIdentityUnconfirmed ?? this.accountIdentityUnconfirmed,
      accountBusy: accountBusy ?? this.accountBusy,
      accountActivityKey: clearAccountActivity
          ? null
          : accountActivityKey ?? this.accountActivityKey,
      connectionIssueUsesAccountAction:
          connectionIssueUsesAccountAction ??
          this.connectionIssueUsesAccountAction,
      connectionIssue: clearConnectionIssue
          ? null
          : connectionIssue ?? this.connectionIssue,
      accountIssue: clearAccountIssue
          ? null
          : accountIssue ?? this.accountIssue,
    );
  }
}
