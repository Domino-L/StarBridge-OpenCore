import 'dart:math' as math;

const favoriteShowcaseSlotItemId = 'slot.favorite-showcase';

const achievementShowcaseSlotItemId = 'slot.achievement-showcase';
const shipPackPrefix = 'wallpapers.ship.';

typedef PointsDiscountCondition = ({
  String kind,
  List<String> ids,
  int rate,
  bool met,
});

/// Citizen points wire shapes, read from HK `/app-api/starbridge/v1/points`
/// (V35 + D198 head 117b76c). Prices and rules always come from the server.
enum PointsItemKind {
  visor,
  celebration,
  small,
  slot,
  background,
  chatBubble,
  unknown,
}

PointsItemKind pointsItemKindOf(String wire) => switch (wire) {
  'visor_appearance' => PointsItemKind.visor,
  'celebration_appearance' => PointsItemKind.celebration,
  'small_item' => PointsItemKind.small,
  'wallpaper_set' => PointsItemKind.background,
  'showcase_slot' => PointsItemKind.slot,
  'chat_bubble' => PointsItemKind.chatBubble,
  _ => PointsItemKind.unknown,
};

final class PointsPriceStep {
  const PointsPriceStep(this.from, this.to, this.price);
  final int from, to, price;
}

final class PointsCatalogItem {
  const PointsCatalogItem({
    required this.id,
    required this.kind,
    this.price,
    this.regularPrice,
    this.pricePeriod,
    this.motion,
    this.discountEndsAt,
    this.discountLabelKey,
    this.isDefault = false,
    this.free,
    this.max,
    this.priceSteps = const [],
    this.wallpapers = const [],
    this.discountCondition,
    this.owned,
  });

  final String id;
  final PointsItemKind kind;
  final List<String> wallpapers;
  final PointsDiscountCondition? discountCondition;
  final bool? owned;
  final int? price, regularPrice;
  final String? pricePeriod, motion;

  bool get hasNegativePrice => (price ?? 0) < 0 || (regularPrice ?? 0) < 0;

  bool get isBundleOffer => pricePeriod == 'bundle';

  final DateTime? discountEndsAt;
  final String? discountLabelKey;

  bool get isDiscounted {
    final current = price;
    final regular = regularPrice;
    return !isSlot &&
        priceSteps.isEmpty &&
        current != null &&
        current >= 0 &&
        regular != null &&
        regular > current;
  }

  int? get discountPercent {
    if (!isDiscounted) return null;
    final regular = BigInt.from(regularPrice!);
    final savings = BigInt.from(regularPrice! - price!);
    // Round the exact percentage so half points always round up.
    return math.max(
      1,
      ((savings * BigInt.from(100) + (regular >> 1)) ~/ regular).toInt(),
    );
  }

  final bool isDefault;
  final int? free, max;
  final List<PointsPriceStep> priceSteps;

  bool get isSlot => kind == PointsItemKind.slot;

  /// Price of the slot after [total] (free + bought), or null at the cap.
  int? priceAfter(int total) {
    final next = total + 1;
    if (max != null && next > max!) return null;
    for (final step in priceSteps) {
      if (step.from <= next && next <= step.to) return step.price;
    }
    return null;
  }
}

/// D198 rule 2: draw quality sets the base, fortune sets a multiplier range.
/// Only present when the catalog view carries it (not yet in 117b76c).
final class PointsDrawRule {
  const PointsDrawRule({
    required this.rule,
    required this.base,
    required this.multipliers,
    required this.draw7Bonus,
    this.highlight = const [],
  });
  final int rule;
  final Map<String, int> base;
  final Map<String, (double, double)> multipliers;
  final int draw7Bonus;
  final List<String> highlight;

  /// Base points for a draw quality; an unknown quality uses the smallest
  /// base (HK handoff 66a6fcf fallback, same on the server).
  int baseFor(String quality) =>
      base[quality] ??
      (base.isEmpty ? 0 : base.values.reduce((a, b) => a < b ? a : b));

  /// Multiplier range for a fortune; an unknown fortune is ×1.0.
  (double, double) rangeFor(String fortune) =>
      multipliers[fortune] ?? (1.0, 1.0);

  /// Gold display only for known fortunes listed in `highlight`.
  bool highlights(String fortune) =>
      multipliers.containsKey(fortune) && highlight.contains(fortune);
}

final class PointsCatalog {
  const PointsCatalog({
    required this.quality,
    required this.milestones,
    required this.items,
    this.draw,
    this.bundles = const {},
    this.bundleDiscount,
  });
  final Map<String, int> quality;
  final Map<String, int> milestones;
  final List<PointsCatalogItem> items;
  final PointsDrawRule? draw;
  final Map<String, List<String>> bundles;
  final int? bundleDiscount;

