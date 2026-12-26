
import 'dart:async';

import '../../app/composition/social_activity.dart';

import 'package:flutter/foundation.dart';

import '../../platform/bridge/activity_protocol.dart';
import '../../platform/bridge/activity_scope_handoff.dart';
import '../../platform/bridge/bridge_account_access.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';
import '../../shared/diagnostics/loading_read_scope.dart';

class InboxItem {
  const InboxItem(
    this.reference,
    this.category,
    this.priority,
    this.title,
    this.body,
    this.created,
    this.read,
    this.target,
    this.action,
    this.available, [
    this.actionEntityId = '',
    this.activityKind,
    this.points,
    this.eventKey,
  ]);
  final String reference, category, priority, title, body, target, action;
  final String actionEntityId;
  final String? eventKey;
  String get readKey => eventKey ?? reference;
  final String? activityKind;

  /// Points arrived (0.7.4, D518): a local 系统 notice the host builds for a
  /// special grant only (福利 / 人工发放); the copy comes from the same labels
  /// as the shop's records.
  final ({
    int entryId,
    String kind,
    String sourceKey,
    int delta,
    int balanceAfter,
  })?
  points;
  bool get isSchedule => const {
    'EventCreated',
    'EventRescheduled',
    'EventCancelled',
  }.contains(activityKind);
  final DateTime created;
  final bool read, available;
  InboxItem asRead() => InboxItem(
    reference,
    category,
    priority,
    title,
    body,
    created,
    true,
    target,
    action,
    available,
    actionEntityId,
    activityKind,
    points,
    eventKey,
  );

  static InboxItem parse(Map<String, Object?> value) {
    String text(String key) => value[key] is String
        ? value[key] as String
        : throw const FormatException('Invalid inbox text');
    final reference = text('reference');
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(reference) ||
        value['read'] is! bool ||
        value['isAvailable'] is! bool) {
      throw const FormatException('Invalid inbox item');
    }
    final localPoints =
        value['source'] == 'local' &&
        value['category'] == 'system' &&
        value.containsKey('pointsEntryId');
    final pointsEntryId = value['pointsEntryId'];
    final pointsKind = value['pointsKind'];
    final pointsSourceKey = value['pointsSourceKey'];
    final pointsDelta = value['pointsDelta'];
    final pointsBalance = value['pointsBalanceAfter'];
    if (localPoints &&
        (pointsEntryId is! int ||
            pointsEntryId <= 0 ||
            pointsKind is! String ||
            pointsKind.isEmpty ||
            pointsSourceKey is! String ||
            pointsDelta is! int ||
            pointsDelta <= 0 ||
            pointsBalance is! int ||
            pointsBalance < 0 ||
            value['read'] != true)) {
      throw const FormatException('Invalid local points notice');
    }
    return InboxItem(
      reference,
      text('category'),
      text('priority'),
      text('title'),
      text('body'),
      DateTime.parse(text('createdAt')),
      value['read'] as bool,
      text('actionTarget'),
      text('actionLabel'),
      value['isAvailable'] as bool,
      value['actionEntityId'] is String
          ? value['actionEntityId'] as String
          : '',
      value['activityKind'] as String?,
      localPoints
          ? (
              entryId: pointsEntryId as int,
              kind: pointsKind as String,
              sourceKey: pointsSourceKey as String,
              delta: pointsDelta as int,
              balanceAfter: pointsBalance as int,
            )
          : null,
      switch (value['eventKey']) {
        final String key when RegExp(r'^[a-f0-9]{64}$').hasMatch(key) => key,
        _ => null,
      },
    );
  }
}

