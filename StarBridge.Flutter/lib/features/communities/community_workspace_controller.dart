import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../shared/remote_image_disk_cache.dart';
import '../common/organization_activity_frost.dart';
import 'communities_module.dart';
import 'community_workspace_port.dart';
import 'community_avatar_cache.dart';
import 'community_announcements_controller.dart';
import 'community_announcements_port.dart';
import 'community_chat_controller.dart';
import 'community_chat_port.dart';
import 'community_chat_attention.dart';
import 'community_ship_statistics.dart';
import 'community_ships_controller.dart';
import 'community_ships_port.dart';
import 'community_workspace_portraits.dart';
import 'community_workspace_visibility.dart';

final class CommunityWorkspaceController extends ChangeNotifier {
  CommunityWorkspaceController(
    this.port,
    this._targetRef, {
    DateTime Function()? now,
    this.readWorkspace,
    this.attention,
    this.activityImageCache,
  }) : _now = now ?? DateTime.now {
    _subscription = port.invalidations.listen((_) => invalidate());
    attention?.addListener(_attentionChanged);
    avatars.watchWithdrawals(_portraitWithdrawn);
    avatars.onDenied = _portraitDenied;
    avatars.onPortrait = (ref, bytes) {
      if (_pendingImages.contains(ref)) return;
      if (_portraits.adopt(workspace, ref, bytes, _images)) notifyListeners();
    };
  }
  final CommunityChatAttention? attention;
  final RemoteImageDiskCache? activityImageCache;
  int get chatUnreadCount =>
      attention?.count(targetRef) ?? _chat?.unreadCount ?? 0;

  /// The newest messages already read for this community, oldest first.
  List<CommunityChatMessage> get chatRecent {
    final recent = attention?.recent(targetRef) ?? const [];
    if (recent.isNotEmpty) return recent;
    final local = _chat?.messages.toList() ?? const [];
    return local.length <= CommunityChatAttention.recentLimit
        ? local
        : local.sublist(local.length - CommunityChatAttention.recentLimit);
  }

  /// The whole shared fleet for the rail's ships tile, read once per page
  /// visit with the existing statistics read (user request 2026-10-29). The
  /// ships page holds the newer answer, and starts from this one.
  CommunityShipStatistics? get shipSummary =>
      _ships?.statistics ?? _shipSummary;
  CommunityShipStatistics? _shipSummary;
  bool shipSummaryFailed = false;
  Future<void>? _shipSummaryRead;
  int _shipSummaryEpoch = 0;
  void loadShipSummary(String culture) {
    final source = port;
    if (_closed ||
        _shipSummaryRead != null ||
        shipSummary != null ||
        shipSummaryFailed ||
        source is! CommunityShipsPort ||
        !(source as CommunityShipsPort).shipsAvailable) {
      return;
    }
    final epoch = ++_shipSummaryEpoch;
    final target = targetRef;
    void current() {
      if (_closed || epoch != _shipSummaryEpoch || target != targetRef) {
        throw StateError('Stale ship summary');
      }
    }

    _shipSummaryRead = () async {
      try {
        final result = await readCommunityShipStatistics(
          source as CommunityShipsPort,
          target,
          culture,
          checkCurrent: current,
        );
        current();
        _shipSummary = result;
        ships?.holdStatistics(result, culture);
        shipSummaryFailed = false;
      } catch (_) {
        if (_closed || epoch != _shipSummaryEpoch) return;
        shipSummaryFailed = true;
      } finally {
        if (epoch == _shipSummaryEpoch) _shipSummaryRead = null;
      }
      if (!_closed) notifyListeners();
    }();
  }

  void _attentionChanged() {
    if (!_closed) notifyListeners();
  }

  void _chatChanged() {
    final current = _chat;
    if (_closed || current == null) return;
    attention?.observe(current);
    // The panel starts reads while mounting. Only publish unread changes, not
    // its loading/draft notifications back into the building parent.
    if (attention == null && _lastChatUnread != current.unreadCount) {
      _lastChatUnread = current.unreadCount;
      scheduleMicrotask(() {
        if (!_closed && identical(_chat, current)) notifyListeners();
      });
    }
  }

