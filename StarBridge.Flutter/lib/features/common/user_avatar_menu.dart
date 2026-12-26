import '../../app/routing/chat_window_entry.dart';
import '../../design_system/icons/standard_icon.dart';

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../friends/friends_module.dart';
import 'own_profile_card.dart';
import 'profile_name_hover.dart';
import '../personal_profile/profile_card_wallpaper.dart';
import 'user_interaction.dart';
import 'user_profile_page.dart';
import 'social_read_activity.dart';
import '../../shared/profile_card_header.dart';
import '../personal_profile/personal_profile_wallpaper_catalog.dart';
import '../personal_profile/personal_profile_models.dart';

import 'package:starbridge_interaction/starbridge_interaction.dart';

export 'user_interaction.dart' show UserTarget;
import 'friend_command_outcome.dart';
export 'friend_command_outcome.dart';

import '../../app/localization/app_strings.dart';
import '../../app/routing/open_destination_intent.dart';
import '../../design_system/interaction/starbridge_menu_anchor.dart';
import '../../design_system/interaction/starbridge_menu_open_requests.dart';
import '../../design_system/interaction/starbridge_context_region.dart';
import '../../design_system/interaction/starbridge_action_row.dart';
import '../../design_system/interaction/starbridge_tooltip.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../platform/window/native_viewport_visibility.dart';
import '../../design_system/tokens/starbridge_tokens.dart';

/// Callers supply only actions backed by their current account-scoped targets.
/// Display names and avatar URLs are never used as user identifiers.
class AvatarMenuAction {
  const AvatarMenuAction(
    this.label,
    this.onPressed, {
    this.color,
    this.disabledReason,
  });
  final String label;
  final VoidCallback? onPressed;
  final Color? color;
  final String? disabledReason;
}

class UserAvatarMenu extends StatefulWidget {
  const UserAvatarMenu({
    required this.name,
    required this.child,
    this.isSelf = false,
    this.hoverName = false,
    this.onPrimary,
    this.onViewProfile,
    this.profileDisabledReason,
    this.target,
    this.includeSocialActions = true,
    this.listPresenceKey,
    this.includeNameInHint = false,
    this.avatarImageData,
    this.avatarBytes,
    this.actions = const [],
    this.openRequests,
    super.key,
  });
  final String name;
  final Widget child;
  final bool isSelf, hoverName;
  final VoidCallback? onPrimary;
  final VoidCallback? onViewProfile;
  final String? profileDisabledReason;
  final UserTarget? target;
  final bool includeSocialActions;

  /// The existing list projection, never a reason to fetch presence.
  /// Null means unknown, expired or not shared.
  final String? listPresenceKey;

  /// For compact identity-only anchors: one bubble conveys both the person's
  /// name and the menu action, rather than two nested hints at one position.
  final bool includeNameInHint;
  final String? avatarImageData;
  final Uint8List? avatarBytes;
  final List<AvatarMenuAction> actions;

  /// Lets an enclosing surface open this menu (a home friend card, D945).
  final StarBridgeMenuOpenRequests? openRequests;

  @override
  State<UserAvatarMenu> createState() => _UserAvatarMenuState();
}

