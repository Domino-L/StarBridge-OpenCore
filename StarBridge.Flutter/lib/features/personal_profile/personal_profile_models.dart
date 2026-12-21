import 'package:flutter/foundation.dart';

import '../ships/ship_info_view.dart';
import 'personal_profile_edit_models.dart';
import 'personal_profile_presentation.dart';
import 'personal_profile_public_header.dart';
import 'personal_profile_showcases.dart';

export 'personal_profile_action_result.dart';
export 'personal_profile_edit_models.dart';

enum PersonalProfileAvailability { loading, signedOut, unavailable, available }

enum PersonalProfileOperation { none, refreshing, saving }

enum PersonalProfileDayGroup { weekdays, weekend }

enum PersonalProfileActivityRhythm {
  casual,
  regular,
  intensive,
  weekends,
  irregular,
}

enum PersonalProfilePresenceIntent {
  none,
  lookingForGroup,
  availableSupport,
  busy,
  doNotDisturb,
}

enum PersonalProfileVisibility {
  everyone('public', 'profile.visibility.public'),
  friendsAndMainFleet(
    'friendsAndMainFleet',
    'profile.visibility.friendsAndMainFleet',
  ),
  friendsOnly('friendsOnly', 'profile.visibility.friendsOnly'),
  friendsFleetAndOrganizations(
    'friendsFleetAndOrganizations',
    'profile.visibility.related',
  ),
  onlyMe('private', 'profile.visibility.private');

  const PersonalProfileVisibility(this.bridgeValue, this.labelKey);
  final String bridgeValue;
  final String labelKey;
  static PersonalProfileVisibility fromBridgeValue(String? value) {
    return PersonalProfileVisibility.values.firstWhere(
      (visibility) => visibility.bridgeValue == value,
      orElse: () => PersonalProfileVisibility.onlyMe,
    );
  }
}

enum PersonalProfileModuleSize {
  one(1),
  two(2),
  three(3);

  const PersonalProfileModuleSize(this.span);
  final int span;
}

enum PersonalProfileTagCategory {
  command,
  ship,
  airCombat,
  groundCombat,
  recon,
  industry,
  medical,
  logistics,
}

enum PersonalProfileAffiliationKind { officialFleet, featuredCommunity }

abstract final class PersonalProfileModuleIds {
  static const collaborationProfile = 'collaboration-profile';
  static const favoriteShips = 'favorite-ships';
  static const hangarSummary = 'hangar-summary';
  static const skilledRoles = 'skilled-roles';
  static const supportCapabilities = 'support-capabilities';
  static const participationInterests = 'participation-interests';
  static const shipWishlist = 'ship-wishlist';
  static bool isFavorite(String id) =>
      id == favoriteShips ||
      RegExp(r'^favorite-ships-[1-9][0-9]{0,3}$').hasMatch(id);
  static String typeOf(String id) => isFavorite(id) ? favoriteShips : id;
}

@immutable
final class PersonalProfileModuleLayoutItem {
  const PersonalProfileModuleLayoutItem({
    required this.moduleId,
    required this.size,
    required this.isVisible,
    required this.position,
    this.favoriteShipIds,
    this.showcaseExtra,
    this.achievementIds,
  });

  final String moduleId;
  final PersonalProfileModuleSize size;
  final bool isVisible;
  final int position;

  /// Null is the pre-module selection format. Empty is an explicit selection.
  final List<String>? favoriteShipIds;

  /// `favoriteShowcaseExtra`: the 4th showcase ship, never in [favoriteShipIds].
  /// Null where the page cannot hold it (see [PersonalProfileFavoriteExtra]).
  final List<String>? showcaseExtra;

  /// Extra achievement groups live only in the remote page layout.
  final List<String>? achievementIds;

  PersonalProfileModuleLayoutItem copyWith({
    PersonalProfileModuleSize? size,
    bool? isVisible,
    int? position,
    List<String>? favoriteShipIds,
    List<String>? achievementIds,
  }) {
    return PersonalProfileModuleLayoutItem(
      moduleId: moduleId,
      size: size ?? this.size,
      isVisible: isVisible ?? this.isVisible,
      position: position ?? this.position,
      favoriteShipIds: favoriteShipIds ?? this.favoriteShipIds,
      showcaseExtra: showcaseExtra,
      achievementIds: achievementIds ?? this.achievementIds,
    );
  }
}

