import '../common/last_online_days.dart';
import '../common/message_utc_offset.dart';

import 'dart:async';

import '../common/chat_room_invitation.dart';

import '../../app/composition/social_activity.dart';

import '../communities/community_invitation_attachment.dart';

import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';
import '../../platform/bridge/bridge_account_access.dart';
import 'direct_messages_module.dart';

final class BridgeDirectMessages
    implements
        DirectMessagesPort,
        DirectMessageActivityPort,
        DirectMessageHintPort,
        DirectMessageActivityHealthPort,
        DirectMessagePushHealthPort,
        DirectMessageReadScopePort,
        DirectMessageIdentityPort,
        DirectMessageDetachPort,
        DirectViewerAvatarPort,
        DirectMessageSender,
        DirectMessageReplyPort,
        DirectMessageTradePort,
        DirectReadReceiptPort {
  BridgeDirectMessages(this.session, {this._ownAvatar})
    : _identity = _identities[session] ??= _BridgeDirectMessageIdentity() {
    _identityChanges = _identity.changes.stream.listen((event) {
      if (!_closed) _events.add(event);
    });
    _subscription = session.events.listen(
      (event) {
        if (event.sessionGeneration != session.activeGeneration) return;
        if (event.name == 'account.changed' ||
            event.name == 'account.avatarChanged' ||
            event.name == 'bootstrap.invalidated') {
          if (event.name != 'account.avatarChanged') _identity.reset(event);
          _accountEpoch++;
          _identityEpoch++;
          cancel();
          _events.add(DirectMessageInvalidation.refresh);
        }
      },
      onDone: () {
        if (!_closed) _events.add(DirectMessageInvalidation.refresh);
      },
    );
  }
  static final _identities = Expando<_BridgeDirectMessageIdentity>();
  final BridgeClientSession session;
  final _BridgeDirectMessageIdentity _identity;
  @override
  DirectMessageReadScope? get readScope =>
      _closed || session.isClosed || session.connectionModeChanging
      ? null
      : DirectMessageReadScope(
          session,
          session.activeGeneration,
          session.connectionModeRevision,
        );
  @override
  void Function() observeReadScope(void Function(bool hard) changed) {
    void Function()? generation, mode;
    try {
      generation = session.observeGenerationChanges((_, _) => changed(true));
      mode = session.registerConnectionModeNetworkWork(
        ConnectionModeNetworkWork(
          pause: () async => changed(session.isClosed),
          reconcile: () async => changed(session.isClosed),
        ),
      );
    } on BridgeDisconnectedException {
      // A closed transport has no scope and cannot admit an offered read.
    }
    return () {
      generation?.call();
      mode?.call();
    };
  }

  @override
  Stream<void> get changes =>
      directMessageActivityChanges(session)
          .where((targets) => targets == null)
          .map((_) {});
  @override
  Stream<List<String>> get hints =>
      directMessageActivityChanges(session)
          .where((targets) => targets != null)
          .map((targets) => targets!);
  @override
  bool get activityHealthy => coreEnabled || socialActivityHealthy(session);
  @override
  bool get pushHealthy => !coreEnabled && directMessagePushHealthy(session);
  @override
  bool get coreEnabled =>
      session.hostCapabilities.contains('directMessages.core');
  @override
  bool get supportsTradeContext => coreEnabled && supportsSending;
  final String? Function()? _ownAvatar;
  @override
  String? get viewerAvatar => _closed ? null : _ownAvatar?.call();
  final _events = StreamController<DirectMessageInvalidation>.broadcast(
    sync: true,
  );
  late final StreamSubscription<BridgeEnvelope> _subscription;
  late final StreamSubscription<DirectMessageInvalidation> _identityChanges;
  final _pending = <BridgeRequestOperation>{};
  int _cancelEpoch = 0;
  int _identityEpoch = 0;
  Completer<void>? _latestRead;
  bool _closed = false;
  @override
  Stream<void> get invalidations => readInvalidations.map((_) {});
  @override
  Stream<DirectMessageInvalidation> get readInvalidations => _events.stream;

  /// Results are dropped by the epoch; the requests stay to report identity.
  @override
  void detach() => _cancelEpoch++;

  @override
  void cancel() {
    _cancelEpoch++;
    for (final operation in _pending) {
      unawaited(operation.cancel());
    }
    _pending.clear();
  }

  @override
  bool get supportsSending =>
      !_closed && session.hostCapabilities.contains('directMessages.send');

  Future<Map<String, Object?>> _read(
    Map<String, Object?> fields, {
    bool send = false,
    bool receipt = false,
  }) async {
    final cancelEpoch = _cancelEpoch;
    final identityEpoch = _identityEpoch;
    final generation = session.activeGeneration;
    _identity.useGeneration(generation);
    final identityRevision = _identity.revision;
    final reading = !send && !receipt;
    final name = receipt
        ? 'directMessages.markRead'
        : send
        ? 'directMessages.send'
        : 'directMessages.read';
    var submitted = false;
    _AccountIdentity? admittedAccount;
    if (_closed && reading) {
      throw const DirectReadFailure('identity_unavailable');
    }
    if (_closed || !session.hostCapabilities.contains(name)) {
      throw const DirectReadFailure('unavailable');
    }
    final read = reading ? Completer<void>() : null;
    if (read != null) _latestRead = read;
    bool currentIdentity() =>
        generation == session.activeGeneration &&
        identityRevision == _identity.revision;
    void checkIdentity() {
      if (!currentIdentity()) {
        throw const DirectReadFailure('identity_unavailable');
      }
    }

    Never loseIdentity(_AccountIdentity? next) {
      // A late failure from a retired admission still fails its own request.
      // Only the current admission may withdraw data from other readers.
      if (currentIdentity()) _identity.lose(next);
      throw const DirectReadFailure('identity_unavailable');
    }

    void checkScope() {
      checkIdentity();
      if (_closed || identityEpoch != _identityEpoch) {
        throw const DirectReadFailure('identity_unavailable');
      }
      if (cancelEpoch != _cancelEpoch) {
        throw const DirectReadFailure('unavailable');
      }
    }

    bool superseded() => read != null && !identical(read, _latestRead);
    Future<Never> discardRead() async {
      // Keep the existing receive loop from retrying over the replacement.
      await _latestRead!.future;
      checkScope();
      throw const DirectReadSuperseded();
    }

    try {
      final account = await _awaitOperation(
        session.beginRequest(
          'account.getCurrent',
          payload: const {'schemaVersion': 1},
        ),
      );
      checkIdentity();
      final hasAccount = coreEnabled
          ? account.payload['schemaVersion'] == 1 &&
                account.payload['state'] == 'signedIn' &&
                account.accountContext != null
          : hasRelayAccount(account);
      if (!hasAccount) loseIdentity(null);
      final context = account.accountContext!;
      final identity = (account.payload['state'], _contextKey(context));
      final previous = _identity.account;
      if (previous != null && previous != identity) loseIdentity(identity);
      _identity.account = admittedAccount = identity;
      checkScope();
      if (superseded()) await discardRead();
      submitted = true;
      final response = await _awaitOperation(
        session.beginRequest(
          name,
          accountContext: context,
          payload: {'schemaVersion': 1, ...fields},
        ),
      );
      checkIdentity();
      final responseContext = response.accountContext;
      if (responseContext != null &&
          _contextKey(responseContext) != _contextKey(context)) {
        loseIdentity(identity);
      }
      checkScope();
      if (superseded()) await discardRead();
      if (response.payload['schemaVersion'] != 1) {
        throw const DirectReadFailure('data_invalid');
      }
      return response.payload;
    } on DirectReadFailure {
      if (send && submitted) throw const DirectReadFailure('outcome_unknown');
      rethrow;
    } on BridgeClientException catch (e) {
      final code = switch (e.code) {
        'directMessages.forbidden' => 'forbidden',
        'directMessages.target_changed' => 'target_changed',
        'directMessages.not_migrated' => 'not_migrated',
        'directMessages.identity_unavailable' ||
        'account.reauthorization_required' => 'identity_unavailable',
        'directMessages.data_invalid' => 'data_invalid',
        _ => 'unavailable',
      };
      if (code == 'identity_unavailable') {
        if (currentIdentity()) {
          // R1 P1-2: only the relay's 401 for the account this request was
          // admitted under is a same-account refusal. The Host also reports
          // account.reauthorization_required for a missing or mismatched
          // session, which cannot prove the account, so it clears.
          if (e.code == 'directMessages.identity_unavailable' &&
              admittedAccount != null &&
              _identity.account == admittedAccount) {
            _identity.refuse();
          } else {
            _identity.lose(null);
          }
        }
        throw DirectReadFailure(send && submitted ? 'outcome_unknown' : code);
      }
      if (send && submitted && code != 'not_migrated') {
        throw const DirectReadFailure('outcome_unknown');
      }
      checkScope();
      if (code == 'unavailable' && superseded()) await discardRead();
      throw DirectReadFailure(code);
    } finally {
      read?.complete();
    }
  }

  Future<BridgeEnvelope> _awaitOperation(
    BridgeRequestOperation operation,
  ) async {
    _pending.add(operation);
    try {
      return await operation.future;
    } finally {
      _pending.remove(operation);
    }
  }

  (String, String, String) _contextKey(BridgeAccountContext context) =>
      (context.environment, context.authority, context.subject);

  @override
  bool get supportsReadReceipts =>
      !_closed && session.hostCapabilities.contains('directMessages.markRead');
  @override
  Future<DirectReadReceipt> markRead(String ref, int through) async {
    final data = await _read({
      'targetRef': ref,
      'throughSequence': through,
    }, receipt: true);
    if (_ref(data) != ref || _number(data, 'readThroughSequence') < through) {
      throw const DirectReadFailure('data_invalid');
    }
    notifySocialReadChanged(session);
    return DirectReadReceipt(
      _number(data, 'readThroughSequence'),
      _number(data, 'unreadCount'),
    );
  }

  int _accountEpoch = 0;
  (int, int)? _repliesScope;
  bool _replies = false;
  (int, int) get _scope => (session.activeGeneration, _accountEpoch);

  @override
  bool get repliesAvailable =>
      coreEnabled || (_replies && _repliesScope == _scope);
  ((int, int), Future<bool>)? _repliesRead;
  int _repliesRefusals = 0;

  /// `communities.chatFeatures` on its own request path: it must not retire
  /// the reads and sends that share [_read]'s epoch. Asked again on every
  /// conversation open; only concurrent reads share one request (the Host owns
  /// how long an answer stays valid).
  @override
  Future<bool> readRepliesAvailable() {
    if (coreEnabled) return Future.value(supportsSending);
    if (_closed ||
        !session.hostCapabilities.contains('communities.chatFeatures')) {
      return Future.value(false);
    }
    final scope = _scope, running = _repliesRead;
    if (running != null && running.$1 == scope) return running.$2;
    late final Future<bool> read;
    read = _readReplies().whenComplete(() {
      if (identical(_repliesRead?.$2, read)) _repliesRead = null;
    });
    _repliesRead = (scope, read);
    return read;
  }

  Future<bool> _readReplies() async {
    final scope = _scope, refusals = _repliesRefusals;
    try {
      final account = await session
          .beginRequest(
            'account.getCurrent',
            payload: const {'schemaVersion': 1},
          )
          .future;
      if (_closed ||
          scope != _scope ||
          account.payload['schemaVersion'] != 1 ||
          !hasRelayAccount(account) ||
          account.accountContext == null) {
        return false;
      }
      final response = await session
          .beginRequest(
            'communities.chatFeatures',
            accountContext: account.accountContext,
            payload: const {'schemaVersion': 1},
          )
          .future;
      final row = response.payload;
      // A refusal after this read began wins: only the next open restores.
      if (_closed || scope != _scope || refusals != _repliesRefusals) {
        return false;
      }
      _repliesScope = scope;
      _replies =
          row['schemaVersion'] == 1 &&
          row['mentions'] is bool &&
          row['replies'] == true;
      return _replies;
    } on Object {
      if (scope == _scope && refusals == _repliesRefusals) {
        _repliesScope = scope;
        _replies = false;
      }
      return false;
    }
  }

  @override
  Future<DirectSendResult> sendReply(
    String ref,
    String text,
    String clientMessageId,
    String replyToMessageId,
  ) => _send(ref, text, clientMessageId, replyToMessageId: replyToMessageId);

  @override
  Future<DirectSendResult> sendTrade(
    String ref,
    String text,
    String clientMessageId, {
    DirectOrderContext? order,
    String? tradeReplyTo,
  }) => supportsTradeContext
      ? _send(
          ref,
          text,
          clientMessageId,
          replyToMessageId: tradeReplyTo,
          order: order,
          tradeReply: tradeReplyTo != null,
        )
      : Future.value(const DirectSendResult('rejected', error: 'unavailable'));

  @override
  Future<DirectSendResult> send(
    String ref,
    String text,
    String clientMessageId,
  ) => _send(ref, text, clientMessageId);

  Future<DirectSendResult> _send(
    String ref,
    String text,
    String clientMessageId, {
    String? replyToMessageId,
    DirectOrderContext? order,
    bool tradeReply = false,
  }) async {
    Map<String, Object?> data;
    final reply = replyToMessageId != null && repliesAvailable
        ? replyToMessageId
        : null;
    try {
      data = await _read({
        'targetRef': ref,
        'text': text,
        'clientMessageId': clientMessageId,
        'replyToMessageId': ?reply,
        if (order != null) 'orderNumber': order.reference,
        if (tradeReply) 'tradeReply': true,
      }, send: true);
    } on DirectReadFailure catch (e) {
      return DirectSendResult(
        e.code == 'outcome_unknown' ? 'unknown' : 'rejected',
        error: e.code,
      );
    }
    try {
      if (_ref(data) != ref) throw const DirectReadFailure('data_invalid');
      final status = _string(data, 'status', 64);
      if (status == 'unknown') return const DirectSendResult('unknown');
      if (status == 'rejected') {
        final error = data['error'];
        // The Host refused the reply key: off until the next open asks again.
        if (reply != null && error == 'invalid_request') {
          _replies = false;
          _repliesRefusals++;
          _repliesRead = null;
        }
        return DirectSendResult(
          'rejected',
          error:
              const {
                'busy',
                'limit',
                'invalid_request',
                'unavailable',
                'forbidden',
                'identity_unavailable',
                'target_changed',
                'not_migrated',
                'data_invalid',
                'rate_limited',
                'request_pending',
                'rejected',
              }.contains(error)
              ? error as String
              : 'rejected',
        );
      }
      if (!const {'sent', 'duplicate', 'request_sent'}.contains(status)) {
        throw const DirectReadFailure('data_invalid');
      }
      final row = data['message'] as Map;
      if (row['incoming'] != false ||
          (row['clientMessageId'] ?? row['messageId']) != clientMessageId ||
          row['text'] != text.trim() ||
          row['attachmentKind'] != (order == null ? null : 'trade_order') ||
          _number(row, 'sequence') == 0) {
        throw const DirectReadFailure('data_invalid');
      }
      return DirectSendResult(
        status,
        message: DirectMessage(
          _number(row, 'sequence'),
          _string(row, 'messageId', 256),
          false,
          text.trim(),
          DateTime.parse(_string(row, 'createdAt', 64)),
          row['attachmentKind'] as String?,
          clientMessageId: row['clientMessageId'] as String?,
          senderUtcOffsetMinutes: parseSenderUtcOffsetMinutes(
            row['senderUtcOffsetMinutes'],
          ),
          tradeContext: DirectOrderContext.parse(row['tradeContext']),
        ),
      );
    } catch (_) {
      return const DirectSendResult('unknown');
    }
  }

  @override
  Future<List<Conversation>> directory() async =>
      parseConversations(await _read({}));
  @override
  Future<DirectPage> history(
    String ref, {
    int before = 0,
    int after = 0,
  }) async => parseDirectPage(
    await _read({
      'targetRef': ref,
      if (before > 0) 'before': before,
      if (after > 0) 'after': after,
    }),
  );
  @override
  Future<void> close() async {
    _closed = true;
    cancel();
    await _identityChanges.cancel();
    await _subscription.cancel();
    await _events.close();
  }
}