class _UserAvatarMenuState extends State<UserAvatarMenu>
    with StarBridgeMenuOpenRequestsHost<UserAvatarMenu> {
  @override
  StarBridgeMenuOpenRequests? openRequestsOf(UserAvatarMenu w) =>
      w.openRequests;
  FriendRow? social;
  PersonalProfileSnapshot? cardProfile;
  String? wallpaperId, profileHandle;
  // Only a readable, unmasked visitor page lets an ID the list does not show
  // onto the card.
  bool profileNameShown = false;
  // The visitor page's own verdict (Host-decided): grey 查看个人页面.
  bool notVisible = false;
  int _wallpaperEpoch = 0;
  bool loading = false, busy = false;
  bool failed = false;
  InteractionSource _readSource = InteractionSource.programmatic;
  int epoch = 0;
  int _menuRevision = 0;

  /// The portrait keeps its element when the menu scope is re-keyed for a
  /// renewed target (user report 2026-10-29: avatars reloading in an idle
  /// chat whenever the access reference changed).
  final _portrait = GlobalKey();
  StreamSubscription<void>? subscription;
  UserInteractionPort? boundPort;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final port = UserInteractionScope.maybeOf(context)?.port;
    if (identical(boundPort, port)) return;
    epoch++;
    _menuRevision++;
    social = null;
    wallpaperId = null;
    profileHandle = null;
    cardProfile = null;
    profileNameShown = false;
    notVisible = false;
    failed = false;
    loading = false;
    busy = false;
    subscription?.cancel();
    boundPort = port;
    subscription = port?.invalidations.listen((_) {
      epoch++;
      _menuRevision++;
      if (mounted) {
        setState(() {
          social = null;
          wallpaperId = null;
          profileHandle = null;
          cardProfile = null;
          profileNameShown = false;
          notVisible = false;
          failed = false;
          loading = false;
          busy = false;
        });
      }
    });
  }

  @override
  void didUpdateWidget(UserAvatarMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.target?.reference != widget.target?.reference ||
        oldWidget.target?.source != widget.target?.source ||
        oldWidget.target?.contextRef != widget.target?.contextRef ||
        oldWidget.target?.query != widget.target?.query ||
        oldWidget.profileDisabledReason != widget.profileDisabledReason ||
        oldWidget.isSelf != widget.isSelf ||
        oldWidget.includeSocialActions != widget.includeSocialActions) {
      epoch++;
      _menuRevision++;
      social = null;
      wallpaperId = null;
      profileHandle = null;
      cardProfile = null;
      profileNameShown = false;
      notVisible = false;
      failed = false;
      loading = false;
      busy = false;
    }
  }

  @override
  void dispose() {
    epoch++;
    subscription?.cancel();
    super.dispose();
  }

  Future<void> loadSocial(InteractionSource source) async {
    final target = widget.target, port = boundPort;
    if (widget.isSelf || target == null || port == null || busy) {
      return;
    }
    final current = ++epoch;
    final wallpaperEpoch = ++_wallpaperEpoch;
    setState(() {
      _readSource = source;
      loading = true;
      social = null;
      wallpaperId = null;
      profileHandle = null;
      cardProfile = null;
      profileNameShown = false;
      notVisible = false;
      failed = false;
    });
    FriendRow? result;
    var readFailed = false;
    final supportsSocial =
        target.source != 'market' &&
        (target.source != 'officialFleet' ||
            port is OfficialFleetSocialEntry &&
                (port as OfficialFleetSocialEntry)
                    .officialFleetSocialAvailable);
    try {
      if (supportsSocial) {
        result = await port.social(target);
        if (target.source == 'officialFleet' && result == null) {
          readFailed = true;
        }
      }
    } on Object {
      readFailed = true;
    }
    if (!mounted || current != epoch) return;
    setState(() {
      social = result;
      loading = false;
      failed = readFailed;
    });
    if (wallpaperEpoch != _wallpaperEpoch ||
        readFailed ||
        (supportsSocial && result == null) ||
        result?.identityUnavailable == true ||
        result?.relationship == 'self' ||
        result?.relationship == 'blocked') {
      return;
    }
    try {
      // The full visitor page uses this same port. Social rows do not carry
      // visibility; the authorized snapshot's restricted flag decides it
      // (PersonalProfileView), rather than guessing from the relationship.
      final profile = await port
          .profile(target)
          .timeout(const Duration(seconds: 5));
      if (!mounted || current != epoch || wallpaperEpoch != _wallpaperEpoch) {
        return;
      }
      if (profile.restricted ||
          profile.failureKey == 'profile.visitor.notVisible') {
        setState(() {
          notVisible = true;
        });
        return;
      }
      // Match UserProfilePage's read-only guard; never display owner/local data.
      if (profile.availability != PersonalProfileAvailability.available ||
          profile.allowEditing ||
          profile.local != null ||
          profile.restricted) {
        return;
      }
      setState(() {
        cardProfile = profile;
        profileNameShown = !profile.nameMasked;
        profileHandle = profile.nameMasked ? null : profile.gameHandle;
        wallpaperId = PersonalProfileWallpaperCatalog.cardWallpaperId(
          profile.wallpaperId,
        );
      });
    } on Object {
      // Optional decoration: a failure or timeout keeps the page default.
    }
  }

  Future<void> execute(String action, FriendRow row) async {
    final port = boundPort, ref = row.targetRef;
    if (port == null || ref == null || busy) return;
    final current = epoch;
    setState(() => busy = true);
    FriendCommandResult result;
    try {
      result = await port.execute(action, ref);
    } on Object {
      result = const FriendCommandResult('unknown', error: 'outcomeUnknown');
    }
    if (!mounted || current != epoch) return;
    setState(() {
      busy = false;
      social = null;
      wallpaperId = null;
      profileHandle = null;
      cardProfile = null;
      profileNameShown = false;
      notVisible = false;
      failed = false;
    });
    showFriendCommandOutcome(context, result, action);
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final scope = UserInteractionScope.maybeOf(context);
    final social = this.social;
    final isSelf = widget.isSelf || social?.relationship == 'self';
    final target = widget.target;
    final onViewProfile =
        widget.onViewProfile ??
        userProfileOpener(
          context,
          target,
          avatarImageData:
              widget.avatarImageData ?? _inlineAvatar(widget.avatarBytes),
        );
    final actions = widget.actions;
    final listHandle = widget.target?.query ?? '';
    final handle = profileNameShown
        ? _firstHandle([social?.gameId, listHandle, profileHandle])
        : listHandle;
    final presence = _presenceKey(social, widget.listPresenceKey);
    final own = isSelf ? OwnProfileCardScope.maybeOf(context) : null;
    const ownProfile = OpenDestinationIntent('/profile');
    final canOpenSelf =
        isSelf &&
        (scope?.navigation.openSelf != null ||
            Actions.maybeFind<OpenDestinationIntent>(context) != null);
    StarBridgeMenuEntry entry(
      Object id,
      String label,
      FutureOr<void> Function()? callback, {
      Widget? icon,
      Color? color,
      String? disabledReason,
    }) => StarBridgeMenuEntry(
      id: id,
      label: label,
      disabledReason: disabledReason,
      onActivate: callback == null
          ? null
          : (source) =>
                unawaited(runStarBridgeActivation<void>(source, callback)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[icon, const SizedBox(width: 8)],
          Flexible(
            child: Text(
              label,
              style: color == null ? null : TextStyle(color: color),
            ),
          ),
        ],
      ),
    );
    // D565 (12-03): a primary click opens the profile directly; right-click,
    // long-press, Shift+F10 / the menu key or ArrowDown open this menu. With
    // no profile to open (disabled, unavailable) a click opens the menu so the
    // reason is shown instead of nothing happening.
    final FutureOr<void> Function()? openProfile =
        widget.profileDisabledReason != null || notVisible
        ? null
        : canOpenSelf
        ? () async {
            if (!context.mounted) return;
            if (scope?.navigation.openSelf != null) {
              await scope!.navigation.openSelf!(context);
            } else {
              Actions.invoke(context, ownProfile);
            }
          }
        : isSelf
        ? null
        : onViewProfile;
    final customIds = <String, int>{};
    Object customId(AvatarMenuAction action) => (
      'avatar-custom',
      action.label,
      customIds.update(action.label, (count) => count + 1, ifAbsent: () => 0),
    );
    final tokens = context.tokens;
    final menuWidth = tokens.density.controlHeight * 8;
    final gap = tokens.space.xs;
    final header = SizedBox(
      width: menuWidth - tokens.space.md * 2,
      child: _CardHeader(
        own: own,
        name: widget.name,
        handle: handle,
        avatarImageData:
            widget.avatarImageData ?? _inlineAvatar(widget.avatarBytes),
        presenceKey: presence,
        wallpaperId: wallpaperId,
        status: _status(strings, social, loading, failed, presence),
        statusTone: failed ? context.tokens.colors.warning : null,
        below: Padding(
          padding: EdgeInsetsDirectional.only(
            start: tokens.space.sm,
            end: tokens.space.sm,
            top: gap,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!isSelf && cardProfile != null)
                ProfileMiniFacts(profile: cardProfile!),
              if (loading)
                Padding(
                  // The loading row keeps its accepted 8 px slot and 4 px bar.
                  padding: const EdgeInsets.only(bottom: 8),
                  child: SocialReadActivity(
                    key: ValueKey(('avatar-social-read', epoch)),
                    source: _readSource,
                    opening: false,
                    label: strings.text('friends.loading'),
                    height:
                        ProgressIndicatorTheme.of(context).linearMinHeight ?? 4,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    return NativeViewportMenu(
      key: ValueKey(('avatar-menu-scope', _menuRevision)),
      builder: (onOpen, onClose) => StarBridgeMenuAnchor(
        semanticLabel: strings.text('avatar.menu'),
        semanticHint: widget.name,
        maximumSize: Size(menuWidth, tokens.density.controlHeight * 12),
        onOpen: onOpen,
        onOpenWithSource: (source) => unawaited(loadSocial(source)),
        onClose: () {
          _wallpaperEpoch++;
          wallpaperId = null;
          profileHandle = null;
          cardProfile = null;
          profileNameShown = false;
          // The primary click was built with the card's verdict; rebuild so
          // it does not keep reopening a closed card and reading again.
          if (notVisible) {
            notVisible = false;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) setState(() {});
            });
          }
          onClose();
        },
        // D583/D589: the shared profile header (wallpaper, framed avatar,
        // presence, name, @ID, one status line) heads the mini card.
        header: header,
        entries: [
          if (failed)
            entry(
              'avatar-retry',
              strings.text('avatar.retry'),
              busy ? null : () => loadSocial(currentStarBridgeActivationSource),
              icon: const StandardIcon(StandardIconSemantic.refresh, size: 18),
            ),
          entry(
            'avatar-view-profile',
            strings.text(isSelf ? 'navigation.profile' : 'avatar.viewProfile'),
            openProfile,
            // One place only (user 12-10): the greyed item carries the
            // reason; no separate line above it.
            disabledReason:
                widget.profileDisabledReason ??
                (notVisible
                    ? strings.text('avatar.profileNotVisible')
                    : !canOpenSelf && (isSelf || onViewProfile == null)
                    ? strings.text('avatar.profileUnavailable')
                    : null),
            icon: const StandardIcon(
              StandardIconSemantic.accountCircle,
              size: 18,
            ),
          ),
          if (!isSelf &&
              widget.includeSocialActions &&
              (social != null || loading || failed) &&
              scope != null &&
              scope.navigation.open != null &&
              !actions.any(
                (a) => a.label == strings.text('avatar.sendMessage'),
              ))
            entry(
              'avatar-send-message',
              strings.text('avatar.sendMessage'),
              busy ||
                      ChatWindowScope.disabledReason(context) != null ||
                      social?.chatTargetRef == null
                  ? null
                  : () => openFriendChat(context, social!),
              disabledReason:
                  ChatWindowScope.disabledReason(context) ??
                  (loading
                      ? strings.text('friends.loading')
                      : failed
                      ? strings.text('avatar.socialFailed')
                      : social?.chatTargetRef == null
                      ? strings.text(
                          social?.relationship == 'friend'
                              ? 'direct.menu.not_migrated'
                              : 'avatar.messageNeedsFriend',
                        )
                      : null),
              icon: const StandardIcon(
                StandardIconSemantic.chatBubble,
                size: 18,
              ),
            ),
          if (social case final row?
              when !isSelf && widget.includeSocialActions) ...[
            for (final action in row.actions.where(
              (a) => const ['send', 'accept', 'reject', 'cancel'].contains(a),
            ))
              entry(
                ('avatar-social', action),
                strings.text('friends.action.$action'),
                busy ? null : () => execute(action, row),
                icon: StandardIcon(switch (action) {
                  'send' => StandardIconSemantic.personAddAlt,
                  'accept' => StandardIconSemantic.checkCircle,
                  _ => StandardIconSemantic.close,
                }, size: 18),
              ),
          ],
          for (final action in actions)
            entry(
              customId(action),
              action.label,
              action.onPressed == null
                  ? null
                  : () {
                      if (context.mounted) action.onPressed!();
                    },
              color: action.color,
              disabledReason: action.disabledReason,
            ),
        ],
        builder: (context, controller, focus, toggle) {
          menuToggle = toggle;
          final hint = strings.text(
            openProfile == null ? 'avatar.menu' : 'avatar.openProfileHint',
          );
          // Inside an outer context menu (e.g. the visitor header, a member
          // row) the keyboard menu keys stay with that outer menu, as before;
          // right-click / long-press on the avatar itself still opens this
          // menu so its social actions stay reachable by mouse (review P1).
          final nested = StarBridgeContextMenuScope.maybeOf(context) != null;
          final anchor = StarBridgeContextClaim(
            onSecondary: () => toggle(InteractionSource.pointer),
            child: GestureDetector(
              onLongPress: () => toggle(InteractionSource.pointer),
              child: CallbackShortcuts(
                bindings: {
                  if (!nested) ...{
                    const SingleActivator(LogicalKeyboardKey.contextMenu): () =>
                        toggle(InteractionSource.keyboard),
                    const SingleActivator(
                      LogicalKeyboardKey.f10,
                      shift: true,
                    ): () =>
                        toggle(InteractionSource.keyboard),
                  },
                },
                child: StarBridgeActionRow(
                  controlKey: const Key('user-avatar-menu-anchor'),
                  focusNode: focus,
                  onActivate: (_, source) => widget.onPrimary != null
                      ? widget.onPrimary!()
                      : openProfile == null
                      ? toggle(source)
                      : unawaited(
                          runStarBridgeActivation<void>(source, openProfile),
                        ),
                  child: KeyedSubtree(key: _portrait, child: widget.child),
                ),
              ),
            ),
          );
          if ((widget.hoverName || widget.child is Text) &&
              widget.profileDisabledReason == null &&
              (isSelf || target != null)) {
            return ProfileNameHover(
              menu: controller,
              header: header,
              onShow: () => unawaited(loadSocial(InteractionSource.pointer)),
              onHide: () {
                if (controller.isOpen) return;
                setState(() {
                  epoch++;
                  _wallpaperEpoch++;
                  this.social = null;
                  cardProfile = null;
                  loading = false;
                  failed = false;
                  wallpaperId = null;
                  profileHandle = null;
                  profileNameShown = false;
                  notVisible = false;
                });
              },
              child: anchor,
            );
          }
          return StarBridgeTooltip(
            message: widget.includeNameInHint ? '${widget.name} · $hint' : hint,
            child: anchor,
          );
        },
      ),
    );
  }
}

