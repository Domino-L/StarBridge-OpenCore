import 'package:flutter/foundation.dart';

enum AccountSessionState {
  loading,
  signedOut,
  credentialTemporarilyUnavailable,
  signedIn,
  legacySignedIn,
  legacyUnavailable,
  reauthorizationRequired,
}

enum AccountProfileFreshness { unavailable, live, cached }

enum AccountIdentityState {
  unavailable,
  match,
  mismatch,
  awaitingGameIdentity,
  verificationRequired,
  verificationPending,
  reverifyRequired,
  revoked,
  unknown,
}

enum AccountScmBindingState { bound, unknown }

enum AccountCompatibilityIdentityState {
  unavailable,
  unlinked,
  linked,
  unknown,
}

enum AccountCompatibilityRelayState {
  unavailable,

  /// The relay retired the old account into this SCM account (plan item 9).
  migrated,
  notApplicable,
  notEstablished,
  ready,
  authorizationRequired,
  accountMismatch,
  unknown,
}

enum AccountCompatibilityAction {
  linkExistingAccount,
  createCompatibilityIdentity,
  retry,
}

enum AccountOperation {
  none,
  refreshing,
  signingIn,
  cancellingLogin,
  signingOut,
  linkingLegacyAccount,
  creatingCompatibilityIdentity,
  cancellingCompatibilityOperation,
  savingPreferences,
  clearingCache,
}

enum AccountActionOutcome { completed, cancelled, rejected, failed, stale }

enum AccountNoticeKind { information, success, warning, failure }

@immutable
final class AccountRoute {
  const AccountRoute({
    required this.environment,
    required this.authority,
    required this.subject,
  });

  final String environment;
  final String authority;
  final String subject;

  bool get isComplete =>
      environment.trim().isNotEmpty &&
      authority.trim().isNotEmpty &&
      subject.trim().isNotEmpty;
}

@immutable
final class AccountProfile {
  const AccountProfile({
    this.displayName,
    this.avatarUrl,
    this.avatarImageData,
    this.email,
    this.maskedAccount,
    this.locale,
    this.timeZone,
  });

  final String? displayName;
  final String? avatarUrl;
  final String? avatarImageData;
  final String? email;
  final String? maskedAccount;
  final String? locale;
  final String? timeZone;

  AccountProfile copyWith({
    String? displayName,
    String? avatarUrl,
    String? avatarImageData,
    bool clearAvatarImageData = false,
    String? email,
    String? locale,
    String? timeZone,
    bool clearLocale = false,
    bool clearTimeZone = false,
  }) {
    return AccountProfile(
      displayName: displayName ?? this.displayName,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      avatarImageData: clearAvatarImageData
          ? null
          : avatarImageData ?? this.avatarImageData,
      email: email ?? this.email,
      maskedAccount: maskedAccount,
      locale: clearLocale ? null : locale ?? this.locale,
      timeZone: clearTimeZone ? null : timeZone ?? this.timeZone,
    );
  }
}

@immutable
final class AccountIdentityProjection {
  const AccountIdentityProjection({
    required this.state,
    required this.sensitiveWritesAllowed,
    this.authoritativeHandle,
    this.detectedHandle,
    this.scmBindingState = AccountScmBindingState.unknown,
  });

  const AccountIdentityProjection.unavailable()
    : state = AccountIdentityState.unavailable,
      sensitiveWritesAllowed = false,
      authoritativeHandle = null,
      detectedHandle = null,
      scmBindingState = AccountScmBindingState.unknown;

  final AccountIdentityState state;
  final bool sensitiveWritesAllowed;
  final String? authoritativeHandle;
  final String? detectedHandle;
  final AccountScmBindingState scmBindingState;
}

@immutable
final class AccountCompatibilityProjection {
  const AccountCompatibilityProjection({
    required this.identityState,
    required this.relayState,
    required this.storedLegacyCredentialAvailable,
    required this.legacyFeaturesAvailable,
    required this.availableActions,
  });

  const AccountCompatibilityProjection.retired()
    : identityState = AccountCompatibilityIdentityState.unavailable,
      relayState = AccountCompatibilityRelayState.notApplicable,
      storedLegacyCredentialAvailable = false,
      legacyFeaturesAvailable = false,
      availableActions = const [];

  const AccountCompatibilityProjection.unavailable()
    : identityState = AccountCompatibilityIdentityState.unavailable,
      relayState = AccountCompatibilityRelayState.unavailable,
      storedLegacyCredentialAvailable = false,
      legacyFeaturesAvailable = false,
      availableActions = const [];

  final AccountCompatibilityIdentityState identityState;
  final AccountCompatibilityRelayState relayState;
  final bool storedLegacyCredentialAvailable;
  final bool legacyFeaturesAvailable;
  final List<AccountCompatibilityAction> availableActions;