typedef _AccountIdentity = (Object?, (String, String, String));

/// The directory and each view have independent bridge requests on a session.
/// They share the identity boundary so a discovery fences all of those reads.
final class _BridgeDirectMessageIdentity {
  final changes = StreamController<DirectMessageInvalidation>.broadcast(
    sync: true,
  );
  _AccountIdentity? account;
  int revision = 0;
  int? _generation;
  int? _resetSequence;

  void useGeneration(int generation) {
    if (_generation == generation) return;
    _generation = generation;
    _resetSequence = null;
    account = null;
    revision++;
  }

  void reset(BridgeEnvelope event) {
    useGeneration(event.sessionGeneration);
    if (_resetSequence == event.sequence) return;
    _resetSequence = event.sequence;
    account = null;
    revision++;
  }

  void lose(_AccountIdentity? next) {
    account = next;
    revision++;
    changes.add(DirectMessageInvalidation.identityLost);
  }

  /// R2 P1-3: a same-account refusal leaves the identity revision alone, so
  /// an account check or a hard failure already in flight still lands. The
  /// views fence their own in-flight results on identityRefused.
  void refuse() => changes.add(DirectMessageInvalidation.identityRefused);
}

String _string(Map data, String key, [int max = 4096]) {
  final value = data[key];
  if (value is! String || value.length > max) {
    throw const DirectReadFailure('data_invalid');
  }
  return value;
}