/// The mini card head. For the user's own card [own] supplies what the
/// top-bar menu shows and keeps it current while the card is open.
class _CardHeader extends StatelessWidget {
  const _CardHeader({
    required this.own,
    required this.name,
    required this.handle,
    required this.avatarImageData,
    required this.presenceKey,
    required this.wallpaperId,
    required this.status,
    required this.statusTone,
    required this.below,
  });
  final OwnProfileCardScope? own;
  final String name, handle;
  final String? avatarImageData, presenceKey, wallpaperId, status;
  final Color? statusTone;
  final Widget below;

  Widget _header(OwnProfileCard? mine) => ProfileCardHeader(
    name: name,
    handle: mine == null ? handle : mine.handle,
    avatarImageData: mine == null ? avatarImageData : mine.avatarImageData,
    presenceKey: mine == null ? presenceKey : mine.presenceKey,
    banner: ProfileCardWallpaper(
      id: mine?.wallpaperId ?? wallpaperId,
      visitor: mine == null,
    ),
    status: mine == null ? status : mine.status,
    statusTone: mine == null ? statusTone : mine.statusTone,
    below: below,
  );

  @override
  Widget build(BuildContext context) {
    final scope = own;
    if (scope == null) return _header(null);
    return ListenableBuilder(
      listenable: scope.changes,
      builder: (context, _) => _header(scope.read(context)),
    );
  }
}