/// Account-scoped receipts. Fetching never marks read; visible UI reports reads.
class NotificationInboxController extends ChangeNotifier {
  NotificationInboxController(this.session, {DateTime Function()? now})
    : _now = now ?? DateTime.now {
    if (session != null) {
      ActivityProtocol.of(session!).addListener(_hideActivities);
      _activity = socialActivityChanges(session!).listen((_) {
        if (busy) {
          _wakePending = true;
        } else {
          unawaited(_refreshAutomatically(quiet: true));
        }
      });
    }
    _events = session?.events.listen((event) {
      final payload = event.payload;
      final hallConnection = switch (payload['push']) {
        {'kind': 'inboxHealth', 'connection': final int connection}
            when event.name == 'marketplace.realtime' =>
          connection,
        _ => null,
      };
      final presenceChanged =
          event.name == 'notificationInbox.changed' &&
          payload['scmPushHealthy'] is bool &&
          payload.length == 2;
      if ((hallConnection != null || presenceChanged) &&
          event.sessionGeneration == session?.activeGeneration &&
          payload['schemaVersion'] == 1) {
        _scmHealthVersion++;
        if (hallConnection != null && hallConnection != _hallConnection) {
          _hallConnection = hallConnection;
          _scmCacheSupported = false;
          _updateTimer();
        }
        _lastSuccessfulRead = null;
        if (busy) {
          _wakePending = true;
        } else {
          unawaited(_refreshAutomatically(quiet: true, forceRead: true));
        }
      }
      if (event.name == 'notificationSettings.pendingManagement') {
        final payload = event.payload;
        final count = payload['count'];
        if (payload.length == 2 &&
            payload['schemaVersion'] == 1 &&
            count is int &&
            count >= 0 &&
            count <= 640000 &&
            event.sessionGeneration == session?.activeGeneration) {
          pendingManagement.value = count;
        }
      }
      if (event.name == 'account.changed' ||
          event.name == 'bootstrap.invalidated') {
        _epoch++;
        _hallConnection = 0;
        _scmCacheSupported = false;
        _updateTimer();
        _wakePending = false;
        _owner = null;
        _replaceReceiptOwner(null, null);
        _cancelQueuedReads();
        items = const [];
        ready = false;
        busy = false;
        unread.value = 0;
        pendingManagement.value = 0;
        notifyListeners();
        unawaited(_refreshAutomatically());
      }
    });
  }
  final BridgeClientSession? session;
  final DateTime Function() _now;
  DateTime? _lastSuccessfulRead;
  int? _readGeneration;
  final unread = ValueNotifier<int>(0);
  // Management work remains pending even after its inbox notice is read.
  // The existing authenticated Host feed owns this count, not this inbox UI.
  final pendingManagement = ValueNotifier<int>(0);
  StreamSubscription<BridgeEnvelope>? _events;
  StreamSubscription<void>? _activity;
  Timer? _timer;
  BridgeAccountContext? _owner;
  int _epoch = 0;
  bool _disposed = false;
  bool _wakePending = false;
  bool _scmCacheSupported = false;
  bool _started = false;
  int _scmHealthVersion = 0, _hallConnection = 0;
  bool busy = false, ready = false;
  String? error;
  int skippedItems = 0;
  int _scmPage = 1;
  String? _scmSnapshot;
  bool scmHasMore = false, scmPartial = false, scmHistoryLimit = false;
  int _accountSession = 0;
  int get accountSession => _accountSession;
  BridgeAccountContext? _receiptOwner;
  int? _receiptGeneration;
  final _confirmedReads = <String>{};

  void _replaceReceiptOwner(BridgeAccountContext? owner, int? generation) {
    if (_receiptGeneration == generation &&
        _receiptOwner?.environment == owner?.environment &&
        _receiptOwner?.authority == owner?.authority &&
        _receiptOwner?.subject == owner?.subject) {
      return;
    }
    _receiptOwner = owner;
    _receiptGeneration = generation;
    _accountSession++;
    _confirmedReads.clear();
  }

  void _resetScmHistory() {
    _scmPage = 1;
    _scmSnapshot = null;
    scmHistoryLimit = false;
    scmHasMore = false;
    scmPartial = false;
    skippedItems = 0;
  }

  Future<bool> loadMore() => scmHasMore
      ? _read(quiet: true, throughPage: _scmPage + 1)
      : Future.value(false);
  List<InboxItem> _items = const [];
  final _queuedReads = <String, Completer<bool>>{};
  final _sendingReads = <String, Completer<bool>>{};

  List<InboxItem> get items => _queuedReads.isEmpty && _sendingReads.isEmpty
      ? _items
      : List.unmodifiable(
          _items.map(
            (item) =>
                !item.read &&
                    (_queuedReads.containsKey(item.readKey) ||
                        _sendingReads.containsKey(item.readKey))
                ? item.asRead()
                : item,
          ),
        );

  set items(List<InboxItem> value) => _items = List.unmodifiable(
    value.where((item) => item.category != 'contractCollaboration'),
  );

  void _updateUnread() {
    unread.value = _unreadCount(items);
  }

  void _cancelQueuedReads() {
    _resetScmHistory();
    for (final receipt in [..._queuedReads.values, ..._sendingReads.values]) {
      receipt.complete(false);
    }
    _queuedReads.clear();
    _sendingReads.clear();
  }

  void _afterRequest() {
    if (_queuedReads.isNotEmpty) {
      unawaited(_flushReads());
    } else if (_wakePending) {
      _wakePending = false;
      unawaited(_refreshAutomatically(quiet: true, forceRead: true));
    }
  }

  bool get activitiesVisible =>
      session != null && ActivityProtocol.of(session!).visible;

