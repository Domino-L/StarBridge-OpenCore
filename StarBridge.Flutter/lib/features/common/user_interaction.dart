import 'package:flutter/material.dart';

import '../../app/routing/user_page_navigation.dart';
export '../../app/routing/user_page_navigation.dart';

import '../friends/friends_module.dart';
import '../personal_profile/personal_profile_models.dart';

/// Account references come from authenticated projections.
class UserTarget {
  const UserTarget(
    this.source,
    this.reference, {
    this.contextRef,
    this.query = '',
  });
  const UserTarget.community(String context, String member, {String query = ''})
    : this('community', member, contextRef: context, query: query);
  final String source, reference, query;
  final String? contextRef;
  Map<String, Object?> get payload => {
    'source': source,
    'reference': reference,
    'contextRef': ?contextRef,
    'query': query,
  };
}

enum ProfileSaluteResult {
  created,
  alreadyToday,
  denied,
  self,
  unavailable,
  login,
}

abstract interface class ProfileSalutePort {
  Future<ProfileSaluteResult> salute(String businessSubjectId);
}

abstract interface class UserInteractionPort {
  Stream<void> get invalidations;
  Future<PersonalProfileSnapshot> profile(UserTarget target);
  Future<FriendRow?> social(UserTarget target);
  Future<FriendCommandResult> execute(String action, String reference);
  Future<void> close();
}

abstract interface class RsiCitizenLinkPort {
  Future<bool> openRsiCitizen(String handle);
}

abstract interface class OfficialFleetSocialEntry {
  bool get officialFleetSocialAvailable;
}

class UserInteractionScope extends InheritedWidget {
  const UserInteractionScope({
    required this.navigation,
    required this.port,

    required super.child,
    super.key,
  });
  final UserPageNavigation navigation;
  final UserInteractionPort? port;

  static UserInteractionScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<UserInteractionScope>();
  @override
  bool updateShouldNotify(UserInteractionScope oldWidget) =>
      port != oldWidget.port || navigation != oldWidget.navigation;
}
