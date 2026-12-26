import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../platform/bridge/bridge_client_session.dart';
import '../onboarding/connection_mode_port.dart';
import 'home_feed_read.dart';

enum HomeNewsState { loading, ok, stale, unavailable, offline }

class HomeNewsItem {
  const HomeNewsItem(this.id, this.title, this.kind, this.date);

  final String id;
  final String title;
  final String kind;
  final DateTime date;
}

class HomeNews {
  const HomeNews(this.state, [this.items = const []]);

  final HomeNewsState state;
  final List<HomeNewsItem> items;

  static final _id = RegExp(r'^[a-zA-Z0-9]{1,40}$');
  static final _kind = RegExp(r'^[a-z0-9-]{1,40}$');
  static final _control = RegExp(r'[\x00-\x1f\x7f-\x9f]');

  factory HomeNews.fromWire(Map<String, dynamic> payload) {
    final state = payload['state'];
    if (state == 'offline') return const HomeNews(HomeNewsState.offline);
    final rows = payload['items'];
    if ((state != 'ok' && state != 'stale') || rows is! List) {
      return const HomeNews(HomeNewsState.unavailable);
    }
    final items = <HomeNewsItem>[];
    final seen = <String>{};
    for (final row in rows) {
      if (row case {
        'id': String id,
        'title': String title,
        'kind': String kind,
        'date': String stamp,
      }) {
        final date = DateTime.tryParse(stamp);
        if (date == null ||
            !_id.hasMatch(id) ||
            !_kind.hasMatch(kind) ||
            title.trim().isEmpty ||
            title.length > 120 ||
            _control.hasMatch(title) ||
            !seen.add(id)) {
          continue;
        }
        items.add(HomeNewsItem(id, title, kind, date));
        if (items.length == 8) break;
      }
    }
    return HomeNews(
      state == 'ok' ? HomeNewsState.ok : HomeNewsState.stale,
      List.unmodifiable(items),
    );
  }
}

abstract interface class HomeNewsPort {
  Listenable get changes;
  bool get online;
  Future<HomeNews> read(String lang);
  Future<bool> open(String id);
  Future<bool> openSource(String lang);
}

class BridgeHomeNews implements HomeNewsPort {
  BridgeHomeNews(this._session, this._mode);

  final BridgeClientSession _session;
  final ConnectionModeControl? _mode;

  @override
  late final Listenable changes = Listenable.merge([
    _session.closedChanged,
    _mode,
  ]);

  @override
  bool get online =>
      !_session.isClosed &&
      _mode?.snapshot.isOffline != true &&
      _session.hostCapabilities.contains('home.news');

  @override
  Future<HomeNews> read(String lang) async {
    if (!online) return const HomeNews(HomeNewsState.offline);
    final payload = await readHomeFeed(
      () => _session.request('home.news', payload: {'lang': lang}),
    );
    return payload == null
        ? const HomeNews(HomeNewsState.unavailable)
        : HomeNews.fromWire(payload);
  }

  @override
  Future<bool> open(String id) async {
    if (!online || !_session.hostCapabilities.contains('home.openNews')) {
      return false;
    }
    try {
      final reply = await _session.request(
        'home.openNews',
        payload: {'id': id},
      );
      return reply.payload['schemaVersion'] == 1 &&
          reply.payload['opened'] == true;
    } on Object {
      return false;
    }
  }

  @override
  Future<bool> openSource(String lang) async {
    if (!online || !_session.hostCapabilities.contains('home.openNewsSource')) {
      return false;
    }
    try {
      final reply = await _session.request(
        'home.openNewsSource',
        payload: {'lang': lang},
      );
      return reply.payload['schemaVersion'] == 1 &&
          reply.payload['opened'] == true;
    } on Object {
      return false;
    }
  }
}

class HomeNewsController extends ValueNotifier<HomeNews> {
  HomeNewsController(this.port) : super(const HomeNews(HomeNewsState.loading)) {
    port.changes.addListener(_sync);
  }

  final HomeNewsPort port;
  String _lang = 'zh';
  Timer? _next;
  bool _active = false, _running = false, _disposed = false;
  int _revision = 0;

  void setActive(bool active, {String? languageCode}) {
    final lang = switch (languageCode) {
      null => _lang,
      'en' => 'en',
      _ => 'zh',
    };
    if (_active == active && lang == _lang) return;
    _active = active;
    if (_lang != lang) {
      _lang = lang;
      _invalidate();
      value = const HomeNews(HomeNewsState.loading);
    }
    _sync();
  }

  // Late replies from a previous language or connection cannot replace a
  // newer edition or restart its timer.
  void _invalidate() {
    _revision++;
    _running = false;
    _next?.cancel();
    _next = null;
  }

  void _sync() {
    if (!_active || !port.online) {
      _invalidate();
      if (!port.online) value = const HomeNews(HomeNewsState.offline);
    } else if (_next == null && !_running) {
      unawaited(refresh());
    }
  }

  /// [quiet]: a timed read keeps what is shown until its answer arrives.
  Future<void> refresh({bool quiet = false}) async {
    if (_disposed || !_active || !port.online || _running) return;
    _next?.cancel();
    _next = null;
    _running = true;
    final revision = _revision;
    if (!quiet && value.items.isEmpty) {
      value = const HomeNews(HomeNewsState.loading);
    }
    HomeNews result;
    try {
      result = await port.read(_lang);
    } on Object {
      result = const HomeNews(HomeNewsState.unavailable);
    }
    if (_disposed || revision != _revision) return;
    _running = false;
    // News already read stays when this read did not reach the Host.
    if (result.state == HomeNewsState.unavailable && value.items.isNotEmpty) {
      result = HomeNews(HomeNewsState.stale, value.items);
    }
    _next = Timer(
      homeFeedInterval(
        const Duration(minutes: 15),
        offline: result.state == HomeNewsState.offline,
      ),
      () => refresh(quiet: true),
    );
    value = result;
  }

  @override
  void dispose() {
    _disposed = true;
    _invalidate();
    port.changes.removeListener(_sync);
    super.dispose();
  }
}