  int _lastChatUnread = 0;
  bool get hasLocalDelivery => _chat?.hasLocalDelivery ?? false;
  final CommunityWorkspacePort port;
  final Future<CommunityWorkspace> Function(String, String, int, bool)?
  readWorkspace;
  final DateTime Function() _now;
  DateTime? _lastSuccessfulRead;
  String _targetRef;
  String get targetRef => _targetRef;
  String? _nextTargetRef;
  bool get renewingReference => _nextTargetRef != null;
  late final avatars = CommunityAvatarCache(now: _now);
  late final _portraits = CommunityWorkspacePortraits(port, avatars);
  void _portraitWithdrawn(String memberRef) {
    if (_closed || _portraits.isOwn(memberRef)) return;
    _images.remove(memberRef);
    notifyListeners();
  }

  /// A refusal ends the page whoever asked. A retired reference in another
  /// list only asks the roster again: that answer decides.
  void _portraitDenied(String code, Object? group) {
    if (_closed || workspace == null) return;
    if (code != 'refreshRequired') return _revoke(code);
    if (!busy && group != this) unawaited(refreshFromActivity());
  }

  void _revoke(String code) {
    _epoch++;
    avatars.clear();
    _clear();
    error = code;
    busy = false;
    notifyListeners();
  }

  final _views = <Object>{}; // Pages showing this workspace now.
  void setViewVisible(Object view, bool visible) {
    visible ? _views.add(view) : _views.remove(view);
    if (_closed) return;
    _recovery.hidden = _views.isEmpty;
    avatars.pausePortraits(this, _views.isEmpty);
  }

  final _preparedSections = <String>{};
  String? _preparationTarget;
  bool _preparingSection = false;
  bool get needsSectionPreparation =>
      !_closed &&
      workspace != null &&
      error == null &&
      (_preparationTarget != targetRef || _preparedSections.length < 3);

  /// One bounded, low-priority read at a time. The visible view calls this only
  /// while foreground; foreground page entry never waits for this queue.
  Future<void> prepareNextSection(String culture) async {
    if (!needsSectionPreparation ||
        renewingReference ||
        busy ||
        selectedSection == 'manage' ||
        _preparingSection ||
        _pendingImages.isNotEmpty ||
        _chat?.loading == true ||
        _chat?.sending == true ||
        _announcements?.loading == true ||
        _announcements?.saving == true ||
        _ships?.busy == true ||
        _ships?.refreshing == true) {
      return;
    }
    if (_preparationTarget != targetRef) {
      _preparationTarget = targetRef;
      _preparedSections.clear();
    }
    final section = [
      'announcements',
      'chat',
      'ships',
    ].firstWhere((section) => !_preparedSections.contains(section));
    // A failed speculative read is not a retry loop.
    _preparedSections.add(section);
    _preparingSection = true;
    try {
      switch (section) {
        case 'announcements':
          await announcements?.enter();
        case 'chat':
          await chat?.enter();
        case 'ships':
          final current = ships;
          if (current != null && current.page == null && !current.invalidated) {
            await current.load(selection: CommunityShipQuery(culture: culture));
          }
      }
    } finally {
      _preparingSection = false;
    }
  }

  CommunityChatController? _chat;
  CommunityShipsController? _ships;
  CommunityChatController? get chat {
    final source = port;
    if (_closed ||
        workspace == null ||
        source is! CommunityChatPort ||
        !(source as CommunityChatPort).chatAvailable) {
      return null;
    }
    if (_chat != null && _chat!.targetRef != targetRef) {
      final previous = _chat!;
      previous.removeListener(_chatChanged);
      _chat = null;
      scheduleMicrotask(previous.dispose);
    }
    return _chat ??= (CommunityChatController(
      source as CommunityChatPort,
      targetRef,
      now: _now,
      localEcho: true,
    )..addListener(_chatChanged));
  }

  CommunityShipsController? get ships {
    final source = port;
    if (_closed ||
        workspace == null ||
        source is! CommunityShipsPort ||
        !(source as CommunityShipsPort).shipsAvailable) {
      return null;
    }
    if (_ships != null && _ships!.targetRef != targetRef) {
      final previous = _ships!;
      _ships = null;
      scheduleMicrotask(previous.dispose);
    }
    return _ships ??= CommunityShipsController(
      source as CommunityShipsPort,
      targetRef,
      mediaPort: port,
      avatars: avatars,
      now: _now,
    );
  }

