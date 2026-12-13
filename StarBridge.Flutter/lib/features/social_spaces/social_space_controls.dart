import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../app/presence/account_presence_scope.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../common/user_avatar_menu.dart';
import 'bridge_social_spaces.dart';
import 'lobby/space_avatar.dart';

String spaceText(BuildContext context, String key) =>
    AppStrings.of(context).text('spaces.$key');

/// C6 (D379, D429): the in-game menu shows this same page; management stays
/// in the main window. The listed actions are greyed out there with "do this
/// in the main window", never hidden. Absent in the client itself.
class SpaceClientOnlyScope extends InheritedWidget {
  const SpaceClientOnlyScope({
    required this.actions,
    required super.child,
    super.key,
  });

  /// Action ids: create, invite, settings, closeSpace, remove, transfer.
  final Set<String> actions;

  static bool blocks(BuildContext context, String id) =>
      context
          .dependOnInheritedWidgetOfExactType<SpaceClientOnlyScope>()
          ?.actions
          .contains(id) ??
      false;

  /// The action's label, with the reason when it is client-only.
  static String label(BuildContext context, String id) => blocks(context, id)
      ? '${spaceText(context, id)} · ${spaceText(context, 'clientOnly')}'
      : spaceText(context, id);

  @override
  bool updateShouldNotify(SpaceClientOnlyScope old) =>
      !setEquals(old.actions, actions);
}

class SpaceAction extends StatelessWidget {
  const SpaceAction({
    required this.id,
    this.action,
    this.primary = false,
    super.key,
  });

  final String id;
  final VoidCallback? action;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final clientOnly = SpaceClientOnlyScope.blocks(context, id);
    return StarBridgeActionButton(
      controlKey: Key('social-spaces-$id'),
      kind: primary ? StarBridgeActionKind.primary : StarBridgeActionKind.quiet,
      onActivate: action == null || clientOnly ? null : (_) => action!(),
      child: Text(SpaceClientOnlyScope.label(context, id)),
    );
  }
}

class SpaceNotice extends StatelessWidget {
  const SpaceNotice(this.id, {super.key});
  final String id;

  @override
  Widget build(BuildContext context) {
    final text = Semantics(
      liveRegion: true,
      child: Text(
        spaceText(context, 'error.$id'),
        style: TextStyle(color: context.tokens.colors.danger),
      ),
    );
    // A missing group/room scope offers the shell's authorization update,
    // only when the account says an update is needed (else it does nothing).
    final scope = AccountPresenceScope.maybeOf(context);
    final upgrade =
        id == 'authorize' &&
            scope?.account.value.needsAuthorizationUpgrade == true
        ? scope?.upgradeAuthorization
        : null;
    if (upgrade == null) return text;
    return Wrap(
      spacing: context.tokens.space.sm,
      runSpacing: context.tokens.space.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        text,
        StarBridgeActionButton(
          controlKey: const Key('social-spaces-upgrade-authorization'),
          onActivate: (_) => upgrade(),
          child: Text(spaceText(context, 'action.upgradeAuthorization')),
        ),
      ],
    );
  }
}

class _MemberProfile extends StatelessWidget {
  const _MemberProfile(this.member, this.name, this.child);

  final SocialSpaceMember member;
  final String name;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ref = member.profileRef;
    return UserAvatarMenu(
      name: name,
      isSelf: member.isSelf,
      target: ref == null ? null : UserTarget('market', ref),
      profileDisabledReason: !member.isSelf && ref == null
          ? AppStrings.of(context).text('avatar.profileUnavailable')
          : null,
      child: child,
    );
  }
}

Widget spaceMemberName(SocialSpaceMember member, String name) => Align(
  alignment: Alignment.centerLeft,
  child: _MemberProfile(member, name, Text(name)),
);

class SpaceMemberAvatar extends StatelessWidget {
  const SpaceMemberAvatar({
    required this.member,
    required this.name,
    super.key,
  });

  final SocialSpaceMember member;
  final String name;

  @override
  Widget build(BuildContext context) => _MemberProfile(
    member,
    name,
    SpaceAvatar(name: name, link: member.avatar, showInitial: !member.isSelf),
  );
}