  bool get scheduleNoticesVisible =>
      session != null && ActivityProtocol.of(session!).eventsForwarded;

  /// D574: friend requests remind only inside friends (friends page, friends
  /// window and the friends icon count).
  static bool friendRequest(InboxItem item) => item.target == 'friend_requests';

  /// D574/D578–D581: one place reminds per kind. The inbox is the history and
  /// may list a kind another place owns, as a record that never counts in the
  /// bell: friend events (friends), trade messages (chat + trade hall), trade
  /// progress (trade hall).
  static bool reminds(InboxItem item) =>
      !friendRequest(item) &&
      !const {'social', 'tradeChat', 'trade'}.contains(item.category);

  /// D580: room invitations and applications belong to rooms; not listed.
  static bool roomNotice(InboxItem item) =>
      item.category == 'room' ||
      item.target == 'room_invitations' ||
      item.target == 'room_applications';

  int _unreadCount(Iterable<InboxItem> rows) =>
      rows.where((item) => !item.read && reminds(item)).length;

  bool _visible(InboxItem item) =>
      !roomNotice(item) &&
      (item.isSchedule
          ? scheduleNoticesVisible
          : activitiesVisible ||
                (item.category != 'activities' &&
                    item.target != 'organization_activities'));

  void _hideActivities() {
    if (_disposed) return;
    items = List.unmodifiable(_items.where(_visible));
    unread.value = _unreadCount(items);
    notifyListeners();
  }

  Future<Map<String, Object?>?> resolveActivity(String reference) async {
    final bridge = session, owner = _owner;
    if (bridge == null ||
        owner == null ||
        !activitiesVisible ||
        !bridge.hostCapabilities.contains(activityResolveNotice) ||
        !items.any(
          (item) =>
              item.reference == reference &&
              item.available &&
              _visible(item) &&
              item.target == 'organization_activities',
        )) {
      return null;
    }
    final epoch = _epoch, generation = bridge.activeGeneration;
    try {
      final response = await bridge.request(
        activityResolveNotice,
        accountContext: owner,
        payload: {'schemaVersion': 1, 'reference': reference},
      );
      if (!_current(epoch, generation) ||
          !activitiesVisible ||
          !sameActivityAccount(owner, response.accountContext) ||
          response.payload['schemaVersion'] != 1 ||
          (response.payload.containsKey('eventId') &&
              !ActivityProtocol.of(bridge).eventsForwarded)) {
        return null;
      }
      return response.payload;
    } on BridgeClientException {
      return null;
    }
  }

  void start() {
    _started = true;
    unawaited(_refreshAutomatically());
    _updateTimer();
  }

  void _updateTimer() {
    if (_scmCacheSupported) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    if (!_started || _disposed || session == null) return;
    _timer ??= Timer.periodic(const Duration(seconds: 60), (_) {
      if (!busy) {
        unawaited(_refreshAutomatically(quiet: true));
      }
    });
  }

  // Classify the actual automatic caller. Quiet UI presentation alone does not
  // make a public/manual refresh passive, and markRead readback stays with it.
  Future<bool> _refreshAutomatically({
    bool quiet = false,
    bool forceRead = false,
  }) => backgroundLoadingRead(
    () => _read(quiet: quiet, allowScmCache: !forceRead && _scmCacheSupported),
  );

  bool _current(int epoch, int generation) =>
      !_disposed && epoch == _epoch && generation == session?.activeGeneration;

  Future<bool> refresh({bool quiet = false, bool reuseFresh = false}) =>
      _read(quiet: quiet, reuseFresh: reuseFresh);