  /// A SCM account confirmed to have no linked legacy account. Unknown and
  /// unread states are not treated as SCM-only.
  bool get scmOnly =>
      identityState == AccountCompatibilityIdentityState.unlinked;

  /// The single switch for the relay features a SCM-only account cannot use
  /// yet: account playtime, account safety, Recent Players privacy and event
  /// sharing. Those pages explain this instead of failing. The account
  /// migration is planned to serve them for SCM-only accounts too; change only
  /// this getter then. Community entries (disband, invitations to private
  /// chats and rooms) follow [scmOnly] on their own.
  bool get relayAccountFeaturesUnavailable => scmOnly;
}

@immutable
final class AccountTimeZoneOption {
  const AccountTimeZoneOption({
    required this.value,
    required this.label,
    required this.offset,
  });

  final String value;
  final String label;
  final String offset;
}

@immutable
final class AccountHostSnapshot {
  const AccountHostSnapshot({
    required this.generation,
    required this.sessionState,
    required this.profileFreshness,
    required this.identity,
    required this.compatibility,
    required this.localeOptions,
    required this.timeZoneOptions,
    this.route,
    this.profile,
    this.cachedAt,
    this.retainedReadId,
    this.retainedPreviousReadId,
    this.missingAuthorizationScopes = const [],
    this.supportsPreferenceWrite = false,
    this.supportsCacheClear = false,
  });

  const AccountHostSnapshot.signedOut({required int generation})
    : this(
        generation: generation,
        sessionState: AccountSessionState.signedOut,
        profileFreshness: AccountProfileFreshness.unavailable,
        identity: const AccountIdentityProjection.unavailable(),
        compatibility: const AccountCompatibilityProjection.unavailable(),
        localeOptions: const [],
        timeZoneOptions: const [],
      );

  final int generation;
  final AccountSessionState sessionState;
  final AccountRoute? route;
  final String? retainedReadId;
  final String? retainedPreviousReadId;
  final AccountProfile? profile;
  final AccountProfileFreshness profileFreshness;
  final DateTime? cachedAt;
  final AccountIdentityProjection identity;
  final AccountCompatibilityProjection compatibility;
  final List<String> localeOptions;
  final List<AccountTimeZoneOption> timeZoneOptions;

  final List<String> missingAuthorizationScopes;
  final bool supportsPreferenceWrite;
  final bool supportsCacheClear;

  AccountHostSnapshot copyWith({
    AccountProfile? profile,
    bool clearProfile = false,
    AccountProfileFreshness? profileFreshness,
    DateTime? cachedAt,
    bool clearCachedAt = false,
    AccountIdentityProjection? identity,
    AccountCompatibilityProjection? compatibility,
    List<String>? localeOptions,
    List<AccountTimeZoneOption>? timeZoneOptions,
    bool? supportsPreferenceWrite,
    bool? supportsCacheClear,
    List<String>? missingAuthorizationScopes,
  }) => AccountHostSnapshot(
    generation: generation,
    sessionState: sessionState,
    route: route,
    retainedReadId: retainedReadId,
    retainedPreviousReadId: retainedPreviousReadId,
    profile: clearProfile ? null : profile ?? this.profile,
    profileFreshness: profileFreshness ?? this.profileFreshness,
    cachedAt: clearCachedAt ? null : cachedAt ?? this.cachedAt,
    identity: identity ?? this.identity,
    compatibility: compatibility ?? this.compatibility,
    localeOptions: localeOptions ?? this.localeOptions,
    timeZoneOptions: timeZoneOptions ?? this.timeZoneOptions,
    missingAuthorizationScopes:
        missingAuthorizationScopes ?? this.missingAuthorizationScopes,
    supportsPreferenceWrite:
        supportsPreferenceWrite ?? this.supportsPreferenceWrite,
    supportsCacheClear: supportsCacheClear ?? this.supportsCacheClear,
  );

  String get accountLabel => profile?.displayName?.trim().isNotEmpty == true
      ? profile!.displayName!.trim()
      : '';
}

@immutable
final class AccountFailure {
  const AccountFailure({
    required this.code,
    required this.messageKey,
    required this.retryable,
  });

  final String code;
  final String messageKey;
  final bool retryable;
}

@immutable
final class AccountNotice {
  const AccountNotice({required this.kind, required this.messageKey});

  final AccountNoticeKind kind;
  final String messageKey;
}