@immutable
final class PersonalProfileAvailabilityWindow {
  const PersonalProfileAvailabilityWindow({
    this.dayGroup = PersonalProfileDayGroup.weekdays,
    List<int>? days,
    required this.startTime,
    required this.endTime,
    // Keep the public constructor name while retaining the old day-group default.
    // ignore: prefer_initializing_formals
  }) : _days = days;

  final PersonalProfileDayGroup dayGroup;
  final List<int>? _days;
  List<int> get days =>
      _days ??
      (dayGroup == PersonalProfileDayGroup.weekdays
          ? const [1, 2, 3, 4, 5]
          : const [6, 0]);
  final String startTime;
  final String endTime;
  bool get endsNextDay => endTime.compareTo(startTime) <= 0;

  Map<String, Object?> toJson() => {
    'days': days,
    'startTime': startTime,
    'endTime': endTime,
  };
}

@immutable
final class PersonalProfilePlayStyle {
  const PersonalProfilePlayStyle({
    this.roles,
    this.interests,
    this.support,
    this.mainRole,
  });
  final List<String>? roles, interests, support;
  final String? mainRole; // One of [roles]; '' clears, null keeps (11-05).
  Map<String, Object?> toJson() => {
    if (roles != null) 'roles': roles,
    if (interests != null) 'interests': interests,
    if (support != null) 'support': support,
    if (mainRole != null) 'mainRole': mainRole,
  };
}

@immutable
final class PersonalProfileSchedule {
  const PersonalProfileSchedule({
    required this.timeZoneId,
    required this.rhythm,
    required this.windows,
  });
  final String timeZoneId;
  final PersonalProfileActivityRhythm rhythm;
  final List<PersonalProfileAvailabilityWindow> windows;
  Map<String, Object?> toJson() => {
    'timeZoneId': timeZoneId,
    'rhythm': rhythm.name,
    'windows': [for (final window in windows) window.toJson()],
  };
}

@immutable
final class PersonalProfileTagValue {
  const PersonalProfileTagValue({
    required this.labelKey,
    required this.category,
    this.isPrimary = false,
    this.displayLabel,
  });

  final String labelKey;
  final PersonalProfileTagCategory category;
  final bool isPrimary;
  final String? displayLabel;
}

@immutable
final class PersonalProfileAffiliationSummary {
  const PersonalProfileAffiliationSummary({
    required this.kind,
    required this.name,
    required this.code,
    required this.positionLabelKey,
    this.logoUrl,
    this.logoImageData,
  });

  final PersonalProfileAffiliationKind kind;
  final String name;
  final String code;
  final String positionLabelKey;

  /// Viewer-authorized HTTPS logo supplied with the current affiliation.
  final String? logoUrl;

  /// Viewer-authorized PNG/JPEG data URI supplied with the current affiliation.
  final String? logoImageData;
}

@immutable
final class PersonalProfileShipIdentity {
  const PersonalProfileShipIdentity({
    required this.runtimeId,
    required this.englishName,
    required this.simplifiedChineseName,
    required this.traditionalChineseName,
    this.catalogId,
    this.nickname,
  });

  final String runtimeId;
  final String englishName;
  final String simplifiedChineseName;
  final String traditionalChineseName;

  /// Local instance label; never part of the published model identity.
  final String? nickname;

  /// Canonical model identity, distinct from an instance or legacy runtime ID.
  final String? catalogId;
}

@immutable
final class PersonalProfileShipSummary {
  const PersonalProfileShipSummary({
    required this.identity,
    required this.manufacturer,
    required this.imageAsset,
    required this.roleKey,
    required this.crewLabel,
    required this.sizeKey,
    required this.valueLabel,
    this.valueLabelKey = 'profile.shipData.officialValue',
    this.thumbnailAsset,
    this.catalogIconKey,
    this.formerlyOwned = false,
    this.deliveryStatus,
    this.mine,
  });

  final PersonalProfileShipIdentity identity;
  final String manufacturer;
  final String imageAsset;
  final String roleKey;
  final String crewLabel;
  final String sizeKey;
  final String valueLabel;
  final String valueLabelKey;
  final String? thumbnailAsset;
  final String? catalogIconKey;
  final bool formerlyOwned;
  final String? deliveryStatus;
  final ShipInfoMine? mine;