int _number(Map data, String key) {
  final value = data[key];
  if (value is! int || value < 0) throw const DirectReadFailure('data_invalid');
  return value;
}

String _ref(Map data) {
  final value = _string(data, 'targetRef', 32);
  if (!RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(value)) {
    throw const DirectReadFailure('data_invalid');
  }
  return value;
}

String _state(Map data) {
  final value = _string(data, 'state', 64);
  return const {
        'none',
        'friend',
        'accepted',
        'request_incoming',
        'request_outgoing',
        'trade',
      }.contains(value)
      ? value
      : 'unknown';
}

List<Conversation> parseConversations(Map<String, Object?> data) {
  final rows = data['conversations'];
  final seen = <String>{};
  if (data['schemaVersion'] != 1 || rows is! List || rows.length > 2000) {
    throw const DirectReadFailure('data_invalid');
  }
  final result = rows.map((item) {
    final row = item as Map;
    final ref = _ref(row);
    if (!seen.add(ref)) throw const DirectReadFailure('data_invalid');
    final call = _string(row, 'callsign', 512);
    final game = _string(row, 'gameId', 512);
    return Conversation(
      ref,
      call.isEmpty ? game : call,
      _string(row, 'preview'),
      DateTime.parse(_string(row, 'lastMessageAt', 64)),
      _number(row, 'unreadCount'),
      _state(row),
      avatar: inlineAvatar(row['avatarImageData']),
      gameId: game,
      conversationKey: readConversationKey(row['conversationKey']),
      presence: conversationPresence(_state(row), row['presence']),
      lastOnlineDays: _state(row) == 'friend'
          ? readLastOnlineDays(row['lastOnlineDays'])
          : null,
    );
  }).toList();
  if (_number(data, 'totalUnread') != result.fold(0, (n, r) => n + r.unread)) {
    throw const DirectReadFailure('data_invalid');
  }
  return List.unmodifiable(result);
}