@immutable
final class AccountDisplayHandoff {
  const AccountDisplayHandoff({
    required this.displayKey,
    required this.sourceGeneration,
    required this.route,
  });
  final String displayKey;
  final int sourceGeneration;
  final AccountRoute route;
  int get generation => sourceGeneration + 1;
  bool matches(AccountHostSnapshot snapshot) =>
      snapshot.sessionState == AccountSessionState.signedIn &&
      snapshot.generation == generation &&
      matchesRoute(snapshot.route);
  bool matchesRoute(AccountRoute? other) =>
      other != null &&
      (route.environment, route.authority, route.subject) ==
          (other.environment, other.authority, other.subject);
  bool allows(int value) => value == sourceGeneration || value == generation;
}

@immutable
final class AccountProjection {
  const AccountProjection({
    this.route,
    required this.sessionState,
    required this.operation,
    required this.generation,
    required this.profileFreshness,
    required this.identity,
    required this.compatibility,
    required this.localeOptions,
    required this.timeZoneOptions,
    this.profile,
    this.cachedAt,
    this.failure,
    this.retainedReadId,
    this.retainedPreviousReadId,
    this.notice,
    this.missingAuthorizationScopes = const [],
    this.supportsPreferenceWrite = false,
    this.supportsCacheClear = false,
    this.preparingDisplay = false,
    this.restoring = false,
    this.displayHandoff,
  });

  const AccountProjection.loading({int generation = 0, bool restoring = false})
    : this(
        sessionState: AccountSessionState.loading,
        operation: AccountOperation.refreshing,
        generation: generation,
        restoring: restoring,
        profileFreshness: AccountProfileFreshness.unavailable,
        identity: const AccountIdentityProjection.unavailable(),
        compatibility: const AccountCompatibilityProjection.unavailable(),
        localeOptions: const [],
        timeZoneOptions: const [],
      );

  final AccountSessionState sessionState;

  /// Stable local persistence owner, never serialized into auxiliary windows.
  final AccountRoute? route;
  final AccountOperation operation;
  final int generation;
  final AccountProfile? profile;
  final AccountProfileFreshness profileFreshness;
  final DateTime? cachedAt;
  final AccountIdentityProjection identity;
  final AccountCompatibilityProjection compatibility;
  final List<String> localeOptions;
  final List<AccountTimeZoneOption> timeZoneOptions;
  final AccountFailure? failure;
  final String? retainedReadId;
  final String? retainedPreviousReadId;
  final AccountNotice? notice;
  final List<String> missingAuthorizationScopes;
  final bool supportsPreferenceWrite;
  final bool supportsCacheClear;

  /// Cached presentation while the original restore is still pending.
  final bool preparingDisplay;
  final bool restoring;

  /// Identity for already materialized readonly views; never a data read ID.
  final AccountDisplayHandoff? displayHandoff;
  bool get hasDisplayHandoff =>
      displayHandoff?.allows(generation) == true &&
      (sessionState == AccountSessionState.loading || isSignedIn);
  bool get isPreparingDisplay =>
      preparingDisplay &&
      sessionState == AccountSessionState.loading &&
      isBusy &&
      profileFreshness == AccountProfileFreshness.cached &&
      cachedAt != null;
  bool get hasRetainedDisplayRead =>
      retainedReadId != null &&
      (sessionState == AccountSessionState.credentialTemporarilyUnavailable ||
          isPreparingDisplay);

  bool get isBusy => operation != AccountOperation.none;
  bool get isSignedIn => sessionState == AccountSessionState.signedIn;
  bool get isLegacyAccount =>
      sessionState == AccountSessionState.legacySignedIn ||
      sessionState == AccountSessionState.legacyUnavailable;
  bool get needsAuthorizationUpgrade =>
      isSignedIn && missingAuthorizationScopes.isNotEmpty;
  // A status read in flight never blocks an explicit sign-in (feedback 3):
  // the sign-in supersedes it, including a first read that never settles.
  bool get canLogin =>
      (!isBusy || operation == AccountOperation.refreshing) &&
      (isLegacyAccount ||
          needsAuthorizationUpgrade ||
          sessionState == AccountSessionState.signedOut ||
          sessionState == AccountSessionState.reauthorizationRequired ||
          operation == AccountOperation.refreshing &&
              sessionState == AccountSessionState.loading &&
              // A remembered account being restored is never offered sign-in.
              !preparingDisplay &&
              retainedReadId == null);
  bool get canRetrySessionRestore =>
      !isBusy &&
      sessionState == AccountSessionState.credentialTemporarilyUnavailable;
  bool get canLogout => !isBusy && (isSignedIn || isLegacyAccount);
  bool get canEditPreferences =>
      !isBusy &&
      isSignedIn &&
      supportsPreferenceWrite &&
      profile != null &&
      profileFreshness == AccountProfileFreshness.live;
  bool get canClearProfileCache => !isBusy && isSignedIn && supportsCacheClear;
  bool get canLinkLegacyAccount =>
      !isBusy &&
      isSignedIn &&
      compatibility.availableActions.contains(
        AccountCompatibilityAction.linkExistingAccount,
      );
  bool get canCreateCompatibilityIdentity =>
      !isBusy &&
      isSignedIn &&
      compatibility.availableActions.contains(
        AccountCompatibilityAction.createCompatibilityIdentity,
      );
  bool get canRetryCompatibility =>
      !isBusy &&
      isSignedIn &&
      compatibility.availableActions.contains(AccountCompatibilityAction.retry);
  bool get canCancelCompatibilityOperation =>
      operation == AccountOperation.linkingLegacyAccount ||
      operation == AccountOperation.creatingCompatibilityIdentity;