  CommunityAnnouncementsController? _announcements;
  CommunityAnnouncementsController? get announcements {
    final source = port;
    if (_closed ||
        workspace == null ||
        source is! CommunityAnnouncementsPort ||
        !(source as CommunityAnnouncementsPort).announcementsAvailable) {
      return null;
    }
    if (_announcements?.targetRef != targetRef) _clearAnnouncements();
    return _announcements ??= CommunityAnnouncementsController(
      source as CommunityAnnouncementsPort,
      targetRef,
      now: _now,
    );
  }

  void _clearAnnouncements() {
    final previous = _announcements;
    _announcements = null;
    if (previous != null) scheduleMicrotask(previous.dispose);
  }

  late final StreamSubscription<void> _subscription;
  CommunityWorkspace? workspace;
  List<CommunityWorkspaceMember> displayMembers = const [];
  String memberFilter = 'all';
  void setMemberFilter(String value) {
    if (_closed ||
        !const {'all', 'online', 'inGame'}.contains(value) ||
        memberFilter == value) {
      return;
    }
    memberFilter = value;
    notifyListeners();
  }

  bool _deferMemberOrder = false;

  void setMemberListHovered(bool hovered) {
    if (_closed || _deferMemberOrder == hovered) return;
    _deferMemberOrder = hovered;
    if (!hovered && workspace != null) {
      displayMembers = workspace!.members;
      notifyListeners();
    }
  }

  final Map<String, Uint8List> _images = {};
  // Same-organization reference renewal re-reads the decorations; the last
  // bytes stay on screen until the new read settles, so the banner, logo and
  // background never blank out for a frame (build112 feedback).
  final Map<String, Uint8List> _staleDecorations = {};
  static const _decorations = {'logo', 'banner', 'background'};
  final Set<String> _pendingImages = {}, _failedImages = {};
  int _downloadableEpoch = 0;
  bool _downloadablePaused = false;
  bool _downloadableReferencesStale = false;

  /// Preserve the mixed avatar pipeline and its physical worker quota. Only
  /// downloaded organization decorations belong to this maintenance boundary.
  void setImageMaintenancePaused(bool paused) {
    if (_closed || paused == _downloadablePaused) return;
    _downloadablePaused = paused;
    _downloadableEpoch++;
    _downloadableReferencesStale = true;
    _staleDecorations.clear();
    for (final key in const ['logo', 'banner', 'background']) {
      _images.remove(key);
      _pendingImages.remove(key);
      _failedImages.remove(key);
    }
    mediaFailed = _failedImages.isNotEmpty;
    _deferredMedia = true;
    notifyListeners();
  }

  Uint8List? image(String key) =>
      _images[key] ?? _staleDecorations[key] ?? _portraits.held(key);
  bool imageLoading(String key) =>
      _pendingImages.contains(key) && _portraits.held(key) == null;
  bool imageFailed(String key) => _failedImages.contains(key);
  String query = '';
  String selectedSection = 'members';
  String? error;
  bool busy = false, mediaFailed = false;
  bool _silentRead = false;
  bool _mediaRequestedByView = false;
  bool _deferredMedia = false;
  Future<void>? _mediaRead;
  int? _mediaReadEpoch;
  bool get showProgress => busy && !_silentRead;
  // Existing admitted read identity, exposed only for wait presentation.
  int? get readEpoch => busy ? _epoch : null;
  int _epoch = 0, _mediaEpoch = 0;
  bool _closed = false;
  bool _activityPending = false;

  bool get _transientReadError =>
      error == 'unavailable' || error == 'readTransient';
  late final _recovery = CommunityReadRecovery(
    () => !_closed && !busy && _transientReadError,
    () => unawaited(load(silent: true)),
  );

  Future<void> refreshFromActivity() async {
    if (_closed || error == 'identityUnavailable' || error == 'notAllowed') {
      return;
    }
    if (busy) {
      _activityPending = true;
      return;
    }
    _activityPending = false;
    await load(silent: true);
  }

  /// 0.7.4 TODO 83: fires whenever the workspace drops its member data, so
  /// profile pages opened from it withdraw their content.
  late final Stream<void> memberDataRevocations = _revocations.stream;
  final _revocations = StreamController<void>.broadcast();

