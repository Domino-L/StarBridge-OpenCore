import '../../app/runtime/automatic_update_guard.dart';
import 'marketplace_trades_controller.dart';

final class AutomaticUpdateMarketplaceTrades
    extends MarketplaceTradesController {
  AutomaticUpdateMarketplaceTrades(super.port, {super.language}) {
    _release = AutomaticUpdateGuard.instance.register(
      () => pending || writeUncertain || inspectingWrite,
      changes: this,
    );
  }

  late final void Function() _release;

  @override
  void dispose() {
    _release();
    super.dispose();
  }
}
