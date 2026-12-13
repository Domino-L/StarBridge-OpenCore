import 'dart:async';
import 'dart:convert';

import '../../features/common/last_online_days.dart';
import '../../features/common/user_interaction.dart';
import '../../features/friends/friends_module.dart';
import '../../features/personal_profile/personal_profile_port.dart';
import '../../features/personal_profile/personal_profile_models.dart';
import '../../platform/window/menu_preview_window_port.dart';
import '../../platform/window/menu_profile_navigation.dart';
import 'menu_profile_view.dart';
import 'menu_profile_images.dart';
import 'menu_friends_session_rows.dart'
    show
        menuFriendAvatar,
        menuFriendCommandNames,
        menuFriendDangerCommands,
        menuFriendText;
import '../../shared/remote_image_loader.dart';

/// At most four independent read-only windows. Sources remain in the primary
/// engine; each owns cancelable reads and is retired on identity invalidation.
final class MenuProfilesSession
    implements MenuProfilesReadLease, MenuChatTargets, MenuProfileChatMisses {
  MenuProfilesSession(
    this.createPort,
    this.publish, {
    this.createOwnPort,
    this.createImages,
  });
  final RemoteImageLoader Function()? createImages;
  final PersonalProfilePort Function()? createOwnPort;
  final UserInteractionPort Function() createPort;
  final void Function(Map<String, Object?>) publish;
  final _windows = <String, _ProfileRead>{};
  bool _disposed = false;

  @override
  void open(String window, MenuProfileTarget target) {
    if (_disposed || !target.isCurrent() || _windows.containsKey(window)) {
      return;
    }
    if (_windows.length >= 4) {
      publish({'window': window, 'state': 'unavailable'});
      return;
    }
    final entry = _ProfileRead(target, createImages?.call());
    _windows[window] = entry;
    entry.timer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => refresh(window),
    );
    refresh(window);
  }

  @override
  void refresh(String window) {
    final entry = _windows[window];
    if (_disposed || entry == null || entry.reading) return;
    // D117 R1 P1-1: a read renews (closes) the port; never while a friend
    // command runs on it. The command reads once when it ends.
    if (entry.executing) {
      entry.refreshPending = true;
      return;
    }
    if (!entry.target.isAccountCurrent()) {
      _revoke(window);
      return;
    }
    unawaited(_read(window, entry));
  }

  Future<void> _read(String window, _ProfileRead entry) async {
    entry.reading = true;
    final revision = ++entry.revision;
    // D117 R1 P1-2: the window learns at once that commands and "message"
    // wait for the renewed port.
    entry.emit?.call();
    try {
      final self = entry.target.source == 'self';
      if (!self) await entry.releasePort();
      if (_disposed || !identical(_windows[window], entry)) return;
      if (self && createOwnPort == null) throw StateError('unsupported');
      final port = self ? null : (entry.port = createPort());
      final ownPort = self ? (entry.ownPort ??= createOwnPort!()) : null;
      void revoke() {
        if (identical(_windows[window], entry) &&
            identical(entry.port, port) &&
            identical(entry.ownPort, ownPort)) {
          _revoke(window);
        }
      }

      entry.subscription ??= (ownPort?.invalidations ?? port!.invalidations)
          .listen((_) => revoke(), onDone: revoke);
      if (ownPort case PersonalProfileContentChanges source) {
        entry.changes ??= source.changes.listen((_) {
          if (!identical(_windows[window], entry)) return;
          if (entry.reading) {
            entry.refreshPending = true;
          } else {
            refresh(window);
          }
        });
      }
      // Polling revalidates authority without unmounting the visible document.
      if (!entry.ready) publish({'window': window, 'state': 'loading'});
      final target = entry.target;
      final reference = self || target.refreshReference == null
          ? target.reference
          : await target.refreshReference!().timeout(
              const Duration(seconds: 15),
            );
      if (_disposed || !identical(_windows[window], entry)) return;
      if (!target.isAccountCurrent()) {
        _revoke(window);
        return;
      }
      final userTarget = UserTarget(
        target.source,
        reference,
        query: target.query,
        contextRef: target.contextRef,
      );
      final snapshot =
          await (ownPort != null
                  ? ownPort is PersonalProfileDisplayReader
                        ? (ownPort as PersonalProfileDisplayReader)
                              .readForDisplay()
                        : ownPort.read()
                  : port!.profile(userTarget))
              .timeout(const Duration(seconds: 15));
      if (_disposed || !identical(_windows[window], entry)) return;
      if (!target.isAccountCurrent()) {
        _revoke(window);
        return;
      }
      final view = self
          ? MenuProfileView.encodeSelf(snapshot, avatar: target.avatar)
          : MenuProfileView.encode(snapshot, avatar: target.avatar);
      entry.ready = view['state'] == 'ready';
      if (view['state'] != 'ready') entry.images.clear();
      final affiliations = (view['affiliations'] as List?)
          ?.map((row) => Map<String, Object?>.of(row as Map<String, Object?>))
          .toList();
      var remaining = 900000 - utf8.encode(jsonEncode(view)).length;
      bool attach(int index, String? image) {
        if (image == null || affiliations![index]['image'] == image) {
          return false;
        }
        final delta =
            jsonEncode(image).length -
            jsonEncode(affiliations[index]['image']).length;
        if (delta > remaining) return false;
        remaining -= delta;
        affiliations[index]['image'] = image;
        return true;
      }

      if (affiliations != null) {
        for (var i = 0; i < affiliations.length; i++) {
          final a = snapshot.affiliations[i];
          attach(
            i,
            entry.images.cached(a.logoImageData) ??
                (affiliations[i]['image'] as String?) ??
                entry.images.cached(a.logoUrl),
          );
        }
      }
      void emit() => publish({
        'window': window,
        ...view,
        if (affiliations != null)
          'affiliations': [
            for (final row in affiliations) {...row},
          ],
        // D117: relationship and command names only; refs stay here.
        if (entry.ready && !self) ...entry.socialView,
      });
      entry.emit = emit;
      emit();
      if (entry.ready && port != null) {
        unawaited(_readSocial(window, entry, port, userTarget, revision));
      }
      if (affiliations != null) {
        unawaited(_loadImages(window, entry, revision, snapshot, attach, emit));
      }
    } on Object {
      entry.ready = false;
      await entry.releasePort();
      entry.images.clear();
      if (!_disposed && identical(_windows[window], entry)) {
        publish({'window': window, 'state': 'unavailable'});
      }
    } finally {
      // Successful reads retain their identity-invalidation listener.
      entry.reading = false;
      if (entry.refreshPending && identical(_windows[window], entry)) {
        entry.refreshPending = false;
        refresh(window);
      }
    }
  }

  Future<void> _loadImages(
    String window,
    _ProfileRead entry,
    int revision,
    PersonalProfileSnapshot snapshot,
    bool Function(int, String?) attach,
    void Function() emit,
  ) async {
    await Future.wait([
      for (var i = 0; i < snapshot.affiliations.length; i++)
        () async {
          final a = snapshot.affiliations[i];
          var image = await entry.images.load(a.logoImageData);
          if (_disposed ||
              !identical(_windows[window], entry) ||
              entry.revision != revision ||
              !entry.target.isAccountCurrent()) {
            return;
          }
          image ??= await entry.images.load(a.logoUrl);
          if (_disposed ||
              !identical(_windows[window], entry) ||
              entry.revision != revision) {
            return;
          }
          if (!entry.target.isAccountCurrent()) {
            _revoke(window);
            return;
          }
          if (attach(i, image)) {
            emit();
          }
        }(),
    ]);
  }

  Future<void> _readSocial(
    String window,
    _ProfileRead entry,
    UserInteractionPort port,
    UserTarget target,
    int revision,
  ) async {
    FriendRow? row;
    var failed = true;
    entry.socialReading = true;
    // An unknown relationship says it is being read (review 12-03 P2-1).
    if (entry.row == null) entry.emit?.call();
    try {
      row = await port.social(target).timeout(const Duration(seconds: 15));
      failed = false;
    } on Object {
      row = null;
    } finally {
      if (identical(entry.port, port)) entry.socialReading = false;
    }
    if (_disposed ||
        !identical(_windows[window], entry) ||
        entry.revision != revision ||
        !identical(entry.port, port)) {
      return;
    }
    if (!entry.target.isAccountCurrent()) {
      _revoke(window);
      return;
    }
    // Publish only when there is something to show or to take away.
    final missing = !failed && row == null;
    final changed =
        row != null ||
        entry.row != null ||
        failed != entry.socialFailed ||
        missing != entry.socialMissing;
    entry.row = row;
    entry.socialFailed = failed;
    entry.socialMissing = missing;
    entry.rowPort = port;
    if (changed) entry.emit?.call();
  }

  /// D117 R2 P2: "message" met a renewing port (no chat target). The window
  /// says so; the open conversation stays as it was.
  @override
  void chatMissed(String window) {
    final entry = _windows[window];
    if (_disposed || entry == null) return;
    entry.chatMisses++;
    entry.emit?.call();
  }

  /// D117 part 2 (D156 甲): the visitor window's "message" opens the game
  /// menu's chat with this person, from the row read through the current port.
  @override
  MenuChatTarget? chatTarget(String window) {
    final entry = _windows[window];
    final row = entry?.row, ref = row?.chatTargetRef;
    if (_disposed ||
        entry == null ||
        row == null ||
        ref == null ||
        ref.isEmpty ||
        row.relationship == 'blocked' ||
        entry.reading ||
        entry.socialReading ||
        !identical(entry.rowPort, entry.port) ||
        !entry.target.isAccountCurrent()) {
      return null;
    }
    return MenuChatTarget(
      ref,
      menuFriendText(row.callsign.isEmpty ? row.gameId : row.callsign),
      avatar: menuFriendAvatar(row.avatar),
      stableKey: row.conversationKey,
      presence: friendSharedConversationPresence(row),
      lastOnlineDays: resolveLastOnlineDays(row.shared),
      gameId: menuFriendText(row.gameId),
    );
  }

  @override
  void command(String window, String mode, String command) {
    final entry = _windows[window];
    if (_disposed || entry == null || entry.executing) return;
    // Remove and block arrive only as 'confirm', which the renderer sends
    // from its confirmation dialog alone; 'run' never carries them.
    if ((mode != 'run' && mode != 'confirm') ||
        !menuFriendCommandNames.contains(command) ||
        menuFriendDangerCommands.contains(command) != (mode == 'confirm')) {
      return;
    }
    if (!entry.target.isAccountCurrent()) {
      _revoke(window);
      return;
    }
    if (entry.reading || entry.socialReading) {
      // A read is renewing the port and row: nothing runs on the old one.
      entry.result(command, 'rejected', 'busy');
      return;
    }
    final row = entry.row, port = entry.port, ref = row?.targetRef;
    if (row == null ||
        ref == null ||
        port == null ||
        !identical(entry.rowPort, port) ||
        !row.actions.contains(command)) {
      // The window shows a relationship that changed meanwhile: say so on
      // the window and read again; nothing runs.
      entry.result(command, 'rejected', 'targetChanged');
      refresh(window);
      return;
    }
    unawaited(_execute(window, entry, port, command, ref));
  }

  Future<void> _execute(
    String window,
    _ProfileRead entry,
    UserInteractionPort port,
    String command,
    String ref,
  ) async {
    entry.executing = true;
    entry.emit?.call();
    FriendCommandResult result;
    try {
      result = await port.execute(command, ref);
    } on Object {
      result = const FriendCommandResult('unknown', error: 'outcomeUnknown');
    }
    entry.executing = false;
    if (_disposed || !identical(_windows[window], entry)) return;
    if (!entry.target.isAccountCurrent()) {
      _revoke(window);
      return;
    }
    entry.result(command, result.status, result.error);
    entry.refreshPending = false;
    refresh(window);
  }

  void _revoke(String window) {
    if (!_windows.containsKey(window)) return;
    closeWindow(window);
    if (!_disposed) publish({'window': window, 'state': 'revoked'});
  }

  @override
  void closeWindow(String window) {
    final entry = _windows.remove(window);
    entry?.timer?.cancel();
    entry?.images.dispose();
    if (entry != null) unawaited(entry.releasePort());
  }

  @override
  void hide() {
    for (final id in _windows.keys.toList()) {
      closeWindow(id);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    hide();
  }
}