  void _clear() {
    if (!_revocations.isClosed) _revocations.add(null);
    _shipSummaryEpoch++;
    _shipSummaryRead = null;
    _shipSummary = null;
    shipSummaryFailed = false;
    _activityPending = false;
    _preparedSections.clear();
    _preparationTarget = null;
    selectedSection = 'members';
    _clearAnnouncements();
    final previousChat = _chat, previousShips = _ships;
    previousChat?.removeListener(_chatChanged);
    _chat = null;
    _ships = null;
    if (previousChat != null) scheduleMicrotask(previousChat.dispose);
    if (previousShips != null) scheduleMicrotask(previousShips.dispose);
    _deferredMedia = false;
    _lastSuccessfulRead = null;
    _mediaEpoch++;
    workspace = null;
    displayMembers = const [];
    _deferMemberOrder = false;
    _images.clear();
    _staleDecorations.clear();
    _portraits.clear();
    _pendingImages.clear();
    _failedImages.clear();
    mediaFailed = false;
  }

  /// A containing workflow may also invalidate its organization context.
  void invalidate() {
    if (_closed) return;
    _nextTargetRef = null;
    query = '';
    _revoke('identityUnavailable');
  }

  bool _current(int epoch) => !_closed && epoch == _epoch;
  bool _mediaCurrent(int epoch) => !_closed && epoch == _mediaEpoch;
  void _checkMedia(int epoch) {
    if (!_mediaCurrent(epoch)) {
      throw const CommunityFailure('identityUnavailable');
    }
  }

  /// The view may call this only for a confirmed stable organization identity
  /// on the same account-scoped port. Keep the last picture read-only while
  /// revalidating; never transfer permissions or pending reads to the new ref.
  Future<void> renewReference(String next, {bool silent = false}) {
    if (_closed) return Future.value();
    _nextTargetRef = next;
    _mediaEpoch++;
    _pendingImages.clear();
    avatars.retainCompleted();
    return load(silent: silent);
  }

  /// A route return is not a manual refresh. Reuse a recent successful read;
  /// otherwise keep the picture while revalidating it without a loading bar.
  Future<void> enter(String target) async {
    if (_closed) return;
    _mediaRequestedByView = true;
    if (target != (_nextTargetRef ?? targetRef)) {
      await renewReference(target, silent: workspace != null);
      return;
    }
    if (busy) return;
    if (_downloadableReferencesStale && !_downloadablePaused) {
      await load(silent: workspace != null);
      return;
    }
    final age = _lastSuccessfulRead == null
        ? null
        : _now().difference(_lastSuccessfulRead!);
    if (workspace != null &&
        error == null &&
        age != null &&
        !age.isNegative &&
        age < const Duration(seconds: 10)) {
      if (_deferredMedia) {
        _deferredMedia = false;
        await _loadImages(workspace!, _mediaEpoch, const {});
      }
      return;
    }
    await load(silent: workspace != null);
  }

  Future<void> prefetch() async {
    if (_closed || busy || workspace != null) return;
    await load(silent: true, prepareMediaOnly: true);
  }

  bool get needsMediaPreparation =>
      !_closed &&
      !_downloadablePaused &&
      !_downloadableReferencesStale &&
      _deferredMedia &&
      workspace != null &&
      error == null;

  Future<void> prepareRemainingMedia() async {
    if (!needsMediaPreparation || busy || _pendingImages.isNotEmpty) return;
    _deferredMedia = false;
    avatars.pausePortraits(this, false);
    await _loadImages(workspace!, _mediaEpoch, const {});
  }

