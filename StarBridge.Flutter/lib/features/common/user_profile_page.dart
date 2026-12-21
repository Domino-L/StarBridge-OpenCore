import '../../design_system/icons/standard_icon.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_icon_action.dart';
import '../../design_system/interaction/starbridge_activation_origin.dart';
import '../../design_system/interaction/starbridge_page_route.dart';
import '../friends/friends_module.dart';
import '../personal_profile/personal_profile_models.dart';
import '../personal_profile/personal_profile_module.dart';
import '../personal_profile/personal_profile_page.dart';
import '../personal_profile/personal_profile_port.dart';
import '../personal_profile/personal_profile_visitor_actions.dart';
import 'user_interaction.dart';
import '../personal_profile/personal_profile_header_menu.dart';

class UserProfilePage extends StatefulWidget implements SelfNavigatingUserPage {
  const UserProfilePage({
    required this.port,
    required this.target,
    this.avatarImageData,
    super.key,
  });
  final UserInteractionPort port;
  final UserTarget target;
  final String? avatarImageData;
  @override
  State<UserProfilePage> createState() => _UserProfilePageState();
}

class _UserProfilePageState extends State<UserProfilePage> {
  late PersonalProfileModule module;

  /// The visitor actions' entries, shared with the header right-click
  /// (context menu batch 2): the same object for every module.
  final _menu = PersonalProfileVisitorMenu();
  String? _avatar;
  int _avatarEpoch = 0;

  /// batch113: the page's optional photo read and the visitor actions' first
  /// relationship read ask Host the same question for the same target. They
  /// share one read while the profile has not changed since it started (the
  /// same [_avatarEpoch]); a profile change, target change, port change or
  /// account invalidation drops it. Later action reloads always read again.
  /// The actions take the shared read once ([_takeSocial]): actions mounted
  /// again later (a header that changes layout) read afresh, so they never
  /// get a row from before a friend write (batch113 review P2).
  Future<FriendRow?>? _socialRead;
  UserTarget? _socialTarget;
  int _socialEpoch = -1;
  StreamSubscription<void>? _invalidations;

  Future<FriendRow?> _readSocial() {
    final target = widget.target;
    final current = _socialTarget, pending = _socialRead;
    if (pending != null &&
        current != null &&
        _socialEpoch == _avatarEpoch &&
        current.source == target.source &&
        current.reference == target.reference &&
        current.contextRef == target.contextRef &&
        current.query == target.query) {
      return pending;
    }
    final read = widget.port.social(target);
    _socialRead = read;
    _socialTarget = target;
    _socialEpoch = _avatarEpoch;
    return read;
  }

  Future<FriendRow?> _takeSocial() {
    final read = _readSocial();
    _dropSocialRead();
    return read;
  }

  void _dropSocialRead() {
    _socialRead = null;
    _socialTarget = null;
  }

  void _bindInvalidations() {
    unawaited(_invalidations?.cancel());
    _invalidations = widget.port.invalidations.listen((_) => _dropSocialRead());
  }

  @override
  void initState() {
    super.initState();
    _bindInvalidations();
    _bindProfile();
  }

  void _bindProfile() {
    module = createPersonalProfileModule(
      _ReadOnlyProfile(widget.port, widget.target),
      retainContentOnRefresh: false,
    );
    module.projection.addListener(_profileChanged);
    unawaited(module.initialize());
  }

  @override
  void didUpdateWidget(covariant UserProfilePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final before = oldWidget.target, after = widget.target;
    // Host ReadUserProfileAsync resolves source/reference/context, not query.
    // Query is a social display hint; changing it must not renew a revoked
    // read-only wrapper. Visitor actions read the current social target.
    if (!identical(oldWidget.port, widget.port)) _bindInvalidations();
    if (!identical(oldWidget.port, widget.port) ||
        before.query != after.query) {
      _dropSocialRead();
    }
    if (!identical(oldWidget.port, widget.port) ||
        before.source != after.source ||
        before.reference != after.reference ||
        before.contextRef != after.contextRef) {
      _dropSocialRead();
      _avatarEpoch++;
      _avatar = null;
      module.projection.removeListener(_profileChanged);
      module.dispose();
      _bindProfile();
    }
  }

  /// S2 R1 P2-3 (restored from before S2): a refresh, which does not keep
  /// content, or a failed read drops the fallback photo, so a later read
  /// without one cannot show the previous picture; a page that becomes
  /// available without a photo reads the relationship row for one.
  void _profileChanged() {
    final epoch = ++_avatarEpoch;
    final profile = module.projection.value;
    if (profile.availability != PersonalProfileAvailability.available) {
      // S2 R2 P2: rebuild, so the cleared photo reaches the page header.
      if (_avatar != null && mounted) {
        setState(() => _avatar = null);
      } else {
        _avatar = null;
      }
      return;
    }
    if (widget.avatarImageData == null &&
        profile.avatarImageData == null &&
        _avatar == null) {
      unawaited(_readAvatar(epoch));
    }
  }