  PersonalProfileShipSummary withFormerOwnership(bool value) =>
      PersonalProfileShipSummary(
        identity: identity,
        manufacturer: manufacturer,
        imageAsset: imageAsset,
        roleKey: roleKey,
        crewLabel: crewLabel,
        sizeKey: sizeKey,
        valueLabel: valueLabel,
        valueLabelKey: valueLabelKey,
        thumbnailAsset: thumbnailAsset,
        catalogIconKey: catalogIconKey,
        formerlyOwned: value,
        deliveryStatus: deliveryStatus,
        mine: mine,
      );
}

@immutable
final class PersonalProfileHangarCategorySlice {
  const PersonalProfileHangarCategorySlice({
    required this.labelKey,
    required this.count,
    required this.category,
  });

  final String labelKey;
  final int count;
  final PersonalProfileTagCategory category;
}

@immutable
final class PersonalProfileHangarSummary {
  const PersonalProfileHangarSummary({
    required this.shipCount,
    required this.manufacturerCount,
    required this.primaryRoleKey,
    required this.estimatedValueLabel,
    required this.categories,
    required this.recentlyAddedShip,
    required this.recentlyAddedShipImageAsset,
    required this.recentlyAddedAtLabel,
    required this.sourceLabelKey,
    required this.syncedAtLabel,
    this.isAvailable = true,
    this.unresolvedFavoriteCount = 0,
    this.unpricedCount,
  });

  const PersonalProfileHangarSummary.empty({this.unresolvedFavoriteCount = 0})
    : unpricedCount = null,
      shipCount = 0,
      manufacturerCount = 0,
      primaryRoleKey = '',
      estimatedValueLabel = '',
      categories = const [],
      recentlyAddedShip = null,
      recentlyAddedShipImageAsset = '',
      recentlyAddedAtLabel = '',
      sourceLabelKey = '',
      syncedAtLabel = '',
      isAvailable = false;

  final int shipCount;
  final bool isAvailable;
  final int unresolvedFavoriteCount;
  final int? unpricedCount;
  final int manufacturerCount;
  final String primaryRoleKey;
  final String estimatedValueLabel;
  final List<PersonalProfileHangarCategorySlice> categories;
  final PersonalProfileShipIdentity? recentlyAddedShip;
  final String recentlyAddedShipImageAsset;
  final String recentlyAddedAtLabel;
  final String sourceLabelKey;
  final String syncedAtLabel;
}

/// Identity is shared by every projection of the same response.
@immutable
final class ProfileBackgroundReset {
  const ProfileBackgroundReset(this.previousWallpaperId, this.setId);

  final String previousWallpaperId;
  final String setId;
  static ProfileBackgroundReset? tryParse(Object? value) {
    if (value case {
      'previousWallpaperId': final String previous,
      'setId': final String set,
    }) {
      if (previous.length <= 80 &&
          previous != 'none' &&
          RegExp(r'^[a-z0-9][a-z0-9-]*$').hasMatch(previous) &&
          set.length <= 100 &&
          RegExp(r'^wallpapers\.[a-z0-9][a-z0-9._-]*$').hasMatch(set)) {
        return ProfileBackgroundReset(previous, set);
      }
    }
    return null;
  }
}

@immutable
final class PersonalProfileSnapshot {
  const PersonalProfileSnapshot.signedOut()
    : availability = PersonalProfileAvailability.signedOut,
      cachedAtUtc = null,
      transientReadFailure = false,
      presentation = null,
      local = null,
      allowEditing = false,
      failureKey = null,
      callSign = '',
      gameHandle = '',
      about = '',
      avatarStyle = 0,
      avatarImageData = null,
      wallpaperId = 'none',
      backgroundReset = null,
      visibility = PersonalProfileVisibility.onlyMe,
      presenceIntent = PersonalProfilePresenceIntent.none,
      affiliations = const [],
      availabilityWindows = const [],
      timeZoneLabel = '',
      gameplayMinutes = null,
      activityRhythm = PersonalProfileActivityRhythm.casual,
      hasActivityRhythm = false,
      roles = const [],
      participationInterests = const [],
      supportCapabilities = const [],
      shipWishlist = const [],
      favoriteShips = const [],
      hangarSummary = const PersonalProfileHangarSummary.empty(),
      moduleLayout = const [],
      restricted = false,
      publicTradeWindow = null,
      defaultedPage = false,
      nameMasked = false,
      publicFacts = null,
      accountFacts = null,
      showcaseData = PersonalProfileShowcaseData.none,
      affiliationStatus = null;

