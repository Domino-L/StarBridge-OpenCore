import 'package:flutter/widgets.dart';

import '../../app/routing/open_destination_intent.dart';
import 'points_balance.dart';
import 'points_intro_store.dart';
import 'points_shop_models.dart';

const pointsShopRoute = '/points-shop';

/// Secondary windows receive only availability, never the account or balance.
/// Their navigation action is checked again by the primary window.
class PointsShopAvailabilityScope extends InheritedWidget {
  const PointsShopAvailabilityScope({
    required this.available,
    required super.child,
    super.key,
  });

  final bool available;

  @override
  bool updateShouldNotify(PointsShopAvailabilityScope oldWidget) =>
      oldWidget.available != available;
}

abstract interface class PointsSlotTotals {
  Listenable get changes;
  int? totalOf(String itemId);
  void refresh();
}

/// The item the exchange shop should scroll to and highlight once it opens
/// (consumed by the shop page, then cleared).
final class PointsShopFocus extends ValueNotifier<String?> {
  PointsShopFocus() : super(null);

  /// Returns the pending id once and clears it.
  String? take() {
    final id = value;
    value = null;
    return id;
  }
}

/// App-wide citizen points context: the balance owner and the shop's focus
/// request. Mounted above the navigator by the exchange shop feature's
/// `appScopeBuilder` (host bridge package); absent until then.
class PointsScope extends InheritedWidget {
  const PointsScope({
    required this.balance,
    required this.focus,
    this.intro,
    this.slots,
    this.readMilestone,
    this.readCatalog,
    this.enabled = true,
    required super.child,
    super.key,
  });

  final PointsBalanceSource balance;
  final PointsShopFocus focus;
  final PointsIntroStore? intro;
  final PointsSlotTotals? slots;
  final Future<int?> Function(String id)? readMilestone;
  final Future<PointsCatalog?> Function()? readCatalog;
  final bool enabled;

  static PointsScope? maybeOf(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<PointsScope>();
    return scope?.enabled == true ? scope : null;
  }

  @override
  bool updateShouldNotify(PointsScope old) =>
      old.balance != balance ||
      old.focus != focus ||
      old.intro != intro ||
      old.slots != slots ||
      old.readMilestone != readMilestone ||
      old.readCatalog != readCatalog ||
      old.enabled != enabled;
}

/// True for an enabled scope with a known or unreadable balance, or the
/// primary window's availability projection in a secondary window.
/// Hidden and signed-out states are unavailable. A one-off check (for example right
/// before showing a snack bar action); to show an entry in a build method,
/// use [PointsShopAvailabilityBuilder], which follows the balance.
bool pointsShopAvailable(BuildContext context) {
  final scope = context.getInheritedWidgetOfExactType<PointsScope>();
  if (scope == null) {
    return context
            .getInheritedWidgetOfExactType<PointsShopAvailabilityScope>()
            ?.available ??
        false;
  }
  if (!scope.enabled) return false;
  final state = scope.balance.state.value;
  return state is PointsBalanceKnown || state is PointsBalanceUnreadable;
}

/// Opens the exchange shop, optionally scrolled to [focusItemId] with a
/// short highlight (no confirm dialog). Secondary windows forward the request
/// using their availability projection; the primary window checks it again.
/// Returns false when neither scope is available.
bool openPointsShop(BuildContext context, {String? focusItemId}) {
  if (!pointsShopAvailable(context)) return false;
  final scope = context.getInheritedWidgetOfExactType<PointsScope>();
  if (scope != null) scope.focus.value = focusItemId;
  Actions.maybeInvoke(context, const OpenDestinationIntent(pointsShopRoute));
  return true;
}

/// Rebuilds [builder] when the points scope or its balance state changes, so
/// entries elsewhere are available only for an enabled scope with a known
/// or unreadable balance; hidden and signed-out states are unavailable.
class PointsShopAvailabilityBuilder extends StatelessWidget {
  const PointsShopAvailabilityBuilder({required this.builder, super.key});

  final Widget Function(BuildContext context, bool available) builder;

  @override
  Widget build(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<PointsScope>();
    if (scope == null) {
      final projection = context
          .dependOnInheritedWidgetOfExactType<PointsShopAvailabilityScope>();
      return builder(context, projection?.available ?? false);
    }
    if (!scope.enabled) return builder(context, false);
    return ValueListenableBuilder<PointsBalanceState>(
      valueListenable: scope.balance.state,
      builder: (context, state, _) => builder(
        context,
        state is PointsBalanceKnown || state is PointsBalanceUnreadable,
      ),
    );
  }
}