final class _ProfileRead {
  _ProfileRead(this.target, RemoteImageLoader? owner)
    : images = MenuProfileImages(
        remoteImages: owner,
        kind: RemoteImageResourceKind.organization,
      );
  final MenuProfileTarget target;
  UserInteractionPort? port;
  PersonalProfilePort? ownPort;
  StreamSubscription<void>? subscription, changes;
  Timer? timer;
  bool reading = false;
  bool ready = false;
  bool refreshPending = false;
  int revision = 0;
  final MenuProfileImages images;

  /// D117: the last relationship row, read through [rowPort]. Commands run
  /// only while that is still [port].
  FriendRow? row;
  UserInteractionPort? rowPort;
  bool executing = false, socialReading = false;

  /// D117 R1 P2: the last relationship read failed (copy entries and the
  /// last result stay; commands and "message" wait for a good read).
  bool socialFailed = false;

  /// The read succeeded but the Host found no relationship (review 12-03
  /// P2-1): the window names that and offers a retry, like a failure.
  bool socialMissing = false;
  int chatMisses = 0;
  int _resultSeq = 0;
  Map<String, Object?>? _result;
  void Function()? emit;

  void result(String command, String status, String? error) {
    _result = {
      'seq': ++_resultSeq,
      'command': command,
      'status': status,
      'error': ?error,
    };
    emit?.call();
  }