String? _inlineAvatar(Uint8List? bytes) {
  if (bytes == null || bytes.length > 512 * 1024) return null;
  final png =
      bytes.length >= 8 &&
      bytes[0] == 137 &&
      bytes[1] == 80 &&
      bytes[2] == 78 &&
      bytes[3] == 71 &&
      bytes[4] == 13 &&
      bytes[5] == 10 &&
      bytes[6] == 26 &&
      bytes[7] == 10;
  final jpeg =
      bytes.length >= 3 &&
      bytes[0] == 255 &&
      bytes[1] == 216 &&
      bytes[2] == 255;
  if (!png && !jpeg) return null;
  return 'data:image/${png ? 'png' : 'jpeg'};base64,${base64Encode(bytes)}';
}

/// Opens [target]'s profile page the way the avatar menu's 查看资料 does
/// (shared with chat right-click menus); null when this context cannot open
/// one (no target, no interaction scope or no navigation).
VoidCallback? userProfileOpener(
  BuildContext context,
  UserTarget? target, {
  String? avatarImageData,
}) {
  final scope = UserInteractionScope.maybeOf(context);
  final port = scope?.port, open = scope?.navigation.open;
  if (target == null || port == null || open == null) return null;
  return () => unawaited(
    open(
      context,
      (_) => UserProfilePage(
        port: port,
        target: target,
        avatarImageData: avatarImageData,
      ),
      'navigation.profile',
    ),
  );
}

