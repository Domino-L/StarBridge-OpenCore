import 'dart:async';

import '../../platform/bridge/bridge_client_session.dart';
import '../../shared/conversation_drafts.dart';
import '../../shared/draft_submission.dart';
import '../common/ordered_send_queue.dart';
import 'bridge_social_spaces.dart';

final class SpaceOutgoing extends OrderedOutgoing {
  SpaceOutgoing(this.bridge, this.ref, this.token, this.drafts)
    : super(token.id, (token.value['text'] as String).trim(), DateTime.now());

  final BridgeSocialSpaces bridge;
  final SpaceRef ref;
  final DraftSubmission token;
  final ConversationDrafts? drafts;
  bool saved = false;
  int? get replyToId => (token.value['reply'] as Map?)?['id'] as int?;
  @override
  SpaceRef get queueKey => ref;
}

typedef _Result = ({SocialSpaceMessage? receipt, String? error});
typedef _Listener = void Function(SpaceRef? ref, SocialSpaceMessage? receipt);

/// One outbox per Host session. A page without a window draft service can
/// still be closed and reopened within this session. A detached window also
/// persists its tokens for the next opening, without replaying them on load.
final class GroupPendingDrafts {
  static final _sessions = Expando<GroupPendingDrafts>();
  static GroupPendingDrafts of(BridgeClientSession session) =>
      _sessions[session] ??= GroupPendingDrafts._(session);

  GroupPendingDrafts._(BridgeClientSession session) {
    session.observeGenerationChanges((_, _) => clear());
    session.events.listen((event) {
      if (event.name == 'account.changed' ||
          event.name == 'bootstrap.invalidated') {
        clear();
      }
    });
    session.hostCapabilityChanges.addListener(() {
      if (!session.hostCapabilities.contains(BridgeSocialSpaces.capability)) {
        clear();
      }
    });
    session.closedChanged.addListener(clear);
  }

  final listeners = <_Listener>{};
  late final _queue = _SpaceQueue(this);
  int _epoch = 0;
  void clear() {
    _epoch++;
    _writes = Future.value();
    _queue.clear();
  }

  void _changed([SpaceRef? ref, SocialSpaceMessage? receipt]) {
    for (final listener in listeners.toList()) {
      listener(ref, receipt);
    }
  }

  List<SpaceOutgoing> forRoom(SpaceRef? ref) =>
      _queue.entries.where((e) => e.ref == ref).toList();

  // Serialize local read/modify/write adapters too. A second submission may
  // start saving before the first receipt, never before its pending write.
  Future<void> _writes = Future.value();
  Future<void> _persist(Future<void> Function() write) {
    final epoch = _epoch;
    final result = _writes.then((_) async {
      if (epoch == _epoch) await write();
    });
    _writes = result.catchError((Object _) {});
    return result;
  }

  Future<void>? _prepare(SpaceOutgoing entry) {
    final drafts = entry.drafts;
    if (drafts == null || entry.saved) return null;
    return _persist(() async {
      await drafts.begin(entry.token);
      entry.saved = true;
    });
  }

  void _confirmed(SpaceOutgoing entry) {
    final drafts = entry.drafts;
    if (drafts == null) return;
    // If cleanup is unavailable, the next history read can retire this id.
    unawaited(
      _persist(() async {
        await drafts.confirm(entry.token);
      }).catchError((Object _) {}),
    );
  }

  Future<void> restore(
    BridgeSocialSpaces bridge,
    SpaceRef ref,
    ConversationDrafts drafts,
    Iterable<SocialSpaceMessage> Function() history,
    bool Function() current,
  ) async {
    final epoch = _epoch;
    try {
      await _writes;
      if (!current() || epoch != _epoch) return;
      final tokens = await drafts.pendingSubmissions('group:${ref.key}');
      if (!current() || epoch != _epoch) return;
      for (final token in tokens) {
        if (token.key != 'group:${ref.key}' || token.value['text'] is! String) {
          continue;
        }
        _queue.restoreFailed(
          SpaceOutgoing(bridge, ref, token, drafts)..saved = true,
        );
      }
      reconcile(ref, history());
    } on Object {
      // Do not replace an unreadable pending slot with an empty one.
    }
  }

  void enqueue(
    BridgeSocialSpaces bridge,
    SpaceRef ref,
    DraftSubmission token,
    ConversationDrafts? drafts,
  ) {
    final revision = token.value['revision'];
    final existing = forRoom(ref)
        .where(
          (e) =>
              e.id == token.id ||
              revision != null && e.token.value['revision'] == revision,
        )
        .firstOrNull;
    if (existing != null) {
      _queue.retry(existing.id);
      return;
    }
    _queue.submit(SpaceOutgoing(bridge, ref, token, drafts));
  }

  void retry(SpaceRef ref, String id) {
    if (forRoom(ref).any((e) => e.id == id)) _queue.retry(id);
  }

  void reconcile(SpaceRef ref, Iterable<SocialSpaceMessage> history) {
    final ids = {
      for (final row in history)
        if (row.isSelf) row.clientMessageId,
    };
    _queue.reconcileWhere(
      (entry) => entry.ref == ref && ids.contains(entry.id),
    );
  }
}

final class _SpaceQueue extends OrderedSendQueue<SpaceOutgoing, _Result> {
  _SpaceQueue(this.owner)
    : super(
        changed: owner._changed,
        prepare: owner._prepare,
        confirmed: owner._confirmed,
      );
  final GroupPendingDrafts owner;

  @override
  Future<_Result> Function(SpaceOutgoing) resolveSender() => _send;

  Future<_Result> _send(SpaceOutgoing entry) async {
    try {
      final receipt = await entry.bridge.write(
        'send',
        (value) => SocialSpaceMessage.fromJson(value as Map),
        ref: entry.ref,
        current: () => entries.contains(entry),
        fields: {
          'clientMessageId': entry.id,
          'body': entry.text,
          'replyToId': ?entry.replyToId,
        },
      );
      return (receipt: receipt, error: null);
    } on BridgeClientException catch (error) {
      // Core reports uncertain writes (including HTTP 5xx) as outcome_unknown.
      // A rate limit is an explicit refusal even when marked retryable.
      const uncertain = {
        'socialSpaces.outcome_unknown',
        'bridge.timeout',
        'bridge.disconnected',
      };
      return (
        receipt: null,
        error: uncertain.contains(error.code) ? null : error.code,
      );
    }
  }

  @override
  bool confirms(SpaceOutgoing entry, _Result result) {
    final row = result.receipt;
    return row != null &&
        row.isSelf &&
        row.clientMessageId == entry.id &&
        row.body == entry.text &&
        row.sequence > 0;
  }

  @override
  String? rejection(_Result result) => result.error;

  @override
  void Function(SpaceOutgoing, _Result) get onResult => _finish;

  void _finish(SpaceOutgoing entry, _Result result) {
    if (entry.state != DirectOutgoingState.confirmed) return;
    owner._changed(entry.ref, result.receipt);
    reconcileWhere((e) => identical(e, entry));
  }
}