  Future<bool> _read({
    bool quiet = false,
    bool reuseFresh = false,
    bool allowScmCache = false,
    int? throughPage,
  }) async {
    if (_disposed || busy) return false;
    final bridge = session;
    if (bridge == null ||
        !bridge.hostCapabilities.contains('notificationInbox.read')) {
      error = 'unavailable';
      notifyListeners();
      return false;
    }
    final epoch = _epoch, generation = bridge.activeGeneration;
    final protocol = ActivityProtocol.of(bridge);
    final connection = protocol.connection.value;
    bool currentConnection() => protocol.connection.value == connection;
    final age = _lastSuccessfulRead == null
        ? null
        : _now().difference(_lastSuccessfulRead!);
    if (reuseFresh &&
        ready &&
        error == null &&
        _owner != null &&
        _readGeneration == generation &&
        age != null &&
        !age.isNegative &&
        age < const Duration(seconds: 15)) {
      return true;
    }
    busy = true;
    if (!quiet) error = null;
    notifyListeners();
    try {
      final account = await bridge.request(
        'account.getCurrent',
        payload: const {'schemaVersion': 1},
      );
      if (!_current(epoch, generation) || !currentConnection()) return false;
      if (!hasRelayAccount(account)) {
        items = const [];
        ready = false;
        unread.value = 0;
        pendingManagement.value = 0;
        _owner = null;
        _replaceReceiptOwner(null, null);
        _cancelQueuedReads();
        error = 'signedOut';
        return false;
      }
      // Wire decoding creates a new DTO each time. Identity, environment and
      // generation determine ownership; object identity is not an account key.
      final nextOwner = account.accountContext!;
      if (_owner != null &&
          (_readGeneration != generation ||
              _owner!.environment != nextOwner.environment ||
              _owner!.authority != nextOwner.authority ||
              _owner!.subject != nextOwner.subject)) {
        _cancelQueuedReads();
        items = const [];
        ready = false;
        unread.value = 0;
      }
      _replaceReceiptOwner(nextOwner, generation);
      _owner = nextOwner;
      final page = throughPage == _scmPage + 1
          ? throughPage!
          : _scmSnapshot == null
          ? 1
          : _scmPage;
      final healthVersion = _scmHealthVersion;
      final response = await bridge.request(
        'notificationInbox.read',
        accountContext: _owner,
        payload: {
          'schemaVersion': 1,
          'includeSources': true,
          if (allowScmCache && page == 1) 'allowScmCache': true,
          if (page > 1) 'scmPage': page,
          if (page > 1 && _scmSnapshot != null) 'scmSnapshot': _scmSnapshot,
        },
      );
      if (!_current(epoch, generation) || !currentConnection()) return false;
      final body = response.payload;
      if (body['schemaVersion'] != 1 || body['items'] is! List) {
        throw const FormatException('Invalid inbox');
      }
      final rows = body['items'] as List;
      if (rows.length > 5000) {
        throw const FormatException('Invalid inbox count');
      }
      final next = <InboxItem>[];
      final references = <String>{};
      var ignoredContractUnread = 0;
      skippedItems = 0;
      for (final row in rows) {
        try {
          // Older hosts still append these records. Ignore before parsing.
          if (row is Map && row['category'] == 'contractCollaboration') {
            if (row['read'] == false) ignoredContractUnread++;
            continue;
          }
          final item = InboxItem.parse(Map<String, Object?>.from(row as Map));
          if (references.add(item.reference)) {
            next.add(item);
          } else {
            skippedItems++;
          }
        } on FormatException {
          skippedItems++;
        } on TypeError {
          skippedItems++;
        }
      }
      if (skippedItems == 0 &&
          body['unreadCount'] !=
              next.where((v) => !v.read).length + ignoredContractUnread) {
        throw const FormatException('Invalid inbox count');
      }
      // A response started before a disconnect cannot restore cache permission.
      if (healthVersion == _scmHealthVersion) {
        _scmCacheSupported = body['hallInboxReady'] == true;
        _updateTimer();
      }
      final scm = switch (body['sources']) {
        {'scm': final Map source} => source,
        _ => null,
      };
      scmPartial = scm?['ok'] == false;
      scmHasMore = scm?['hasMore'] == true;
      scmHistoryLimit = scm?['historyLimit'] == true;
      _scmPage = switch (scm?['page']) {
        final int number when number >= 1 && number <= page => number,
        _ => scmPartial ? 1 : page,
      };
      _scmSnapshot = switch (scm?['snapshot']) {
        final String id when RegExp(r'^[a-f0-9]{32}$').hasMatch(id) => id,
        _ => null,
      };
      // Host observers may append local notices after sorting other sources.
      // List.sort is not stable: use the original index to break timestamp ties.
      final positions = {for (var i = 0; i < next.length; i++) next[i]: i};
      next.sort((a, b) {
        final byCreated = b.created.compareTo(a.created);
        return byCreated != 0
            ? byCreated
            : positions[a]!.compareTo(positions[b]!);
      });
      items = List.unmodifiable(
        next
            .where(_visible)
            .map(
              (item) =>
                  _confirmedReads.contains(item.readKey) ? item.asRead() : item,
            ),
      );
      unread.value = _unreadCount(items);
      ready = true;
      error = null;
      _lastSuccessfulRead = _now();
      _readGeneration = generation;
      return true;
    } catch (failure) {
      if (_current(epoch, generation) && currentConnection()) {
        final recoverable =
            failure is BridgeClientException &&
            (failure.retryable ||
                failure is BridgeCancelledException ||
                const {
                  'service.paused',
                  'service.retired',
                  'service.unavailable',
                }.contains(failure.code));
        if (!recoverable) {
          items = const [];
          ready = false;
          unread.value = 0;
          _owner = null;
          _resetScmHistory();
          _readGeneration = null;
          _lastSuccessfulRead = null;
        }
        _scmCacheSupported = false;
        _updateTimer();
        error = 'read';
      }
      return false;
    } finally {
      if (_current(epoch, generation)) {
        busy = false;
        notifyListeners();
        _afterRequest();
      }
    }
  }