  String? bundleFor(String itemId) => bundles.entries
      .where((entry) => entry.value.contains(itemId))
      .firstOrNull
      ?.key;
}

final class PointsOwnedItem {
  const PointsOwnedItem({
    required this.itemId,
    required this.source,
    this.quantity = 1,
    this.total,
  }) : legacyQualification = false;

  const PointsOwnedItem.legacy(this.itemId)
    : source = 'scm',
      quantity = 1,
      total = null,
      legacyQualification = true;
  final String itemId, source;
  final int quantity;
  final bool legacyQualification;

  /// Slots only: free + bought.
  final int? total;
}

final class PointsEntry {
  const PointsEntry({
    required this.entryId,
    required this.kind,
    required this.sourceKey,
    required this.delta,
    required this.balanceAfter,
    required this.createdAt,
    this.itemId,
  });
  final int entryId;
  final String kind, sourceKey;

  /// Redeem rows only (HK 4dfa65f): the redeemed catalog id.
  final String? itemId;
  final int delta, balanceAfter;
  final DateTime createdAt;
}

final class PointsEntriesPage {
  const PointsEntriesPage(this.entries, this.nextBefore);
  final List<PointsEntry> entries;
  final int? nextBefore;
}

final class PointsSummary {
  const PointsSummary({
    required this.balance,
    required this.earnedTotal,
    required this.spentTotal,
    this.backfillPending = false,
    this.scmBackfillPending = false,
  });
  final int balance, earnedTotal, spentTotal;

  /// Whether ownership backfill is pending. Unknown until a known state is read.
  final bool? backfillPending;
  final bool scmBackfillPending;

  bool get showBackfillNotice => backfillPending == true || scmBackfillPending;
}

/// One read: 404 means the points service is not live yet; anything else
/// that fails (offline, timeout, 5xx) is [PointsUnreachable], never "absent".
sealed class PointsRead<T> {
  const PointsRead();
}

final class PointsReadOk<T> extends PointsRead<T> {
  const PointsReadOk(this.value);
  final T value;
}

final class PointsNotLive<T> extends PointsRead<T> {
  const PointsNotLive();
}

final class PointsSignedOut<T> extends PointsRead<T> {
  const PointsSignedOut();
}

final class PointsUnreachable<T> extends PointsRead<T> {
  const PointsUnreachable();
}

/// HK 409 codes for `POST /points/redemptions`.
enum PointsRedeemCode {
  insufficient,
  priceChanged,
  alreadyOwned,
  giftUnavailable,
  limitReached,
  backfillPending,
}

PointsRedeemCode? pointsRedeemCodeOf(String wire) => switch (wire) {
  'insufficient' => PointsRedeemCode.insufficient,
  'price_changed' => PointsRedeemCode.priceChanged,
  'already_owned' => PointsRedeemCode.alreadyOwned,
  'gift_unavailable' => PointsRedeemCode.giftUnavailable,
  'limit_reached' => PointsRedeemCode.limitReached,
  'backfill_pending' => PointsRedeemCode.backfillPending,
  _ => null,
};

sealed class PointsRedeemOutcome {
  const PointsRedeemOutcome();
}

final class PointsRedeemed extends PointsRedeemOutcome {
  const PointsRedeemed({
    required this.price,
    required this.balance,
    this.redemptionId,
  });
  final int price, balance;
  final int? redemptionId;
}

final class PointsRedeemRejected extends PointsRedeemOutcome {
  const PointsRedeemRejected(this.code);
  final PointsRedeemCode code;
}

/// Offline, timeout or 5xx: nothing is known to be charged; retry with the
/// same request id so the server only honours the first attempt.
final class PointsRedeemUnreachable extends PointsRedeemOutcome {
  const PointsRedeemUnreachable({this.retryable = true, this.notLive = false});
  final bool retryable;

  /// An explicit not-live reply disables the shelf until a successful read.
  final bool notLive;
}

abstract interface class PointsShopPort {
  bool get canRedeem;
  Future<PointsRead<PointsSummary>> summary();
  Future<PointsRead<PointsCatalog>> catalog();
  Future<PointsRead<List<PointsOwnedItem>>> owned();
  Future<PointsRead<PointsEntriesPage>> entries({int? before, int limit = 50});
  Future<PointsRedeemOutcome> redeem({
    required String requestId,
    required String itemId,
    required int expectedPrice,
  });
}

/// RFC 4122 v4 id for one redemption attempt (reused on retry).
String newPointsRequestId([math.Random? random]) {
  final r = random ?? math.Random.secure();
  final bytes = List<int>.generate(16, (_) => r.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