  const PersonalProfileSnapshot.unavailable({
    this.failureKey = 'profile.error.unavailable',
    this.transientReadFailure = false,
  }) : availability = PersonalProfileAvailability.unavailable,
       cachedAtUtc = null,
       presentation = null,
       local = null,
       allowEditing = false,
       callSign = '',
       gameHandle = '',
       about = '',
       avatarStyle = 0,
       avatarImageData = null,
       wallpaperId = 'none',
       backgroundReset = null,
       visibility = PersonalProfileVisibility.onlyMe,
       presenceIntent = PersonalProfilePresenceIntent.none,
       affiliations = const [],
       availabilityWindows = const [],
       timeZoneLabel = '',
       gameplayMinutes = null,
       activityRhythm = PersonalProfileActivityRhythm.casual,
       hasActivityRhythm = false,
       roles = const [],
       participationInterests = const [],
       supportCapabilities = const [],
       shipWishlist = const [],
       favoriteShips = const [],
       hangarSummary = const PersonalProfileHangarSummary.empty(),
       moduleLayout = const [],
       restricted = false,
       publicTradeWindow = null,
       defaultedPage = false,
       nameMasked = false,
       publicFacts = null,
       accountFacts = null,
       showcaseData = PersonalProfileShowcaseData.none,
       affiliationStatus = null;

  const PersonalProfileSnapshot.available({
    this.cachedAtUtc,
    this.presentation,
    this.avatarImageData,
    required this.callSign,
    required this.gameHandle,
    required this.about,
    required this.avatarStyle,
    required this.wallpaperId,
    this.backgroundReset,
    required this.visibility,
    required this.presenceIntent,
    required this.affiliations,
    required this.availabilityWindows,
    required this.timeZoneLabel,
    required this.gameplayMinutes,
    required this.activityRhythm,
    this.hasActivityRhythm = false,
    required this.roles,
    required this.participationInterests,
    required this.supportCapabilities,
    required this.shipWishlist,
    required this.favoriteShips,
    required this.hangarSummary,
    required this.moduleLayout,
    this.allowEditing = true,
    this.failureKey,
    this.local,
    this.restricted = false,
    this.publicTradeWindow,
    this.defaultedPage = false,
    this.nameMasked = false,
    this.publicFacts,
    this.accountFacts,
    this.showcaseData = PersonalProfileShowcaseData.none,
    this.affiliationStatus,
  }) : availability = PersonalProfileAvailability.available,
       transientReadFailure = false;

  /// Visitor outside the visibility: only the always-public header came back.
  final bool restricted;
  final PersonalProfilePublicTradeWindow? publicTradeWindow;

  /// The owner never chose a visibility: the page is not "set to" private.
  final bool defaultedPage;

  /// The name is masked until this viewer has a trade with the owner.
  final bool nameMasked;
  final PersonalProfilePublicFacts? publicFacts;

  /// Optional facts authorized by a full visitor page, separate from header facts.
  final PersonalProfilePublicFacts? accountFacts;
  final PersonalProfileShowcaseData showcaseData;

  /// The visitor's organization slot state; null from older servers (10-29).
  final String? affiliationStatus;

  final PersonalProfileLocalView? local;

  // Original saved observation for readonly cache, never the reread time.
  final DateTime? cachedAtUtc;
  final PersonalProfilePresentation? presentation;
  final PersonalProfileAvailability availability;
  final bool transientReadFailure;
  final bool allowEditing;
  final String? failureKey;
  final String callSign;
  final String gameHandle;
  final String about;
  final int avatarStyle;
  final String? avatarImageData;
  final String wallpaperId;
  final ProfileBackgroundReset? backgroundReset;
  final PersonalProfileVisibility visibility;
  final PersonalProfilePresenceIntent presenceIntent;
  final List<PersonalProfileAffiliationSummary> affiliations;
  final List<PersonalProfileAvailabilityWindow> availabilityWindows;
  final String timeZoneLabel;

  /// Null means the account profile did not return a playtime observation.
  final int? gameplayMinutes;
  final PersonalProfileActivityRhythm activityRhythm;
  final bool hasActivityRhythm;
  final List<PersonalProfileTagValue> roles;
  final List<PersonalProfileTagValue> participationInterests;
  final List<PersonalProfileTagValue> supportCapabilities;
  final List<PersonalProfileTagValue> shipWishlist;
  final List<PersonalProfileShipSummary> favoriteShips;
  final PersonalProfileHangarSummary hangarSummary;
  final List<PersonalProfileModuleLayoutItem> moduleLayout;

