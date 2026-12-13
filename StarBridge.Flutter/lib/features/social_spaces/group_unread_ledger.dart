import 'package:flutter/foundation.dart';

import '../../platform/bridge/bridge_client_session.dart';
import 'bridge_social_spaces.dart';

/// One group's line in the conversation list: last activity, unread, preview.
typedef GroupLine = ({DateTime time, int unread, String preview});

/// C7: what is known of each SCM Core group's newest message, per Host
/// session. Fed by every passive newest-message read: the messages page's own
/// (while it shows) and the D413 background reader's (after a Core chat hint),
/// so the title bar's messages count includes groups without reading twice.
/// Core lists carry no unread, so a group nobody has checked counts 0.
/// One per session (never global state); a session change forgets it.
final class GroupUnreadLedger extends ChangeNotifier
    implements ValueListenable<int> {
  GroupUnreadLedger._(this._session);

  static final _sessions = Expando<GroupUnreadLedger>();
  static GroupUnreadLedger of(BridgeClientSession session) =>
      _sessions[session] ??= GroupUnreadLedger._(session);

  final BridgeClientSession _session;
  final _lines = <SpaceRef, GroupLine>{};
  final _sequences = <SpaceRef, ({int latest, int read})>{};
  final _open = <SpaceRef>{};
  int? _generation;

  void _current() {
    final generation = _session.activeGeneration;
    if (_generation == generation) return;
    _generation = generation;
    _lines.clear();
    _sequences.clear();
    _open.clear();
  }

  GroupLine? line(SpaceRef ref) {
    _current();
    return _lines[ref];
  }

  @override
  int get value {
    _current();
    return _lines.values.fold(0, (sum, line) => sum + line.unread);
  }

  /// A passive newest-message read of [ref] (groups only).
  void record(SpaceRef ref, SocialSpaceHistory history) {
    if (ref.kind != SocialSpaceKind.group) return;
    _current();
    final previous = _sequences[ref];
    final latest = previous != null && previous.latest > history.latest
        ? previous.latest
        : history.latest;
    final read = previous != null && previous.read > history.lastRead
        ? previous.read
        : history.lastRead;
    _sequences[ref] = (latest: latest, read: read);
    final newest = history.messages.isEmpty ? null : history.messages.last;
    final oldLine = _lines[ref];
    final older = previous != null && history.latest < previous.latest;
    final line = (
      time: older && oldLine != null
          ? oldLine.time
          : newest?.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0),
      unread: _open.contains(ref) ? 0 : (latest - read).clamp(0, 999),
      preview: older && oldLine != null ? oldLine.preview : newest?.body ?? '',
    );
    if (_lines[ref] == line) return;
    _lines[ref] = line;
    notifyListeners();
  }

  /// A receipt confirms only its sequence, not messages arriving in flight.
  void read(SpaceRef ref, {required int through}) {
    _current();
    final previous = _sequences[ref];
    if (through < 0 || previous != null && through <= previous.read) return;
    final latest = previous == null || previous.latest < through
        ? through
        : previous.latest;
    _sequences[ref] = (latest: latest, read: through);
    final line = _lines[ref];
    final unread = _open.contains(ref) ? 0 : (latest - through).clamp(0, 999);
    if (line == null || line.unread == unread) return;
    _lines[ref] = (time: line.time, unread: unread, preview: line.preview);
    notifyListeners();
  }

  void showing(SpaceRef? ref) {
    _current();
    _open
      ..clear()
      ..addAll([?ref]);
    final line = ref == null ? null : _lines[ref];
    if (ref != null && line != null && line.unread > 0) {
      _lines[ref] = (time: line.time, unread: 0, preview: line.preview);
      notifyListeners();
    }
  }

  /// Forget groups no longer listed (left, closed).
  void retain(Iterable<SpaceRef> listed) {
    _current();
    final keep = listed.toSet();
    final before = _lines.length;
    _lines.removeWhere((ref, _) => !keep.contains(ref));
    _sequences.removeWhere((ref, _) => !keep.contains(ref));
    if (_lines.length != before) notifyListeners();
  }
}
