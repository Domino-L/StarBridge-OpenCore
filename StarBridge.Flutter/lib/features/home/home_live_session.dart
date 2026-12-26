import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../party_rooms/party_rooms_module.dart';
import '../tools/mission_records_controller.dart';
import '../tools/mission_records_port.dart';
import 'home_live_data.dart';
import 'home_news.dart';
import 'home_official_status.dart';

/// Home owns only the foreground refresh lease and the display clock.
class HomeLiveSession extends StatefulWidget {
  const HomeLiveSession({
    required this.data,
    required this.rooms,
    required this.active,
    required this.shown,
    required this.scrollMetrics,
    required this.builder,
    super.key,
  });

  final HomeLiveData data;
  final PartyRoomsModule rooms;
  final bool active;

  /// On screen, even with the game or another app in front: data changes
  /// still show their result there, without clocks or reads.
  final bool shown;
  final ValueListenable<ScrollMetrics?> scrollMetrics;
  final Widget Function(
    ValueListenable<int> ticks,
    MissionRecordsController records,
    VoidCallback retryHangar,
    ValueListenable<bool> live,
    HomeStatusController? status,
    HomeNewsController? news,
  )
  builder;

  @override
  State<HomeLiveSession> createState() => _HomeLiveSessionState();
}

class _HomeLiveSessionState extends State<HomeLiveSession>
    with WidgetsBindingObserver {
  final _ticks = ValueNotifier(0);
  final _live = ValueNotifier(false);
  HomeStatusController? _status;
  HomeNewsController? _news;
  String _languageCode = 'zh';
  // Created on first use (the first build), never by dispose: a session that
  // closed before this state was built must not be asked for a port then.
  MissionRecordsPort? _recordsPort;
  MissionRecordsController? _recordsController;
  MissionRecordsController get _records =>
      _recordsController ??= MissionRecordsController(
        _recordsPort = widget.data.createMissionRecords?.call(),
        active: false,
      );
  Timer? _clock, _rooms;
  DateTime? _boundary, _attemptedBoundary;
  bool _readingHangar = false, _updateQueued = false;
  DateTime? _listingsRead, _friendsRead;
  bool _wasReadable = false;
  bool _clockVisible = false;
  HomeAccountKind? _readKind;

  /// Listings and friends are read when the shelves come into view (or the
  /// account changes while they are in view), at most once a minute; staying
  /// in view and scrolling does not read again (R1 P2-2).
  static const listingsInterval = Duration(minutes: 1);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.data.officialStatus case final port?) {
      _status = HomeStatusController(port);
    }
    if (widget.data.news case final port?) {
      _news = HomeNewsController(port);
    }
    widget.scrollMetrics.addListener(_queueUpdate);
    widget.data.accountChanges?.addListener(_queueUpdate);
    widget.data.hangar?.addListener(_syncClock);
    widget.data.rally?.addListener(_syncClock);
    _queueUpdate();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _languageCode = Localizations.localeOf(context).languageCode;
    _queueUpdate();
  }

  @override
  void didUpdateWidget(HomeLiveSession oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data != widget.data) {
      if (oldWidget.data.officialStatus != widget.data.officialStatus) {
        _status?.dispose();
        final port = widget.data.officialStatus;
        _status = port == null ? null : HomeStatusController(port);
        _queueUpdate();
      }
      if (oldWidget.data.news != widget.data.news) {
        _news?.dispose();
        final port = widget.data.news;
        _news = port == null ? null : HomeNewsController(port);
        _queueUpdate();
      }
      oldWidget.data.hangar?.removeListener(_syncClock);
      oldWidget.data.rally?.removeListener(_syncClock);
      widget.data.hangar?.addListener(_syncClock);
      widget.data.rally?.addListener(_syncClock);
      _syncClock();
    }
    if (oldWidget.active != widget.active || oldWidget.shown != widget.shown) {
      _queueUpdate();
    }
  }

  // Hidden or minimised windows draw no frames, so post-frame updates would
  // wait; lifecycle changes stop the clocks at once instead.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _updateWork();

  bool get _foreground => switch (WidgetsBinding.instance.lifecycleState) {
    null || AppLifecycleState.resumed => true,
    _ => false,
  };

  bool get _shelvesInView => (widget.scrollMetrics.value?.pixels ?? 0) > 0;

  bool get _readVisible => widget.active && _foreground && _shelvesInView;

  void _queueUpdate() {
    if (_updateQueued) return;
    _updateQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _updateQueued = false;
      if (mounted) _updateWork();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _updateWork() {
    final visible = widget.active && widget.shown && _foreground;
    _status?.setActive(visible);
    _news?.setActive(visible, languageCode: _languageCode);
    _live.value = widget.shown && _shelvesInView;
    final kind = widget.data.accountKind();
    if (kind != _readKind) {
      // A new account (or a sign-in) reads again at once (R1 P2-1).
      _readKind = kind;
      _listingsRead = _friendsRead = null;
      _wasReadable = false;
    }
    final readable = _readVisible && kind != HomeAccountKind.local;
    if (readable && !_wasReadable) {
      // Without an SCM sign-in there is nothing to read (R1 P2-1).
      if (kind != HomeAccountKind.legacy) _readListings();
      _readFriends();
    }
    _wasReadable = readable;
    if (readable) {
      if (_rooms == null) {
        unawaited(widget.rooms.refreshForHome());
        _rooms = Timer.periodic(PartyRoomsModule.homeRefreshInterval, (_) {
          if (_readVisible &&
              widget.data.accountKind() != HomeAccountKind.local) {
            unawaited(widget.rooms.refreshForHome());
          }
        });
      }
    } else {
      _rooms?.cancel();
      _rooms = null;
    }

    _recordsController?.setActive(_readVisible && widget.shown);
    if (!_readVisible) {
      _clock?.cancel();
      _clock = null;
      _clockVisible = false;
      return;
    }
    // Keep the entry/read lease independent of whether a display clock exists.
    // Scrolling empty shelves must not turn into repeated catch-up reads.
    if (_clockVisible) return;
    _clockVisible = true;
    final hangar = widget.data.hangar;
    if (hangar != null && (!hangar.fresh || hangar.readFailed)) {
      // This catch-up read covers any boundary crossed while away.
      _attemptedBoundary = _boundary ?? _attemptedBoundary;
      _boundary = null;
      unawaited(_readHangar());
    }
    _tick();
    _syncClock();
  }

  void _syncClock() {
    final hangar = widget.data.hangar;
    final snapshot = hangar?.snapshot;
    final now = snapshot?.now.add(hangar!.age);
    final hangarChanges =
        snapshot != null &&
        !hangar!.readFailed &&
        snapshot.reliable &&
        !snapshot.refreshFailed &&
        snapshot.phases.any((phase) => phase.end.isAfter(now!));
    final rally = widget.data.rally;
    final needed =
        _readVisible &&
        (_boundary != null ||
            hangarChanges ||
            rally?.current?.activeAt(rally.now()) == true);
    if (!needed) {
      _clock?.cancel();
      _clock = null;
    } else {
      _clock ??= Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    }
  }

  void _readListings() {
    final listings = widget.data.listings;
    if (listings == null || !listings.available) return;
    final now = DateTime.now();
    final last = _listingsRead;
    if (last != null && now.difference(last) < listingsInterval) return;
    _listingsRead = now;
    unawaited(listings.refresh());
  }

  void _readFriends() {
    final friends = widget.data.friends;
    if (friends == null) return;
    final now = DateTime.now();
    final last = _friendsRead;
    if (last != null && now.difference(last) < listingsInterval) return;
    _friendsRead = now;
    unawaited(friends.refresh());
  }

  void _tick() {
    if (!_readVisible) return;
    final hangar = widget.data.hangar;
    final snapshot = hangar?.snapshot;
    final boundary = _boundary;
    if (!_readingHangar &&
        snapshot != null &&
        boundary != null &&
        !snapshot.now.add(hangar!.age).isBefore(boundary)) {
      _attemptedBoundary = boundary;
      _boundary = null;
      unawaited(_readHangar());
    }
    final next = homeHangarStatus(hangar)?.deadline;
    if (next != null &&
        (_attemptedBoundary == null || next.isAfter(_attemptedBoundary!))) {
      _boundary = next;
    }
    if (snapshot != null || widget.data.rally?.current != null) _ticks.value++;
    _syncClock();
  }

  Future<void> _readHangar() async {
    final hangar = widget.data.hangar;
    if (!_readVisible || hangar == null || _readingHangar) return;
    _readingHangar = true;
    try {
      await hangar.read();
    } catch (_) {
      // The same cache publishes failure to both home cards.
    } finally {
      _readingHangar = false;
    }
  }

  @override
  void dispose() {
    _clock?.cancel();
    _rooms?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    widget.scrollMetrics.removeListener(_queueUpdate);
    widget.data.accountChanges?.removeListener(_queueUpdate);
    widget.data.hangar?.removeListener(_syncClock);
    widget.data.rally?.removeListener(_syncClock);
    _recordsController?.dispose();
    _recordsPort?.dispose();
    _ticks.dispose();
    _status?.dispose();
    _news?.dispose();
    _live.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(
    _ticks,
    _records,
    () => unawaited(_readHangar()),
    _live,
    _status,
    _news,
  );
}

/// Rebuilds on [listenable] only while [live]; changes while hidden collapse
/// into one rebuild when the shelves come back into view.
class HomeLiveBuilder extends StatefulWidget {
  const HomeLiveBuilder({
    required this.listenable,
    required this.live,
    required this.builder,
    super.key,
  });

  final Listenable listenable;
  final ValueListenable<bool>? live;
  final WidgetBuilder builder;

  @override
  State<HomeLiveBuilder> createState() => _HomeLiveBuilderState();
}

class _HomeLiveBuilderState extends State<HomeLiveBuilder> {
  bool _stale = false;

  @override
  void initState() {
    super.initState();
    widget.listenable.addListener(_changed);
    widget.live?.addListener(_liveChanged);
  }

  @override
  void didUpdateWidget(HomeLiveBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.listenable != widget.listenable) {
      oldWidget.listenable.removeListener(_changed);
      widget.listenable.addListener(_changed);
    }
    if (oldWidget.live != widget.live) {
      oldWidget.live?.removeListener(_liveChanged);
      widget.live?.addListener(_liveChanged);
    }
  }

  void _changed() {
    if (widget.live?.value == false) {
      _stale = true;
    } else {
      setState(() {});
    }
  }

  void _liveChanged() {
    if (widget.live?.value != false && _stale) {
      _stale = false;
      setState(() {});
    }
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_changed);
    widget.live?.removeListener(_liveChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _stale = false;
    return widget.builder(context);
  }
}
