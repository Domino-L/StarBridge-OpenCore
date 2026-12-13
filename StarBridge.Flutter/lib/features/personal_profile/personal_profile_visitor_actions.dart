import '../../app/routing/chat_window_entry.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/localization/app_strings.dart';

import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/controls/semantic_action_style.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_danger_confirm.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../design_system/interaction/starbridge_menu_anchor.dart';
import '../../design_system/interaction/starbridge_timed_snack_bar.dart';
import '../../design_system/interaction/starbridge_tooltip.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../common/social_identity_text.dart';
import '../common/user_interaction.dart';
import '../friends/friend_action_confirmation.dart'
    show friendActionNeedsConfirm;
import '../friends/friends_module.dart';
import '../party_rooms/room_feedback.dart';
import '../party_rooms/room_invitations.dart';
import 'personal_profile_visitor_social_status.dart';
export 'personal_profile_copy_menu.dart' show personalProfileCopyMenuEntries;
import 'profile_room_invite_scope.dart';

/// Right-click menu (context menu step 2, audit 3.3) shares the visitor
/// actions' own entries: the owner creates one, passes it to
/// [PersonalProfileVisitorActions.menu] and reads [entries] when its menu
/// opens. Confirmation, account switches and busy states stay with the
/// actions' state, exactly as for the "⋯" menu.
final class PersonalProfileVisitorMenu {
  final _changes = _MenuChanges();
  _PersonalProfileVisitorActionsState? _owner;

  /// The entries for a right-click right now; empty while no actions are
  /// mounted. Order: message, relationship commands from the Host, copy
  /// callsign, copy @handle, RSI page, then unblock, remove…, block… (red).
  List<StarBridgeMenuEntry> entries() => _owner?._contextEntries() ?? const [];

  /// Fires when actions attach, detach, are invalidated (account switch) or
  /// rebind to another target: whether there are entries may change.
  Listenable get changes => _changes;

  void _attach(_PersonalProfileVisitorActionsState owner) {
    if (identical(_owner, owner)) return;
    _owner = owner;
    _changes.later();
  }

  void _detach(_PersonalProfileVisitorActionsState owner) {
    if (!identical(_owner, owner)) return;
    _owner = null;
    _changes.later();
  }
}

final class _MenuChanges extends ChangeNotifier {
  /// Never notifies during a build: listeners rebuild after the frame.
  void later() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (hasListeners) notifyListeners();
  });
}

class PersonalProfileVisitorActions extends StatefulWidget {
  const PersonalProfileVisitorActions({
    required this.port,
    required this.target,
    required this.callsign,
    required this.gameHandle,
    this.onSocial,
    this.readSocial,
    this.menu,
    this.requiresSignIn = false,
    super.key,
  });

  /// Shares these actions' entries with a header right-click menu.
  final PersonalProfileVisitorMenu? menu;
  final bool requiresSignIn;

  final UserInteractionPort port;
  final UserTarget target;
  final String callsign, gameHandle;
  final ValueChanged<FriendRow>? onSocial;

  /// Reads the relationship row for [target] when the actions first appear.
  /// A profile page passes its own reader so its photo read and this first
  /// read share one Host request (batch113); retries and reloads after an
  /// action always ask [port] again.
  final Future<FriendRow?> Function()? readSocial;

  @override
  State<PersonalProfileVisitorActions> createState() =>
      _PersonalProfileVisitorActionsState();
}