String? readConversationKey(Object? value) {
  if (value == null) return null;
  if (value is! String || !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(value)) {
    throw const FormatException();
  }
  return value.toUpperCase();
}

String? inlineAvatar(Object? value) =>
    value is String &&
        value.length <= ((512 * 1024 + 2) ~/ 3 * 4) + 24 &&
        (value.startsWith('data:image/png;base64,') ||
            value.startsWith('data:image/jpeg;base64,'))
    ? value
    : null;

DirectPage parseDirectPage(Map<String, Object?> data) {
  if (data['schemaVersion'] != 1 ||
      data['messages'] is! List ||
      (data['messages'] as List).length > 50 ||
      data['hasOlder'] is! bool ||
      data['canSend'] is! bool) {
    throw const DirectReadFailure('data_invalid');
  }
  final ids = <String>{};
  int previous = 0;
  final rows = (data['messages'] as List).map((item) {
    final row = item as Map;
    final sequence = _number(row, 'sequence');
    final id = _string(row, 'messageId', 256);
    if (sequence <= previous ||
        id.isEmpty ||
        !ids.add(id) ||
        row['incoming'] is! bool) {
      throw const DirectReadFailure('data_invalid');
    }
    previous = sequence;
    final attachment = row['attachmentKind'];
    if (attachment != null && attachment is! String) {
      throw const DirectReadFailure('data_invalid');
    }
    final invitation = row['communityInvitation'];
    final roomInvitation = row['roomInvitation'];
    if (roomInvitation != null &&
        (attachment != 'party_room_invitation' || roomInvitation is! Map)) {
      throw const DirectReadFailure('data_invalid');
    }
    if (invitation != null &&
        (attachment != 'fleet_invitation' || invitation is! Map)) {
      throw const DirectReadFailure('data_invalid');
    }
    return DirectMessage(
      sequence,
      id,
      row['incoming'] as bool,
      _string(row, 'text'),
      DateTime.parse(_string(row, 'createdAt', 64)),
      attachment == null
          ? null
          : const {
              'overlay_preset',
              'party_room_invitation',
              'fleet_invitation',
              'trade_order',
              'trade_unavailable',
            }.contains(attachment)
          ? attachment as String
          : 'unknown',
      communityInvitation: invitation == null
          ? null
          : CommunityInvitationAttachment.parse(invitation as Map),
      roomInvitation: roomInvitation == null
          ? null
          : ChatRoomInvitation.parse(roomInvitation as Map),
      replyTo: DirectMessageReplyTo.parse(row['replyTo']),
      clientMessageId: row['clientMessageId'] as String?,
      senderUtcOffsetMinutes: parseSenderUtcOffsetMinutes(
        row['senderUtcOffsetMinutes'],
      ),
      tradeContext: DirectOrderContext.parse(row['tradeContext']),
      kind: row['kind'] is String ? row['kind'] as String : 'player',
    );
  }).toList();
  final oldest = _number(data, 'oldestSequence');
  final latest = _number(data, 'latestSequence');
  if (oldest != (rows.firstOrNull?.sequence ?? 0) ||
      latest < previous ||
      (data['hasOlder'] == true && oldest == 0)) {
    throw const DirectReadFailure('data_invalid');
  }
  return DirectPage(
    _ref(data),
    List.unmodifiable(rows),
    oldest,
    latest,
    data['hasOlder'] as bool,
    _state(data),
    canSend: data['canSend'] as bool,
    localHistoryUnavailable: data['localHistoryUnavailable'] == true,
  );
}