  Future<void> load({
    bool silent = false,
    String? search,
    int? offset,
    Set<String> refreshImages = const {},
    bool prepareMediaOnly = false,
  }) async {
    if (_closed) return;
    _recovery.cancel();
    if (prepareMediaOnly) avatars.pausePortraits(this, false);
    final epoch = ++_epoch;
    final downloadableEpoch = _downloadableEpoch;
    _lastSuccessfulRead = null;
    final requestedTarget = _nextTargetRef ?? targetRef;
    final renewing = renewingReference;
    final page = offset ?? (search != null ? 0 : workspace?.offset ?? 0);
    query = (search ?? query).trim();
    // Keep the mounted page and its account-scoped media during metadata reads.
    // Authorization failures below still clear all private data immediately.
    // Media belongs to the displayed snapshot. A metadata read does not replace
    // that snapshot yet, so its in-flight images must continue to settle.
    error = null;
    _silentRead = silent && workspace != null;
    busy = true;
    notifyListeners();
    try {
      final result =
          await (readWorkspace?.call(
                requestedTarget,
                query,
                page,
                prepareMediaOnly,
              ) ??
              port.readWorkspace(requestedTarget, query, page));
      if (!_current(epoch)) return;
      final previousVersions = {
        for (final member in workspace?.members ?? <CommunityWorkspaceMember>[])
          member.memberRef: member.avatarVersion,
      };
      final retryImages = {
        ...refreshImages,
        // A background refresh keeps the wait after a failed portrait.
        if (!silent) ..._failedImages,
        if (renewing) ...[
          ..._decorations,
          for (final member in result.members)
            if (member.avatarVersion == null) member.memberRef,
        ],
      };
      final changedImages = {
        for (final member in result.members)
          if (previousVersions.containsKey(member.memberRef) &&
              previousVersions[member.memberRef] != member.avatarVersion)
            member.memberRef,
      };
      final samePage =
          workspace?.query == result.query &&
          workspace?.offset == result.offset;
      if (_deferMemberOrder && samePage) {
        // Keep hit targets steady like WPF, but always use the newest rows.
        // Removed members disappear immediately; never match by display name.
        final remaining = {
          for (final member in result.members) member.memberRef: member,
        };
        displayMembers = List.unmodifiable([
          for (final old in displayMembers)
            if (remaining.containsKey(old.memberRef))
              remaining.remove(old.memberRef)!,
          ...remaining.values,
        ]);
      } else {
        displayMembers = result.members;
      }
      final previous = workspace;
      _targetRef = requestedTarget;
      _nextTargetRef = null;
      workspace = result;
      if (downloadableEpoch == _downloadableEpoch && !_downloadablePaused) {
        _downloadableReferencesStale = false;
      }
      _lastSuccessfulRead = _now();
      final keys = communityImageKeys(port, result);
      _staleDecorations.removeWhere((key, _) => !keys.contains(key));
      if (renewing) {
        for (final key in _decorations) {
          final bytes = _images[key];
          if (bytes != null && keys.contains(key)) {
            _staleDecorations[key] = bytes;
          }
        }
      }
      _images.removeWhere(
        (key, _) =>
            !keys.contains(key) ||
            retryImages.contains(key) ||
            changedImages.contains(key),
      );
      _portraits.accept(previous, result, _images);
      _failedImages.clear();
      mediaFailed = false;
      final mediaEpoch = ++_mediaEpoch;
      _pendingImages.clear();
      _deferredMedia = prepareMediaOnly && !_mediaRequestedByView;
      _recovery.succeeded();
      busy = false;
      // A refresh that worked earns the ship summary one more read.
      shipSummaryFailed = false;
      notifyListeners();
      await _loadImages(result, mediaEpoch, retryImages);
    } catch (e) {
      if (!_current(epoch)) return;
      error = e is CommunityFailure ? e.code : 'unavailable';
      // A failed reference renewal never keeps the old reference's data;
      // only a transient failure of the same reference retains rows
      // (0.7.4 #68 build109 fix).
      if (renewing || !_transientReadError) {
        _epoch++;
        avatars.clear();
        _clear();
      }
      busy = false;
      avatars.expireUnconfirmed();
      notifyListeners();
      _recovery.schedule();
    } finally {
      if (_current(epoch) && !busy && _activityPending) {
        _activityPending = false;
        unawaited(refreshFromActivity());
      }
    }
  }

  Future<void> _loadImages(
    CommunityWorkspace result,
    int epoch,
    Set<String> retryImages,
  ) async {
    // Entering while warmup is reading images shares that work, then requests
    // only the remainder. New snapshots may progress within the same physical
    // budget, shared by portraits and uncached decorations in avatars.
    final pending = _mediaRead;
    if (pending != null && _mediaReadEpoch == epoch) {
      await pending;
      if (!_mediaCurrent(epoch)) return;
      return _loadImages(result, epoch, retryImages);
    }
    if (!_mediaCurrent(epoch)) return;
    late final Future<void> reading;
    reading = _readImages(result, epoch, retryImages).whenComplete(() {
      if (identical(_mediaRead, reading)) {
        _mediaRead = null;
        _mediaReadEpoch = null;
      }
    });
    _mediaReadEpoch = epoch;
    _mediaRead = reading;
    await reading;
  }