String _firstHandle(List<String?> values) => values
    .whereType<String>()
    .firstWhere((value) => value.trim().isNotEmpty, orElse: () => '');

/// Shared friend presence wins; every other card keeps the list's verdict.
String? _presenceKey(FriendRow? row, String? listPresence) {
  // A blocked or unidentifiable person shows no presence at all.
  if (row != null &&
      (row.identityUnavailable || row.relationship == 'blocked')) {
    return null;
  }
  final shared = row?.relationship == 'friend'
      ? switch (row?.shared['presence']) {
          'InGame' => 'presence.inGame',
          'AppOnline' => 'presence.online',
          'Away' => 'presence.away',
          'Offline' || 'Invisible' || 'invisible' => 'presence.offline',
          _ => null,
        }
      : null;
  return shared ??
      switch (listPresence) {
        'presence.inGame' ||
        'presence.online' ||
        'presence.away' ||
        'presence.offline' => listPresence,
        'presence.invisible' => 'presence.offline',
        _ => null,
      };
}

String? _status(
  AppStrings strings,
  FriendRow? row,
  bool loading,
  bool failed,
  String? presence,
) {
  if (presence != null) return strings.text(presence);
  if (failed) return strings.text('avatar.socialFailed');
  if (row == null) return loading ? strings.text('friends.loading') : null;
  return switch (row.relationship) {
    'friend' => strings.text('friends.friends'),
    'incoming' => strings.text('friends.incoming'),
    'outgoing' => strings.text('friends.outgoing'),
    'blocked' => strings.text('friends.blocked'),
    _ => null,
  };
}
