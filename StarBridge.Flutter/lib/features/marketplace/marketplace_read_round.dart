import 'dart:async';
import 'marketplace_port.dart';

/// One budget shared by every read in a user-visible round. Each await races
/// the deadline, so an abandoned request cannot resume a pagination loop.
class MarketplaceReadRound {
  MarketplaceReadRound() {
    _timer = Timer(const Duration(seconds: 20), () {
      _expired = true;
      _deadline.complete();
    });
  }
  final _deadline = Completer<void>();
  late final Timer _timer;
  bool _expired = false;
  bool get expired => _expired;
  Future<T> read<T>(Future<T> Function() request) {
    if (_expired) return Future.error(const MarketplaceTradeError('marketplace.read_timeout'));
    return Future.any([
      request(),
      _deadline.future.then<T>((_) => throw const MarketplaceTradeError('marketplace.read_timeout')),
    ]);
  }
  void close() => _timer.cancel();
}