  Future<bool> markRead(List<InboxItem> selected) async {
    if (_disposed ||
        !ready ||
        session == null ||
        _owner == null) {
      return false;
    }
    final keys = selected.map((item) => item.readKey).toSet();
    final receipts = [
      for (final item in _items)
        if (!item.read && keys.contains(item.readKey))
          (_sendingReads[item.readKey] ??
                  _queuedReads.putIfAbsent(item.readKey, Completer<bool>.new))
              .future,
    ];
    if (receipts.isEmpty) return true;
    _updateUnread();
    if (busy) {
      notifyListeners();
    } else {
      unawaited(_flushReads());
    }
    return (await Future.wait(receipts)).every((confirmed) => confirmed);
  }

  Future<void> _flushReads() async {
    final bridge = session, owner = _owner;
    if (busy || _queuedReads.isEmpty) return;
    if (_disposed ||
        bridge == null ||
        owner == null ||
        !ready) {
      _cancelQueuedReads();
      return;
    }
    final epoch = _epoch, generation = bridge.activeGeneration;
    busy = true;
    error = null;
    var readBack = false;
    try {
      while (_queuedReads.isNotEmpty && _current(epoch, generation)) {
        _sendingReads.addAll(_queuedReads);
        _queuedReads.clear();
        final selected = _items
            .where((item) => _sendingReads.containsKey(item.readKey))
            .toList();
        final refs = selected
            .where((item) => !item.read)
            .map((item) => item.reference)
            .toSet()
            .toList();
        notifyListeners();
        final confirmedRefs = <String>{};
        final localRefs = <String>{};
        var staleActivity = false;
        try {
          if (refs.isNotEmpty) {
            final response = await bridge.request(
              'notificationInbox.markRead',
              accountContext: owner,
              payload: {
                'schemaVersion': 1,
                'references': refs,
                'includeResults': true,
              },
            );
            if (response.payload['schemaVersion'] == 1) {
              final results = response.payload['results'];
              if (results is List) {
                final requested = refs.toSet();
                for (final result in results) {
                  if (result
                      case {
                        'reference': final String reference,
                        'confirmed': true,
                      }
                      when requested.contains(reference)) {
                    confirmedRefs.add(reference);
                  } else if (result case {
                    'reference': final String reference,
                    'localOnly': true,
                  } when requested.contains(reference)) {
                    localRefs.add(reference);
                  }
                }
              } else if (response.payload['confirmed'] == true) {
                confirmedRefs.addAll(refs);
              }
            }
          }
        } catch (failure) {
          staleActivity =
              failure is BridgeClientException &&
              failure.code == 'notificationInbox.invalid_request' &&
              selected.any((item) => item.target == 'organization_activities');
        }
        if (!_current(epoch, generation)) return;
        final confirmedKeys = {
          for (final item in selected)
            if (item.read || confirmedRefs.contains(item.reference) ||
                localRefs.contains(item.reference))
              item.readKey,
        };
        _confirmedReads.addAll(confirmedKeys);
        readBack |= confirmedRefs.isNotEmpty || staleActivity;
        if (confirmedRefs.union(localRefs).length != refs.length && !staleActivity) {
          error = 'write';
        }
        _items = List.unmodifiable(
          _items.map(
            (item) =>
                confirmedKeys.contains(item.readKey) ? item.asRead() : item,
          ),
        );
        for (final entry in _sendingReads.entries) {
          entry.value.complete(confirmedKeys.contains(entry.key));
        }
        _sendingReads.clear();
        _updateUnread();
      }
    } finally {
      if (_current(epoch, generation)) {
        busy = false;
        notifyListeners();
        if (error != 'write' && readBack && _queuedReads.isEmpty && !busy) {
          _wakePending = false;
          unawaited(refresh(quiet: true));
        } else {
          _afterRequest();
        }
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _epoch++;
    _cancelQueuedReads();
    _timer?.cancel();
    if (session != null) {
      ActivityProtocol.of(session!).removeListener(_hideActivities);
    }
    unawaited(_events?.cancel());
    unawaited(_activity?.cancel());
    unread.dispose();
    pendingManagement.dispose();
    super.dispose();
  }
}