  bool get isPublic => visibility == PersonalProfileVisibility.everyone;
}

@immutable
final class PersonalProfileProjection {
  const PersonalProfileProjection({
    this.avatarImageData,
    required this.availability,
    required this.operation,
    required this.callSign,
    required this.gameHandle,
    required this.about,
    required this.avatarStyle,
    required this.wallpaperId,
    this.backgroundReset,
    required this.visibility,
    required this.presenceIntent,
    required this.affiliations,
    required this.availabilityWindows,
    required this.timeZoneLabel,
    required this.gameplayMinutes,
    required this.activityRhythm,
    this.hasActivityRhythm = false,
    required this.roles,
    required this.participationInterests,
    required this.supportCapabilities,
    required this.shipWishlist,
    required this.favoriteShips,
    required this.hangarSummary,
    required this.moduleLayout,
    required this.allowEditing,
    this.failureKey,
    this.local,
    this.synchronizedAtUtc,
    this.refreshFailed = false,
    this.restricted = false,
    this.publicTradeWindow,
    this.defaultedPage = false,
    this.nameMasked = false,
    this.publicFacts,
    this.accountFacts,
    this.showcaseData = PersonalProfileShowcaseData.none,
    this.affiliationStatus,
  });

  const PersonalProfileProjection.loading()
    : this(
        availability: PersonalProfileAvailability.loading,
        operation: PersonalProfileOperation.none,
        callSign: '',
        gameHandle: '',
        about: '',
        avatarStyle: 0,
        wallpaperId: 'none',
        visibility: PersonalProfileVisibility.onlyMe,
        presenceIntent: PersonalProfilePresenceIntent.none,
        affiliations: const [],
        availabilityWindows: const [],
        timeZoneLabel: '',
        gameplayMinutes: null,
        activityRhythm: PersonalProfileActivityRhythm.casual,
        roles: const [],
        participationInterests: const [],
        supportCapabilities: const [],
        shipWishlist: const [],
        favoriteShips: const [],
        hangarSummary: const PersonalProfileHangarSummary.empty(),
        moduleLayout: const [],
        allowEditing: false,
      );

  final PersonalProfileAvailability availability;
  final PersonalProfileOperation operation;
  final String? avatarImageData;
  final PersonalProfileLocalView? local;
  final String callSign;
  final String gameHandle;
  final String about;
  final int avatarStyle;
  final String wallpaperId;
  final ProfileBackgroundReset? backgroundReset;
  final PersonalProfileVisibility visibility;
  final PersonalProfilePresenceIntent presenceIntent;
  final List<PersonalProfileAffiliationSummary> affiliations;
  final List<PersonalProfileAvailabilityWindow> availabilityWindows;
  final String timeZoneLabel;
  final int? gameplayMinutes;
  final PersonalProfileActivityRhythm activityRhythm;
  final bool hasActivityRhythm;
  final List<PersonalProfileTagValue> roles;
  final List<PersonalProfileTagValue> participationInterests;
  final List<PersonalProfileTagValue> supportCapabilities;
  final List<PersonalProfileTagValue> shipWishlist;
  final List<PersonalProfileShipSummary> favoriteShips;
  final PersonalProfileHangarSummary hangarSummary;
  final List<PersonalProfileModuleLayoutItem> moduleLayout;
  final bool allowEditing;
  final String? failureKey;

  final DateTime? synchronizedAtUtc;
  final bool refreshFailed;

  final bool restricted;
  final PersonalProfilePublicTradeWindow? publicTradeWindow;

  final bool defaultedPage;

  final bool nameMasked;
  final PersonalProfilePublicFacts? publicFacts;

  /// Optional facts authorized by a full visitor page, separate from header facts.
  final PersonalProfilePublicFacts? accountFacts;
  final PersonalProfileShowcaseData showcaseData;

  final String? affiliationStatus;

  bool get isPublic => visibility == PersonalProfileVisibility.everyone;

  bool get canEdit =>
      availability == PersonalProfileAvailability.available &&
      allowEditing &&
      operation == PersonalProfileOperation.none;

