import 'dart:async';

import '../../features/social_spaces/bridge_social_spaces.dart';
import '../../features/social_spaces/group_unread_ledger.dart';
import '../../features/social_spaces/social_spaces_controller.dart';
import '../../platform/bridge/bridge_client_session.dart';

/// D413: SCM Core group and room messages sound like private messages. Core
/// pushes an empty hint after each message (the Host forwards it, merged, as
/// socialSpaces.changed); only then this reads, never on a timer:
///
/// * the first page of joined rooms and of joined groups (2 reads);
/// * the newest message of each, at most [maxSpaces], skipping the one shown on
///   an active page (Core lists carry no latest sequence).
///
/// At most one pass per [interval]; hints during a pass or the wait collapse
/// into one more pass. The Host observes these completed reads and decides
/// whether anything is new and may sound; this changes nothing in Core.
final class SpaceMessageReader {
  SpaceMessageReader(
    BridgeClientSession session,
    this._spaces, {
    DateTime Function()? now,
    SpaceRef? Function()? viewing,
    Duration? wait,
  }) : _now = now ?? DateTime.now,
       _ledger = GroupUnreadLedger.of(session),
       _interval = wait ?? interval,
       _viewing = viewing ?? (() => SocialSpaceViewing.of(session).current) {
    _events = session.events.listen((event) {
      if (event.name == 'socialSpaces.changed') hint();
    });
  }

  /// The most spaces checked in one pass.
  static const maxSpaces = 12;

  /// The shortest time between two passes.
  static const interval = Duration(seconds: 5);

  final BridgeSocialSpaces _spaces;

  /// C7: what each group's newest message says, for the messages count.
  final GroupUnreadLedger _ledger;
  final Duration _interval;
  final DateTime Function() _now;
  final SpaceRef? Function() _viewing;
  late final StreamSubscription<Object?> _events;
  Future<void>? _reading;
  Timer? _wait;
  DateTime? _last;
  bool _pending = false;
  bool _closed = false;

  /// The running pass, if any (tests).
  Future<void>? get reading => _reading;

  void hint() {
    if (_closed) return;
    _pending = true;
    _schedule();
  }

  void _schedule() {
    if (_closed || !_pending || _reading != null || _wait != null) return;
    final last = _last;
    final wait = last == null
        ? Duration.zero
        : _interval - _now().difference(last);
    if (wait > Duration.zero) {
      _wait = Timer(wait, () {
        _wait = null;
        _schedule();
      });
      return;
    }
    _pending = false;
    _last = _now();
    _reading = _pass().whenComplete(() {
      _reading = null;
      _schedule();
    });
  }

  Future<void> _pass() async {
    // Signed in and Core mode only (the bridge checks both). Not tied to the
    // home page or the foreground: the sound is for when nobody is looking.
    if (!_spaces.available) return;
    final List<SocialSpace> spaces;
    try {
      spaces = [
        ...(await _spaces.list(SocialSpaceKind.party)).items,
        if (!_closed) ...(await _spaces.list(SocialSpaceKind.group)).items,
      ];
    } on Object {
      // Signed out, no Core or a failed read: nothing to check this time.
      return;
    }
    final viewing = _viewing();
    for (final space in spaces.where((s) => s.ref != viewing).take(maxSpaces)) {
      if (_closed) return;
      try {
        _ledger.record(space.ref, await _spaces.latest(space.ref));
      } on Object {
        // Membership can end between the list and this read.
      }
    }
  }

  Future<void> close() async {
    _closed = true;
    _wait?.cancel();
    await _events.cancel();
  }
}
