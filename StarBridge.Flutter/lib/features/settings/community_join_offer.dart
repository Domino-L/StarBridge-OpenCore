import 'community_member_override.dart';
import 'community_sharing.dart';
import 'local_privacy_controller.dart';

bool nobodySees(CommunitySharingScope scope) =>
    !scope.administratorsCanView && !scope.allMembersCanView;

/// One moment, in whatever offset. .NET keeps seven digits, and Dart six.
String _moment(String text) {
  final fraction = RegExp(r'\.\d+');
  final digits = fraction.stringMatch(text)?.substring(1) ?? '';
  final whole = DateTime.parse(text.replaceFirst(fraction, '')).toUtc();
  return '${whole.toIso8601String()} ${digits.padRight(7, '0')}';
}

extension CommunityJoinOffer on LocalPrivacyController {
  /// For a membership without a choice of its own, after an earlier membership
  /// he had chosen for: nothing shared, and nobody let in whom he had kept out.
  /// People he had set up by name see nothing until he does so again.
  CommunitySharingScope? joinOffer(CommunitySharingTarget target) {
    final code = target.code.toLowerCase();
    final settings = savedSettings;
    if (settings == null) return null;
    final earlier = leaveCommunitiesUnanswered(settings).communities
        ?.where((row) => row.code.toLowerCase() == code)
        .firstOrNull;
    if (earlier == null || target.matches(earlier)) return null;
    final rules = earlier.memberOverrides;
    return CommunitySharingScope(
      code: target.code,
      joinedAt: target.joinedAt,
      fields: 0,
      administratorsCanView: earlier.administratorsCanView,
      allMembersCanView: earlier.allMembersCanView,
      // Only to tell whom to let in; people are not in groups any more.
      visibilityGroupIds:
          earlier.administratorsCanView || earlier.allMembersCanView
          ? const []
          : earlier.visibilityGroupIds,
      memberOverrides: rules == null
          ? null
          : [
              for (final rule in rules)
                CommunityMemberOverride(
                  accountId: rule.accountId,
                  joinedAt: rule.joinedAt,
                  fields: 0,
                ),
            ],
    );
  }

  /// Nothing is ticked where he was before, or where nobody knows: settings
  /// from before organizations had their own do not tell.
  bool joinsUnticked(CommunitySharingTarget target) =>
      savedSettings?.communities == null || joinOffer(target) != null;

  /// Whether he has been a member for some time without a row of his own: he
  /// shares activity with it, or has answered for one he joined later. [hangar]
  /// tells about ships, null when that cannot be read.
  bool joinedBefore(
    CommunitySharingTarget target, {
    required bool activity,
    required bool? hangar,
  }) {
    final joined = DateTime.parse(target.joinedAt);
    return activity ||
        hangar != false ||
        (communityTargets?.communities ?? const <CommunitySharingTarget>[]).any(
          (other) =>
              DateTime.parse(other.joinedAt).isAfter(joined) &&
              (savedSettings?.communities?.any(other.matches) ?? false),
        );
  }

  /// [scope] as the first choice for a membership. A limit counts only for one
  /// membership of the person it is for, so whoever was hidden and joined again
  /// is hidden again, and whoever was let in is hidden until he does so again.
  /// When the members cannot be read nothing is shared: null,
  /// or for a refusal a row that lets nobody in.
  Future<CommunitySharingScope?> withCurrentLimits(
    CommunitySharingScope scope, {
    bool sharing = false,
  }) async {
    final rules = scope.memberOverrides ?? const <CommunityMemberOverride>[];
    if (rules.isEmpty) return scope;
    try {
      final joined = {
        for (final member in await readCommunityMembers(scope))
          member.accountId.toLowerCase(): member.joinedAt,
      };
      return scope.copyWith(
        memberOverrides: [
          for (final rule in rules)
            if (joined[rule.accountId.toLowerCase()] case final since?
                when _moment(since) != _moment(rule.joinedAt))
              CommunityMemberOverride(
                accountId: rule.accountId,
                joinedAt: since,
                fields: 0,
              )
            else
              rule,
        ],
      );
    } on Object {
      if (sharing || scope.fields != 0) return null;
      return scope.copyWith(
        administratorsCanView: false,
        allMembersCanView: false,
      );
    }
  }
}