  AccountProjection copyWith({
    AccountDisplayHandoff? displayHandoff,
    bool clearDisplayHandoff = false,
    AccountSessionState? sessionState,
    AccountOperation? operation,
    int? generation,
    AccountProfile? profile,
    bool clearProfile = false,
    AccountProfileFreshness? profileFreshness,
    DateTime? cachedAt,
    bool clearCachedAt = false,
    AccountIdentityProjection? identity,
    AccountCompatibilityProjection? compatibility,
    List<String>? localeOptions,
    List<AccountTimeZoneOption>? timeZoneOptions,
    AccountFailure? failure,
    bool clearFailure = false,
    AccountNotice? notice,
    bool clearNotice = false,
  }) {
    final retainDisplay =
        !clearProfile &&
        !clearCachedAt &&
        (generation == null || generation == this.generation) &&
        ((sessionState ?? this.sessionState) ==
                AccountSessionState.credentialTemporarilyUnavailable ||
            isPreparingDisplay &&
                (sessionState ?? this.sessionState) ==
                    AccountSessionState.loading &&
                (operation ?? this.operation) != AccountOperation.none);
    return AccountProjection(
      route: generation == null || generation == this.generation ? route : null,
      sessionState: sessionState ?? this.sessionState,
      operation: operation ?? this.operation,
      generation: generation ?? this.generation,
      profile: clearProfile ? null : profile ?? this.profile,
      profileFreshness: profileFreshness ?? this.profileFreshness,
      cachedAt: clearCachedAt ? null : cachedAt ?? this.cachedAt,
      retainedReadId: retainDisplay ? retainedReadId : null,
      retainedPreviousReadId: retainDisplay ? retainedPreviousReadId : null,
      preparingDisplay: retainDisplay && isPreparingDisplay,
      displayHandoff:
          clearDisplayHandoff ||
              clearProfile ||
              clearCachedAt ||
              !const {
                AccountSessionState.loading,
                AccountSessionState.signedIn,
              }.contains(sessionState ?? this.sessionState) ||
              (displayHandoff ?? this.displayHandoff)?.allows(
                    generation ?? this.generation,
                  ) !=
                  true
          ? null
          : displayHandoff ?? this.displayHandoff,
      identity: identity ?? this.identity,
      compatibility: compatibility ?? this.compatibility,
      localeOptions: localeOptions ?? this.localeOptions,
      timeZoneOptions: timeZoneOptions ?? this.timeZoneOptions,
      failure: clearFailure ? null : failure ?? this.failure,
      notice: clearNotice ? null : notice ?? this.notice,
      missingAuthorizationScopes:
          (generation == null || generation == this.generation) &&
              (sessionState ?? this.sessionState) ==
                  AccountSessionState.signedIn
          ? missingAuthorizationScopes
          : const [],
      supportsPreferenceWrite: supportsPreferenceWrite,
      supportsCacheClear: supportsCacheClear,
    );
  }

  factory AccountProjection.fromSnapshot(
    AccountHostSnapshot snapshot, {
    AccountOperation operation = AccountOperation.none,
    AccountFailure? failure,
    AccountNotice? notice,
  }) {
    return AccountProjection(
      route: snapshot.route,
      sessionState: snapshot.sessionState,
      operation: operation,
      generation: snapshot.generation,
      profile: snapshot.profile,
      profileFreshness: snapshot.profileFreshness,
      cachedAt: snapshot.cachedAt,
      retainedReadId: snapshot.retainedReadId,
      retainedPreviousReadId: snapshot.retainedPreviousReadId,
      identity: snapshot.identity,
      compatibility: snapshot.compatibility,
      localeOptions: List.unmodifiable(snapshot.localeOptions),
      timeZoneOptions: List.unmodifiable(snapshot.timeZoneOptions),
      failure: failure,
      notice: notice,
      missingAuthorizationScopes: snapshot.missingAuthorizationScopes,
      supportsPreferenceWrite: snapshot.supportsPreferenceWrite,
      supportsCacheClear: snapshot.supportsCacheClear,
    );
  }
}

@immutable
final class AccountActionResult {
  const AccountActionResult(this.outcome, {this.failure});

  final AccountActionOutcome outcome;
  final AccountFailure? failure;
}