  /// The row was read through the port in use and no read is renewing it.
  bool get rowCurrent =>
      row != null &&
      !reading &&
      !socialReading &&
      port != null &&
      identical(rowPort, port);

  Map<String, Object?> get socialView {
    final current = row;
    return {
      if (current == null)
        'social': {
          'relationship': 'unknown',
          'actions': const <String>[],
          'chat': false,
          if (socialFailed) 'failed': true,
          if (socialMissing) 'missing': true,
          if (socialReading) 'reading': true,
        }
      else
        'social': {
          'relationship': current.relationship,
          'actions': [
            for (final action in current.actions)
              if (menuFriendCommandNames.contains(action)) action,
          ],
          // D117 R1 P1-2: no "message" while the port is being renewed.
          'chat':
              rowCurrent &&
              (current.chatTargetRef?.isNotEmpty ?? false) &&
              current.relationship != 'blocked',
        },
      if (executing || (current != null && !rowCurrent)) 'friendBusy': true,
      'friendResult': ?_result,
      if (chatMisses > 0) 'chatMissed': chatMisses,
    };
  }

  Future<void> releasePort() async {
    final old = port, oldSubscription = subscription;
    final oldOwn = ownPort, oldChanges = changes;
    ownPort = null;
    port = null;
    rowPort = null;
    socialReading = false;
    socialFailed = false;
    socialMissing = false;
    subscription = null;
    changes = null;
    // Retire delivery first, but start transport cancellation synchronously.
    final canceled = oldSubscription?.cancel();
    final changesCanceled = oldChanges?.cancel();
    final closed = old?.close();
    final ownClosed = oldOwn?.close();
    await canceled;
    await changesCanceled;
    await closed;
    await ownClosed;
  }
}
