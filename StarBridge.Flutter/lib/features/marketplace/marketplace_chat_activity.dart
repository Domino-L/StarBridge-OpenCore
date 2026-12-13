import 'dart:async';

import 'marketplace_chat_focus.dart';
import 'marketplace_chat_frames.dart';
import 'marketplace_chat_unread.dart';
import 'marketplace_port.dart';

/// View-local operations and frame acknowledgements; neither a push nor an
/// automatic scroll is a user operation. All writes still use Focus.admitted.
class TradeChatActivity {
  TradeChatActivity({
    required this.focus,
    required this.unread,
    required this.reference,
    required this.visible,
    required this.row,
    required this.messages,
    required this.port,
    required this.read,
    required this.changed,
  });

  final TradeChatFocus focus;
  final TradeChatUnreadLedger unread;
  final String? Function() reference;
  final bool Function() visible;
  final MarketRow? Function() row;
  final List<MarketRow> Function() messages;
  final MarketplaceChatPort port;
  final Future<void> Function(String) read;
  final void Function() changed;
  final _frames = TradeChatFrames();

  void userActivity() {
    final ref = reference();
    if (ref == null || !visible()) return;
    unawaited(
      focus.userActivity(
        hasUnread:
            (unread.readRow(row())?['unread'] as num? ?? 0) > 0 &&
            unread.newSinceRead(ref, messages()),
        run: () => read(ref),
      ),
    );
  }

  /// Capture at build, acknowledge after that frame. A message arriving between
  /// these points is not covered by this acknowledgement.
  void Function() captureRender(List<MarketRow> messages) {
    final ref = reference();
    final stamp = unread.received(ref);
    final readStamp = unread.readRevision(ref);
    final seen = messages
        .where((m) => m['mine'] != true)
        .map((m) => m['id'])
        .whereType<int>()
        .where((id) => id > 0)
        .toSet();
    final ids = messages
        .where((m) => m['mine'] != true && m['read'] != true)
        .map((m) => m['id'])
        .whereType<int>()
        .where((id) => id > 0)
        .toSet();
    final owner = unread.owner;
    final sequence = ref == null ? 0 : _frames.next(owner, ref);
    return () {
      if (ref == null ||
          owner != unread.owner ||
          readStamp != unread.readRevision(ref) ||
          reference() != ref ||
          !visible() ||
          !_frames.accept(owner, this, ref, sequence)) {
        return;
      }
      if (unread.rendered(ref, stamp, ids, seen: seen)) {
        changed();
        if (port case TradeChatDisplayPort display) {
          unawaited(_publish(display, ref, messages, ids.length, sequence));
        }
      }
    };
  }

  /// Called synchronously before changing the viewport. The usual admission
  /// closure captures the old conversation/generation, but remains live: a
  /// delayed account lookup must refuse after the actual viewport has changed.
  void leaving() {
    final ref = reference();
    if (ref != null &&
        visible() &&
        (row()?['unread'] as num? ?? 0) == 0 &&
        unread.frameCovers(
          ref,
          messages(),
          (unread.readRow(row())?['unread'] as num?)?.toInt() ?? 0,
        )) {
      userActivity();
    }
  }

  Future<void> _publish(
    TradeChatDisplayPort display,
    String ref,
    List<MarketRow> rows,
    int count,
    int sequence,
  ) async {
    try {
      final ids =
          rows
              .where((m) => m['mine'] != true && m['read'] != true)
              .map((m) => m['id'])
              .whereType<int>()
              .toSet()
              .toList()
            ..sort();
      await display.displayed({
        'ref': ref,
        'count': count,
        'frameSequence': sequence,
        'ids': ids.reversed.take(500).toList(),
        'seenIds': rows
            .where((m) => m['mine'] != true)
            .map((m) => m['id'])
            .whereType<int>()
            .where((id) => id > 0)
            .take(500)
            .toList(),
      });
    } on Object {
      // A stale/hidden window cannot publish display state to the primary.
    }
  }

  /// Local engine relay only. This operation never reaches the SCM/Host port.
  MarketRow acceptDisplay(
    MarketRow input,
    bool Function() admitted, {
    Object? source,
  }) {
    final ref = input['ref'], count = input['count'], ids = input['ids'];
    final sequence = input['frameSequence'];
    final seenIds = input['seenIds'] ?? ids;
    if (!admitted() ||
        ref is! String ||
        count is! int ||
        count < 0 ||
        sequence is! int ||
        sequence <= 0 ||
        ids is! List ||
        ids.length > 500 ||
        seenIds is! List ||
        seenIds.length > 500) {
      return {};
    }
    if (!_frames.accept(unread.owner, source ?? this, ref, sequence)) return {};
    final newIds = ids
        .whereType<int>()
        .where((id) => id > unread.readThrough(ref))
        .toSet();
    final shown = newIds.take(count).toSet();
    final seen = input['seenIds'] == null
        ? shown
        : seenIds.whereType<int>().where((id) => id > 0).toSet();
    if (unread.rendered(ref, unread.received(ref), shown, seen: seen)) {
      changed();
    }
    return {};
  }
}

abstract interface class TradeChatDisplayPort {
  Future<void> displayed(MarketRow input);
}
