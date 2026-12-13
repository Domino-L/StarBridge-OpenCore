import 'dart:async';

import 'marketplace_port.dart';

class MarketplaceRealtimeBatch {
  MarketplaceRealtimeBatch(this.port, this.apply, {this.prepare, this.window = const Duration(milliseconds: 32)});
  final MarketplacePort port;
  final Duration window;
  final void Function(List<MarketRow>) apply;
  final MarketRow? Function(MarketRow)? prepare;
  final _pending = <MarketRow>[];
  StreamSubscription<MarketRow>? _subscription;
  Timer? _timer;
  int? _generation;

  void start() {
    final source = port;
    if (source is! MarketplaceRealtimeEvents) return;
    _subscription ??= (source as MarketplaceRealtimeEvents).realtimeChanges.listen((row) {
      final generation = port.generation;
      if (_generation != generation) {
        _timer?.cancel();
        _timer = null;
        _pending.clear();
        _generation = generation;
      }
      final entry = prepare == null ? row : prepare!(row);
      if (entry == null) return;
      _pending.add(entry);
      _timer ??= Timer(window, () {
        _timer = null;
        final batch = List<MarketRow>.of(_pending);
        _pending.clear();
        if (generation == port.generation) apply(batch);
      });
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _pending.clear();
    _generation = null;
    unawaited(_subscription?.cancel());
    _subscription = null;
  }
}

int? marketPushTime(Object? timestamp) =>
    marketNumber(timestamp)?.toInt() ??
    (timestamp is String ? DateTime.tryParse(timestamp)?.millisecondsSinceEpoch : null);