class _PersonalProfileVisitorActionsState
    extends State<PersonalProfileVisitorActions> {
  FriendRow? _row;
  StreamSubscription<void>? _invalidations;
  ProfileRoomInvites? _rooms;
  ProfileRoomHost? _host;
  RoomInviteTarget? _inviteTarget;
  String? _inviteReadError;
  bool _loading = true, _invalidated = false, _socialFailed = false;
  Object? _activeAction;
  bool get _busy => _activeAction != null;
  bool _checkingInvite = false, _alreadyInvited = false;
  String? _sent;
  int _epoch = 0, _roomRead = 0;

  /// D117 R1 P1/P2: the open remove/block question. An account invalidation,
  /// a rebind to another target and dispose retire it through its own
  /// navigator (a panel dialog lives in the panel's navigator, not the root).
  StarBridgeDialogRoute<bool>? _confirm;

  void _retireConfirm() {
    final route = _confirm;
    _confirm = null;
    retireStarBridgeDialog(route);
  }

  String get _handle =>
      widget.gameHandle.trim().replaceFirst(RegExp(r'^@'), '');

  @override
  void initState() {
    super.initState();
    widget.menu?._attach(this);
    _bind();
  }

  void _bind() {
    _invalidations = widget.port.invalidations.listen((_) {
      if (!mounted) return;
      _retireConfirm();
      ++_epoch;
      ++_roomRead;
      // The header must drop its menu now, not show it empty.
      widget.menu?._changes.later();
      setState(() {
        _invalidated = true;
        _loading = false;
        _activeAction = null;
        _row = null;
      });
    });
    unawaited(_loadSocial(first: true));
  }

  @override
  void didUpdateWidget(covariant PersonalProfileVisitorActions oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.menu, widget.menu)) {
      oldWidget.menu?._detach(this);
      widget.menu?._attach(this);
    }
    final old = oldWidget.target, target = widget.target;
    if (!identical(oldWidget.port, widget.port) ||
        old.source != target.source ||
        old.reference != target.reference ||
        old.contextRef != target.contextRef ||
        old.query != target.query) {
      unawaited(_invalidations?.cancel());
      _retireConfirm();
      if (_invalidated) widget.menu?._changes.later();
      _invalidated = false;
      _activeAction = null;
      _alreadyInvited = false;
      _bind();
    } else if (oldWidget.gameHandle != widget.gameHandle && !_invalidated) {
      _alreadyInvited = false;
      _queueInviteCheck();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final rooms = ProfileRoomInviteScope.of(context);
    final host = rooms?.currentHost;
    final sent = rooms?.sentSignature;
    if (_rooms != rooms || _host != host || _sent != sent) {
      _rooms = rooms;
      _host = host;
      _sent = sent;
      _alreadyInvited = false;
      _queueInviteCheck();
    }
  }

  @override
  void dispose() {
    widget.menu?._detach(this);
    _retireConfirm();
    ++_epoch;
    ++_roomRead;
    unawaited(_invalidations?.cancel());
    super.dispose();
  }

  bool _current(int epoch) => mounted && epoch == _epoch;

  Future<void> _loadSocial({bool keepRow = false, bool first = false}) async {
    final epoch = ++_epoch;
    setState(() {
      _loading = true;
      if (!keepRow) _row = null;
      _resetInvite();
    });
    FriendRow? row;
    var failed = false;
    try {
      final shared = first ? widget.readSocial : null;
      row = await (shared?.call() ?? widget.port.social(widget.target));
    } on Object {
      // The local menu remains usable while the relationship can be retried.
      failed = true;
    }
    if (!mounted || epoch != _epoch) return;
    setState(() {
      _loading = false;
      _socialFailed = failed;
      _row = row;
    });
    if (row != null) widget.onSocial?.call(row);
    _queueInviteCheck();
  }

  void _resetInvite() {
    ++_roomRead;
    _inviteTarget = null;
    _inviteReadError = null;
    _checkingInvite = false;
  }

  void _queueInviteCheck() {
    _resetInvite();
    if (_invalidated ||
        _host == null ||
        _row?.relationship != 'friend' ||
        _handle.isEmpty) {
      _alreadyInvited = false;
      return;
    }
    _checkingInvite = true;
    final read = _roomRead;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && read == _roomRead) unawaited(_checkInvite(read));
    });
  }

  RoomInviteTarget? _match(List<RoomInviteTarget> targets, String handle) {
    final normalized = handle.toLowerCase();
    final matches = targets.where(
      (target) =>
          target.gameId.trim().replaceFirst(RegExp(r'^@'), '').toLowerCase() ==
          normalized,
    );
    final results = matches.take(2).toList();
    return results.length == 1 ? results.single : null;
  }

  Future<void> _checkInvite(int read) async {
    final rooms = _rooms!, host = _host!, handle = _handle;
    final result = await rooms.inviteTargets(host);
    if (!mounted || read != _roomRead) return;
    setState(() {
      _checkingInvite = false;
      _inviteReadError = result.status == 'targets'
          ? null
          : result.error ?? 'unavailable';
      _inviteTarget = _match(result.targets, handle);
      if (_inviteReadError == null) {
        _alreadyInvited = _inviteTarget?.alreadyInvited ?? false;
      }
    });
  }

  /// S2 R2 P2: friend failures are `friends.<code>`; an unknown code falls
  /// back to the generic rejection rather than showing a raw key.
  String _friendErrorKey(AppStrings strings, String? code) {
    final key = 'friends.${code ?? 'rejected'}';
    return strings.text(key) == key ? 'friends.rejected' : key;
  }

  void _notify(String label, ActionTone tone) => ScaffoldMessenger.maybeOf(
    context,
  )?.showSnackBar(starBridgeTimedSnackBar(tone: tone, content: Text(label)));

  Future<void> _run(Future<void> Function(int epoch) action) async {
    if (_busy || _invalidated) return;
    final epoch = _epoch, operation = Object();
    setState(() => _activeAction = operation);
    try {
      await action(epoch);
    } finally {
      if (mounted && identical(_activeAction, operation)) {
        setState(() => _activeAction = null);
      }
    }
  }

  Future<void> _execute(String action, String ref) => _run((epoch) async {
    FriendCommandResult result;
    try {
      result = await widget.port.execute(action, ref);
    } on Object {
      result = const FriendCommandResult('unknown', error: 'outcomeUnknown');
    }
    if (!mounted || epoch != _epoch) return;
    final strings = AppStrings.of(context);
    _notify(
      strings.text(
        result.status == 'accepted'
            ? 'friends.success.$action'
            : _friendErrorKey(strings, result.error),
      ),
      switch (result.status) {
        'accepted' when action != 'cancel' => ActionTone.success,
        'rejected' => ActionTone.danger,
        _ => ActionTone.info,
      },
    );
    await _loadSocial(keepRow: true);
  });

  /// D117: remove and block ask first in the same red confirmation as the
  /// friends page (D118 甲); unblock runs at once. An account switch closes
  /// the question, and a row that changed meanwhile runs nothing.
  Future<void> _friendCommand(String action, InteractionSource source) async {
    final ref = _row?.targetRef;
    if (ref == null || _busy || _invalidated) return;
    if (!friendActionNeedsConfirm(action)) return _execute(action, ref);
    final epoch = _epoch, row = _row!;
    final colors = context.tokens.colors;
    StarBridgeDialogRoute<bool>? route;
    bool approved;
    try {
      approved =
          await showStarBridgeDialog<bool>(
            context,
            source: source,
            autofocusFallback: false,
            onRouteCreated: (created) => _confirm = route = created,
            builder: (dialogContext) {
              final live = InteractionScope.of(dialogContext);
              String t(String key) =>
                  AppStrings.of(dialogContext).text('friends.$key.$action');
              return StarBridgeInteractionConfiguration(
                suite: live.suite,
                reduceMotion: live.reduceMotion,
                child: StarBridgeDangerConfirm(
                  title: t('confirmTitle'),
                  message: t('confirm'),
                  actionLabel: t('confirmAction'),
                  target: SocialIdentityText(
                    callsign: row.callsign.isEmpty ? row.gameId : row.callsign,
                    gameId: row.gameId,
                    callsignStyle: Theme.of(dialogContext).textTheme.titleSmall,
                    gameIdColor: colors.textSecondary,
                    maxLines: 2,
                  ),
                ),
              );
            },
          ) ??
          false;
    } finally {
      if (identical(_confirm, route)) _confirm = null;
    }
    if (!approved || !_current(epoch) || _invalidated) return;
    final live = _row;
    if (live == null ||
        live.targetRef != ref ||
        !live.actions.contains(action)) {
      return;
    }
    await _execute(action, ref);
  }

  Future<void> _invite() => _run((epoch) async {
    final rooms = _rooms, host = _host, handle = _handle;
    if (rooms == null || host == null) return;
    final list = await rooms.inviteTargets(host);
    if (!mounted || epoch != _epoch || _rooms != rooms || _handle != handle) {
      return;
    }
    if (list.status != 'targets' || rooms.currentHost != host) {
      final code = list.error ?? 'notHost';
      _notify(
        AppStrings.of(context).text('rooms.action.$code'),
        roomFeedbackTone(code),
      );
      return;
    }
    final target = _match(list.targets, handle);
    // S2 R2 P1: a successful read is the verdict; the earlier read error
    // must not keep a target that is not on the list clickable.
    setState(() {
      _inviteReadError = null;
      _inviteTarget = target;
      _alreadyInvited = target?.alreadyInvited ?? false;
    });
    if (target == null || target.alreadyInvited) {
      _notify(
        AppStrings.of(context).text(
          target == null
              ? 'profile.visitor.actions.friendsOnly'
              : 'rooms.action.alreadyInvited',
        ),
        ActionTone.info,
      );
      return;
    }
    final result = await rooms.invite(host, target);
    if (!mounted || epoch != _epoch) return;
    if (result.status == 'invited' && rooms.currentHost == host) {
      setState(() => _alreadyInvited = true);
    }
    final code =
        result.error ?? (result.accepted ? result.status : 'unavailable');
    _notify(
      AppStrings.of(context).text('rooms.action.$code'),
      roomFeedbackTone(code),
    );
    await _loadSocial(keepRow: true);
  });

  Future<void> _copy(String text) => _run((epoch) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (_current(epoch)) _notify(_text('copied'), ActionTone.info);
    } on Object {
      if (_current(epoch)) _notify(_text('copyFailed'), ActionTone.danger);
    }
  });

  Future<void> _openRsi() => _run((epoch) async {
    final port = widget.port;
    var opened = false;
    try {
      if (port is RsiCitizenLinkPort) {
        opened = await (port as RsiCitizenLinkPort).openRsiCitizen(_handle);
      }
    } on Object {
      // Use the same browser-launch failure feedback as the help page.
    }
    if (mounted && epoch == _epoch && !opened) {
      _notify(
        AppStrings.of(context)
            .text('help.scm.openFailed')
            .replaceAll('{host}', 'robertsspaceindustries.com'),
        ActionTone.info,
      );
    }
  });

  String _text(String key) =>
      AppStrings.of(context).text('profile.visitor.actions.$key');

  Widget _button(
    String id,
    String label,
    VoidCallback? activate, {
    bool primary = false,
  }) => StarBridgeActionButton(
    key: ValueKey('profile-visitor-$id'),
    kind: primary
        ? StarBridgeActionKind.primary
        : StarBridgeActionKind.secondary,
    padding: const EdgeInsets.symmetric(horizontal: 8),
    minHeight: 30,
    onActivate: _busy || activate == null ? null : (_) => activate(),
    child: Text(label),
  );

  Widget _inviteButton(String relationship) {
    final strings = AppStrings.of(context);
    final blocked = _host == null
        ? _text('hostOnly')
        : relationship != 'friend' || _handle.isEmpty
        ? _text('friendsOnly')
        : _inviteReadError == null && !_checkingInvite && _inviteTarget == null
        ? _text('friendsOnly')
        : null;
    // S2 R1 P1-1: a list read that failed or went stale (contextChanged) is
    // not a verdict. The button stays usable; pressing it reads the list
    // again before inviting anyone.
    final reason =
        blocked ??
        (_inviteReadError == null
            ? null
            : strings.text('rooms.action.$_inviteReadError'));
    final invited =
        relationship == 'friend' && _host != null && _alreadyInvited;
    final button = _button(
      'invite',
      invited ? strings.text('rooms.action.alreadyInvited') : _text('invite'),
      blocked == null && !_checkingInvite && !invited
          ? () => unawaited(_invite())
          : null,
    );
    return reason == null || invited
        ? button
        : Tooltip(message: reason, child: button);
  }

  /// The "⋯" entries: copy callsign, copy @handle, RSI page, then the
  /// friend commands. [prefix] keeps the right-click copies' keys apart.
  List<StarBridgeMenuEntry> _moreEntries({String prefix = 'profile-visitor'}) {
    final enabled = !_busy && !_invalidated;
    StarBridgeMenuEntry entry(
      String id,
      String value,
      Future<void> Function() activate,
    ) => StarBridgeMenuEntry(
      id: id,
      controlKey: ValueKey('$prefix-$id'),
      label: _text(value),
      group: 'info',
      child: Text(_text(value)),
      onActivate: enabled ? (_) => unawaited(activate()) : null,
    );

    return [
      entry('copy-callsign', 'copyCallsign', () => _copy(widget.callsign)),
      if (_handle.isNotEmpty) ...[
        entry('copy-handle', 'copyHandle', () => _copy('@$_handle')),
        entry('rsi', 'rsi', _openRsi),
      ],
      // D117: the friends page's remove / block / unblock, last and in red
      // for the two that ask first (labels end in "…" as there).
      for (final action in const ['unblock', 'remove', 'block'])
        if (_row?.targetRef != null && _row?.actions.contains(action) == true)
          _friendEntry(action, prefix: prefix, enabled: enabled),
    ];
  }

  /// Right-click entries: message and the Host's relationship commands
  /// first, then the same entries as "⋯".
  List<StarBridgeMenuEntry> _contextEntries() {
    if (!mounted || _invalidated) return const [];
    const prefix = 'profile-visitor-context';
    final enabled = !_busy;
    final row = _row;
    final strings = AppStrings.of(context);
    StarBridgeMenuEntry command(
      String id,
      String label,
      VoidCallback? run, {
      String? disabledReason,
    }) => StarBridgeMenuEntry(
      id: id,
      controlKey: ValueKey('$prefix-$id'),
      label: label,
      group: 'primary',
      onActivate: enabled && run != null ? (_) => run() : null,
      disabledReason: disabledReason,
      child: Text(label),
    );
    final ref = row?.targetRef;
    String? label(String action) => switch (action) {
      'accept' => _text('accept'),
      'reject' => _text('reject'),
      'send' => strings.text('friends.action.send'),
      'cancel' => _text('withdraw'),
      _ => null,
    };
    final message = row == null ? null : _openMessage(row);
    return [
      if (message != null ||
          _messageNotMigrated(row) ||
          ChatWindowScope.disabledReason(context) != null)
        command(
          'message',
          strings.text('avatar.sendMessage'),
          message,
          disabledReason:
              ChatWindowScope.disabledReason(context) ??
              (_messageNotMigrated(row)
                  ? strings.text('direct.menu.not_migrated')
                  : null),
        ),
      if (row != null && ref != null && row.relationship != 'blocked')
        for (final action in const ['accept', 'reject', 'send', 'cancel'])
          if (row.actions.contains(action))
            command(
              action,
              label(action)!,
              () => unawaited(_execute(action, ref)),
            ),
      ..._moreEntries(prefix: prefix),
    ];
  }

  bool _hasMessageEntry() {
    final scope = UserInteractionScope.maybeOf(context);
    return scope?.navigation.open != null;
  }

  bool _messageNotMigrated(FriendRow? row) =>
      _hasMessageEntry() &&
      row?.relationship == 'friend' &&
      row?.chatTargetRef == null;

  /// Opens the direct message page for [row], or null when this place has
  /// no message page or the row has no chat.
  VoidCallback? _openMessage(FriendRow row) {
    if (row.chatTargetRef == null ||
        row.relationship == 'blocked' ||
        !_hasMessageEntry() ||
        ChatWindowScope.disabledReason(context) != null) {
      return null;
    }
    return () => unawaited(_run((_) => openFriendChat(context, row)));
  }

  Widget _menu() {
    return StarBridgeMenuAnchor(
      enabled: !_busy && !_invalidated,
      semanticLabel: _text('more'),
      builder: (_, _, focus, toggle) => StarBridgeActionButton(
        key: const ValueKey('profile-visitor-more'),
        semanticLabel: _text('more'),
        focusNode: focus,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        minHeight: 30,
        onActivate: _busy || _invalidated ? null : toggle,
        child: const Text('⋯'),
      ),
      entries: _moreEntries(),
    );
  }

  StarBridgeMenuEntry _friendEntry(
    String action, {
    String prefix = 'profile-visitor',
    bool enabled = true,
  }) {
    final text = AppStrings.of(context).text('friends.action.$action');
    final danger = friendActionNeedsConfirm(action);
    final label = danger ? '$text…' : text;
    return StarBridgeMenuEntry(
      id: 'friend-$action',
      controlKey: ValueKey('$prefix-friend-$action'),
      label: label,
      tone: danger ? StarBridgeMenuTone.danger : StarBridgeMenuTone.normal,
      group: 'friend',
      onActivate: enabled
          ? (source) => unawaited(_friendCommand(action, source))
          : null,
      child: Text(label),
    );
  }

  @override
  Widget build(BuildContext context) {
    final row = _row, relationship = row?.relationship ?? 'none';
    final strings = AppStrings.of(context);
    final messageLabel = strings.text('avatar.sendMessage');
    final addLabel = strings.text('friends.action.send');
    final actions = <Widget>[];
    if (widget.requiresSignIn) {
      final signIn = strings.text('account.error.localMode');
      return Wrap(
        key: const ValueKey('profile-visitor-actions'),
        spacing: 4,
        runSpacing: 4,
        children: [
          _button('message', '$messageLabel · $signIn', null),
          _button('send', '$addLabel · $signIn', null),
          _button(
            'mutual-friends',
            '${strings.text('profile.publicRsi.mutualFriends')} · $signIn',
            null,
          ),
          _button(
            'relationship',
            '${strings.text('profile.publicRsi.relationship')} · $signIn',
            null,
          ),
        ],
      );
    }
    void social(String action, String label) {
      final ref = row?.targetRef;
      if (ref == null || row?.actions.contains(action) != true) return;
      actions.add(
        _button(
          action,
          label,
          () => unawaited(_execute(action, ref)),
          primary: actions.isEmpty,
        ),
      );
    }

    if (row == null) {
      // Board 12-03: grey with the reason, and say which read failed.
      final reason = _text(_loading ? 'socialLoading' : 'needsSocial');
      actions.addAll([
        for (final (id, label) in [
          ('message', messageLabel),
          ('send', addLabel),
        ])
          StarBridgeTooltip(message: reason, child: _button(id, label, null)),
      ]);
      if (!_loading && !_invalidated) {
        return ProfileVisitorSocialStatus(
          actions: Wrap(
            key: const ValueKey('profile-visitor-actions'),
            spacing: 4,
            runSpacing: 4,
            children: [...actions, _menu()],
          ),
          message: _text(_socialFailed ? 'socialFailed' : 'socialMissing'),
          retry: _button(
            'retry',
            _text('retry'),
            () => unawaited(_loadSocial()),
          ),
        );
      }
    } else if (relationship == 'blocked') {
      actions.add(_button('blocked', _text('blocked'), null));
    } else {
      if (relationship == 'incoming') {
        social('accept', _text('accept'));
        social('reject', _text('reject'));
      }
      if (_openMessage(row) case final message?) {
        actions.add(
          _button('message', messageLabel, message, primary: actions.isEmpty),
        );
      } else if (ChatWindowScope.disabledReason(context) != null) {
        actions.add(
          StarBridgeTooltip(
            message: ChatWindowScope.disabledReason(context)!,
            child: _button('message', messageLabel, null),
          ),
        );
      } else if (_messageNotMigrated(row)) {
        actions.add(
          StarBridgeTooltip(
            message: strings.text('direct.error.not_migrated'),
            child: _button('message', messageLabel, null),
          ),
        );
      }
      if (relationship == 'none') social('send', addLabel);
      if (relationship == 'outgoing') social('cancel', _text('withdraw'));
      if (relationship == 'friend') {
        actions.add(_button('friend', _text('friend'), null));
      }
      if (relationship == 'none' || relationship == 'friend') {
        actions.add(_inviteButton(relationship));
      }
    }
    return Wrap(
      key: const ValueKey('profile-visitor-actions'),
      spacing: 4,
      runSpacing: 4,
      children: [...actions, _menu()],
    );
  }
}