  Future<void> _readImages(
    CommunityWorkspace result,
    int epoch,
    Set<String> retryImages,
  ) async {
    final downloadableEpoch = _downloadableEpoch;
    final requests = [
      for (final request in communityImageRequests(
        port,
        result,
        preparing: _deferredMedia,
      ))
        if (!_images.containsKey(request.$1) &&
            !_failedImages.contains(request.$1) &&
            (request.$3 != null ||
                (!_downloadablePaused && !_downloadableReferencesStale)))
          request,
    ];
    _pendingImages.addAll(requests.map((request) => request.$1));
    Future<Uint8List?> portrait(String memberRef) => avatars.member(
      port,
      targetRef,
      result.members.firstWhere((member) => member.memberRef == memberRef),
      retry: retryImages.contains(memberRef),
      group: this,
    );
    // Ask for the page's portraits together, so they travel as one batch.
    final batched = <String, Future<Uint8List?>>{
      if (avatars.readsBatches(port))
        for (final ref in requests.map((request) => request.$3).nonNulls)
          ref: portrait(ref)..ignore(),
    };
    // Three workers prevent one slow portrait blocking the entire member page.
    // Avatar reads also share a workspace-wide concurrency limit across tabs.
    Future<void> read((String, String, String?) request) async {
      final (key, kind, memberRef) = request;
      final decoration = memberRef == null;
      bool currentDecoration() =>
          !decoration ||
          (!_downloadablePaused && downloadableEpoch == _downloadableEpoch);
      _checkMedia(epoch);
      if (!currentDecoration() || _images.containsKey(key)) return;
      try {
        final image = memberRef != null
            ? await (batched[key] ?? portrait(memberRef))
            : await avatars.readUncachedMedia(
                () => assembleCommunityMedia(
                  (offset, version) => port.readMedia(
                    targetRef,
                    kind,
                    memberRef: memberRef,
                    offset: offset,
                    version: version,
                  ),
                  kind,
                  memberRef: memberRef,
                  checkCurrent: () {
                    _checkMedia(epoch);
                    if (!currentDecoration()) {
                      throw const CommunityFailure('mediaRetired');
                    }
                  },
                ),
              );
        _checkMedia(epoch);
        if (decoration) _staleDecorations.remove(key);
        if (currentDecoration() && image != null) {
          _images[key] = image;
          if (key == 'background' || key == 'banner') {
            unawaited(
              prepareOrganizationActivityFrost(image, activityImageCache),
            );
          }
        }
      } catch (e) {
        _checkMedia(epoch);
        // A real authorization withdrawal still applies after an image purge.
        // A retired missing/reference or recoverable error cannot clear data.
        if (!currentDecoration() &&
            !(e is CommunityFailure &&
                const {'notAllowed', 'identityUnavailable'}.contains(e.code))) {
          return;
        }
        if (e is CommunityFailure &&
            const {
              'notAllowed',
              'identityUnavailable',
              'refreshRequired',
            }.contains(e.code)) {
          rethrow;
        }
        mediaFailed = true;
        _failedImages.add(key);
        _staleDecorations.remove(key);
      } finally {
        if (_mediaCurrent(epoch)) _pendingImages.remove(key);
      }
      notifyListeners();
    }

    void revokeMedia(Object e) {
      final code = e is CommunityFailure ? e.code : 'unavailable';
      if (_mediaCurrent(epoch)) _revoke(code);
    }

    // A batched portrait waits without a slot; other reads share three workers.
    final single = requests.where((r) => !batched.containsKey(r.$1)).iterator;
    Future<void> worker(Iterator<(String, String, String?)> work) async {
      try {
        while (work.moveNext()) {
          await read(work.current);
        }
      } catch (e) {
        // Revoke immediately, but retain the physical batch until peers exit.
        revokeMedia(e);
        rethrow;
      }
    }

    try {
      await Future.wait([
        for (final request in requests)
          if (batched.containsKey(request.$1)) worker([request].iterator),
        for (var i = 0; i < 3; i++) worker(single),
      ], eagerError: false);
    } catch (e) {
      revokeMedia(e);
    }
  }

  @override
  void dispose() {
    attention?.removeListener(_attentionChanged);
    _recovery.cancel();
    _closed = true;
    avatars.dispose();
    _epoch++;
    _clear();
    unawaited(_revocations.close());
    unawaited(_subscription.cancel());
    // The directory owns the shared port; disposing a workspace must not close it.
    super.dispose();
  }
}