  Future<void> _readAvatar(int epoch) async {
    try {
      // This existing read resolves the exact opaque source reference in Host.
      // Do not discover a substitute by name or make profile readiness wait.
      final row = await _readSocial();
      if (!mounted ||
          epoch != _avatarEpoch ||
          module.projection.value.availability !=
              PersonalProfileAvailability.available) {
        return;
      }
      if (row?.avatar != null) setState(() => _avatar = row!.avatar);
    } on Object {
      // A normal profile refresh retries an optional photo, not a hidden loop.
    }
  }

  @override
  void dispose() {
    _avatarEpoch++;
    _dropSocialRead();
    unawaited(_invalidations?.cancel());
    module.projection.removeListener(_profileChanged);
    module.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _scopedPort(context, _buildPage(context));

  /// 0.7.4 TODO 83 R1: avatar menus inside this page (and the profile pages
  /// they open) use this page's own port, so a member directory's revocation
  /// reaches them too. A page opened with the shared port keeps it.
  Widget _scopedPort(BuildContext context, Widget child) {
    final parent = UserInteractionScope.maybeOf(context);
    if (parent == null || identical(parent.port, widget.port)) return child;
    return UserInteractionScope(
      navigation: parent.navigation,
      port: widget.port,
      child: child,
    );
  }

  Widget _buildPage(BuildContext context) => UserProfileTargetScope(
    target: widget.target,
    salutePort: widget.port is ProfileSalutePort
        ? widget.port as ProfileSalutePort
        : null,
    child: PersonalProfileHeaderMenu(
      entries: (_, _) => _menu.entries(),
      changes: _menu.changes,
      child: PersonalProfilePage(
        module: module,
        isVisitor: true,
        visitorAvatarImageData: widget.avatarImageData ?? _avatar,
        visitorActions: (profile) => PersonalProfileVisitorActions(
          key: ObjectKey(module),
          port: widget.port,
          target: widget.target,
          callsign: profile.callSign,
          gameHandle: profile.gameHandle,
          readSocial: _takeSocial,
          menu: _menu,
          onSocial: (row) {
            if (widget.avatarImageData == null &&
                profile.avatarImageData == null &&
                row.avatar != _avatar) {
              setState(() => _avatar = row.avatar);
            }
          },
        ),
        pageToolbar: Row(
          key: const Key('visitor-profile-toolbar'),
          children: [
            StarBridgeIconAction(
              controlKey: const Key('visitor-profile-back'),
              label: MaterialLocalizations.of(context).backButtonTooltip,
              icon: const StandardIcon(StandardIconSemantic.arrowBack),
              onActivate: (source) => unawaited(
                runStarBridgeActivation<void>(source, () async {
                  final owner = module, route = ModalRoute.of(context);
                  final guard = UserPageLeaveScope.maybeOf(context)?.confirm;
                  if (guard != null && !await guard()) return;
                  if (context.mounted &&
                      identical(owner, module) &&
                      (route?.isCurrent ?? true)) {
                    await popStarBridgePageAfterGuard(context);
                  }
                }),
              ),
            ),
            const Spacer(),
            StarBridgeIconAction(
              controlKey: const Key('visitor-profile-refresh'),
              label: AppStrings.of(context).text('profile.refresh'),
              onActivate: (_) => unawaited(module.refresh()),
              icon: const StandardIcon(StandardIconSemantic.refresh),
            ),
          ],
        ),
      ),
    ),
  );
}

class UserProfileTargetScope extends InheritedWidget {
  const UserProfileTargetScope({
    this.salutePort,
    required this.target,
    required super.child,
    super.key,
  });
  final UserTarget target;
  final ProfileSalutePort? salutePort;
  static UserTarget? of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<UserProfileTargetScope>()
      ?.target;
  @override
  bool updateShouldNotify(UserProfileTargetScope oldWidget) =>
      target != oldWidget.target || salutePort != oldWidget.salutePort;
}

class _ReadOnlyProfile implements PersonalProfilePort {
  _ReadOnlyProfile(this.source, this.target) {
    subscription = source.invalidations.listen((_) {
      invalidated = true;
      changes.add(null);
    });
  }
  final UserInteractionPort source;
  final UserTarget target;
  final changes = StreamController<void>.broadcast();
  late final StreamSubscription<void> subscription;
  bool invalidated = false;
  @override
  Stream<void> get invalidations => changes.stream;
  @override
  Future<PersonalProfileSnapshot> read() async {
    const unavailable = PersonalProfileSnapshot.unavailable(
      failureKey: 'profile.visitor.refreshMembers',
    );
    if (invalidated) return unavailable;
    final result = await source.profile(target);
    return invalidated || result.allowEditing || result.local != null
        ? unavailable
        : result;
  }

  @override
  Future<PersonalProfileActionResult> save(PersonalProfileEdit edit) async =>
      const PersonalProfileActionResult(PersonalProfileActionOutcome.rejected);
  @override
  Future<void> close() async {
    invalidated = true;
    await subscription.cancel();
    await changes.close();
  }
}