  PersonalProfileProjection copyWith({
    List<PersonalProfileAffiliationSummary>? affiliations,
    String? avatarImageData,
    PersonalProfileOperation? operation,
    String? callSign,
    String? about,
    int? avatarStyle,
    String? wallpaperId,
    PersonalProfileVisibility? visibility,
    String? failureKey,
    bool clearFailure = false,
    bool? allowEditing,
    DateTime? synchronizedAtUtc,
    bool? refreshFailed,
    String? affiliationStatus,
  }) {
    return PersonalProfileProjection(
      availability: availability,
      operation: operation ?? this.operation,
      callSign: callSign ?? this.callSign,
      gameHandle: gameHandle,
      about: about ?? this.about,
      avatarStyle: avatarStyle ?? this.avatarStyle,
      avatarImageData: avatarImageData ?? this.avatarImageData,
      wallpaperId: wallpaperId ?? this.wallpaperId,
      backgroundReset: backgroundReset,
      visibility: visibility ?? this.visibility,
      presenceIntent: presenceIntent,
      affiliations: affiliations ?? this.affiliations,
      availabilityWindows: availabilityWindows,
      timeZoneLabel: timeZoneLabel,
      gameplayMinutes: gameplayMinutes,
      activityRhythm: activityRhythm,
      hasActivityRhythm: hasActivityRhythm,
      roles: roles,
      participationInterests: participationInterests,
      supportCapabilities: supportCapabilities,
      shipWishlist: shipWishlist,
      favoriteShips: favoriteShips,
      hangarSummary: hangarSummary,
      moduleLayout: moduleLayout,
      allowEditing: allowEditing ?? this.allowEditing,
      local: local,
      failureKey: clearFailure ? null : failureKey ?? this.failureKey,
      synchronizedAtUtc: synchronizedAtUtc ?? this.synchronizedAtUtc,
      refreshFailed: refreshFailed ?? this.refreshFailed,
      restricted: restricted,
      publicTradeWindow: publicTradeWindow,
      defaultedPage: defaultedPage,
      nameMasked: nameMasked,
      publicFacts: publicFacts,
      accountFacts: accountFacts,
      showcaseData: showcaseData,
      affiliationStatus: affiliationStatus ?? this.affiliationStatus,
    );
  }

  factory PersonalProfileProjection.fromSnapshot(
    PersonalProfileSnapshot snapshot,
  ) {
    return PersonalProfileProjection(
      availability: snapshot.availability,
      operation: PersonalProfileOperation.none,
      callSign: snapshot.callSign,
      gameHandle: snapshot.gameHandle,
      about: snapshot.about,
      avatarStyle: snapshot.avatarStyle,
      avatarImageData: snapshot.avatarImageData,
      wallpaperId: snapshot.wallpaperId,
      backgroundReset: snapshot.backgroundReset,
      visibility: snapshot.visibility,
      presenceIntent: snapshot.presenceIntent,
      affiliations: List.unmodifiable(snapshot.affiliations),
      availabilityWindows: List.unmodifiable(snapshot.availabilityWindows),
      timeZoneLabel: snapshot.timeZoneLabel,
      gameplayMinutes: snapshot.gameplayMinutes,
      activityRhythm: snapshot.activityRhythm,
      hasActivityRhythm:
          snapshot.hasActivityRhythm ||
          snapshot.presentation?.content['activityRhythm'] == '休闲',
      roles: List.unmodifiable(snapshot.roles),
      participationInterests: List.unmodifiable(
        snapshot.participationInterests,
      ),
      supportCapabilities: List.unmodifiable(snapshot.supportCapabilities),
      shipWishlist: List.unmodifiable(snapshot.shipWishlist),
      favoriteShips: List.unmodifiable(snapshot.favoriteShips),
      hangarSummary: snapshot.hangarSummary,
      moduleLayout: List.unmodifiable(snapshot.moduleLayout),
      allowEditing: snapshot.allowEditing,
      local: snapshot.local,
      failureKey: snapshot.failureKey,
      restricted: snapshot.restricted,
      publicTradeWindow: snapshot.publicTradeWindow,
      defaultedPage: snapshot.defaultedPage,
      nameMasked: snapshot.nameMasked,
      publicFacts: snapshot.publicFacts,
      accountFacts: snapshot.accountFacts,
      showcaseData: snapshot.showcaseData,
      affiliationStatus: snapshot.affiliationStatus,
    );
  }
}
