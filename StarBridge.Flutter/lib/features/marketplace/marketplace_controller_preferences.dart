import 'dart:async';

import 'package:flutter/foundation.dart';

import 'marketplace_port.dart';
import 'marketplace_price_format.dart' show marketPriceFormats;

/// The hall's saved preferences (favourites, history, price format, view).
/// Writes are queued so each one builds on the last answered revision.
mixin MarketplacePreferences on ChangeNotifier {
  MarketplacePort get port;
  int get contextRevision;
  @protected
  bool get isDisposed;
  Future<void> loadNewFavorite(int id);

  /// Applies the remembered view once per account (see readPreferences).
  @protected
  void restoreView(Map<Object?, Object?> raw);

  static const MarketRow _empty = {
    'revision': 0,
    'favorites': <int>[],
    'recentItems': <int>[],
    'recentSearches': <String>[],
  };
  MarketRow _preferences = _empty;
  bool preferencesFailed = false, savingPreferences = false;
  bool favoriteLimitReached = false;
  bool _viewRestored = false;
  Future<void> _preferenceQueue = Future.value();
  int? favoritePendingId;
  bool _pendingFollow = false;
  StreamSubscription<void>? _preferenceChanges;
  bool _rereadAfterSave = false;

  // The main window and the in-game menu each hold a copy: when the Host
  // says the saved one moved, reread it (a local read, no SCM traffic).
  void _listenForPreferenceChanges() {
    if (_preferenceChanges != null || isDisposed) return;
    if (port case final MarketplacePreferenceEvents events) {
      _preferenceChanges = events.preferenceChanges.listen((_) {
        if (isDisposed) return;
        // Heard while saving: reread once the save has answered (never dropped).
        if (savingPreferences) {
          _rereadAfterSave = true;
        } else {
          unawaited(readPreferences());
        }
      });
    }
  }

  @override
  void dispose() {
    unawaited(_preferenceChanges?.cancel());
    _preferenceChanges = null;
    super.dispose();
  }
  List<int> get _savedFavorites =>
      (_preferences['favorites'] as List? ?? const []).cast<int>();
  List<int> get visibleFavorites =>
      favoritePendingId != null && !_pendingFollow ? _savedFavorites : favorites;

  List<int> get favorites {
    final pending = favoritePendingId;
    if (pending == null) return _savedFavorites;
    return [
      if (_pendingFollow) pending,
      ..._savedFavorites.where((id) => id != pending),
    ];
  }
  List<String> get recentSearches =>
      (_preferences['recentSearches'] as List? ?? const []).cast<String>();
  List<int> get recentItems =>
      (_preferences['recentItems'] as List? ?? const []).cast<int>();

  /// What each favourite looked like when followed (watch tab, G3).
  List<MarketRow> get watchedSnapshots => [
    for (final row in _preferences['watched'] as List? ?? const [])
      if (row is Map) row.cast<String, Object?>(),
  ];

  /// Snapshot of an item right now, taken when it is followed.
  MarketRow currentWatchSnapshot(int id);

  @protected
  Future<void> saveWatchSnapshots(List<MarketRow> snapshots) =>
      savePreference('watched', snapshots);
  String get priceFormat {
    final value = _preferences['priceFormat'];
    return value is String && marketPriceFormats.contains(value)
        ? value
        : 'auto';
  }

  Future<void> setPriceFormat(String value) {
    if (!marketPriceFormats.contains(value) || value == priceFormat) {
      return Future.value();
    }
    return savePreference('priceFormat', value);
  }

  /// Saves one top-level preference on top of the latest answered revision.
  @protected
  Future<void> savePreference(String key, Object? value) =>
      _save(() => {..._preferences, key: value});

  Future<void> readPreferences() async {
    _listenForPreferenceChanges();
    final context = contextRevision;
    try {
      final result = await port.preferences();
      if (isDisposed || context != contextRevision) return;
      final revision = marketNumber(result['revision']) ?? 0;
      if (revision < (marketNumber(_preferences['revision']) ?? 0)) return;
      _preferences = result;
      preferencesFailed = false;
      if (!_viewRestored) {
        _viewRestored = true;
        final raw = result['view'];
        if (raw is Map) restoreView(raw);
      }
    } on Object {
      if (!isDisposed && context == contextRevision) preferencesFailed = true;
    }
    if (!isDisposed && context == contextRevision) notifyListeners();
  }

  Future<void> _save(MarketRow? Function() update) {
    final context = contextRevision;
    final next = _preferenceQueue.then((_) async {
      if (isDisposed || context != contextRevision || preferencesFailed) {
        return;
      }
      savingPreferences = true;
      notifyListeners();
      try {
        MarketRow result;
        final sent = update();
        if (sent == null) return;
        try {
          result = await port.preferences(sent);
        } on Object {
          // Another window saved first (the revision moved): reread once and
          // apply this change on top of the latest copy; a second failure is final.
          final latest = await port.preferences();
          if (isDisposed || context != contextRevision) return;
          final sentRevision = marketNumber(sent['revision']) ?? 0;
          if ((marketNumber(latest['revision']) ?? 0) <= sentRevision) rethrow;
          _preferences = latest;
          final again = update();
          result = again == null ? latest : await port.preferences(again);
        }
        if (!isDisposed && context == contextRevision) {
          _preferences = result;
          preferencesFailed = false;
        }
      } on Object {
        if (!isDisposed && context == contextRevision) preferencesFailed = true;
      } finally {
        if (!isDisposed && context == contextRevision) {
          savingPreferences = false;
          notifyListeners();
          if (_rereadAfterSave) {
            _rereadAfterSave = false;
            unawaited(readPreferences());
          }
        }
      }
    });
    _preferenceQueue = next;
    return next;
  }

  Future<void> clearHistory(bool items) => _save(
    () => {
      ..._preferences,
      items ? 'recentItems' : 'recentSearches': items ? <int>[] : <String>[],
    },
  );
  Future<void> rememberSearch(String query) => _save(
    () => {
      ..._preferences,
      'recentSearches': [
        if (query.trim().isNotEmpty) query.trim(),
        ...recentSearches.where((s) => s != query.trim()),
      ].take(20).toList(),
    },
  );
  Future<void> remember(int id, String? query) async {
    await _save(
      () => {
        ..._preferences,
        'recentItems': [
          id,
          ...recentItems.where((v) => v != id),
        ].take(20).toList(),
        'recentSearches': [
          if (query != null && query.trim().isNotEmpty) query.trim(),
          ...recentSearches.where((v) => v != query?.trim()),
        ].take(20).toList(),
      },
    );
  }

  /// Follows or unfollows. Following records what the item looks like now
  /// ([snapshot], for undo the one it had); unfollowing forgets it. An undo
  /// passes [restoreAt], the place it had, instead of putting it first.
  Future<void> toggleFavorite(int id, {MarketRow? snapshot, int? restoreAt}) async {
    if (favoritePendingId != null || preferencesFailed) return;
    final context = contextRevision;
    favoriteLimitReached = false;
    if (!favorites.contains(id) && favorites.length >= 100) {
      favoriteLimitReached = true;
      notifyListeners();
      return;
    }
    final following = !favorites.contains(id);
    final taken = following ? snapshot ?? currentWatchSnapshot(id) : null;
    favoritePendingId = id;
    _pendingFollow = following;
    notifyListeners();
    await _save(() {
      final kept = [
        for (final row in watchedSnapshots)
          if (marketNumber(row['id'])?.toInt() != id) row,
      ];
      final rest = _savedFavorites.where((value) => value != id).toList();
      // Only a conflict retry can see 100 here (another window filled the list
      // first): add nothing rather than drop an older follow, and say so.
      if (following && rest.length >= 100) {
        favoriteLimitReached = true;
        return null;
      }
      final next = !following
          ? rest
          : restoreAt == null || restoreAt < 0
          ? [id, ...rest].take(100).toList()
          : (rest..insert(restoreAt.clamp(0, rest.length), id)).take(100).toList();
      return {
        ..._preferences,
        'favorites': next,
        'watched': [
          ?taken,
          ...kept.where((row) => next.contains(marketNumber(row['id'])?.toInt())),
        ],
      };
    });
    if (isDisposed || context != contextRevision) return;
    favoritePendingId = null;
    notifyListeners();
    if (following && _savedFavorites.contains(id)) unawaited(loadNewFavorite(id));
  }

  /// A new account starts from empty preferences and restores its own view.
  @protected
  void resetPreferences() {
    _viewRestored = false;
    favoritePendingId = null;
    _preferences = _empty;
    preferencesFailed = false;
    savingPreferences = false;
    favoriteLimitReached = false;
  }
}
