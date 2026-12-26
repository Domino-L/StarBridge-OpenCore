import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../app/localization/app_strings.dart';
import '../overlay_settings/overlay_workspace_appearance_table.dart';
import 'points_shop_models.dart';
import 'points_balance.dart';
import 'points_shop_presentation.dart';
import 'points_shop_tab_store.dart';

enum PointsShopPhase { loading, ready, notLive, signedOut, unreachable }

enum PointsCardStatus {
  redeemable,
  short,
  owned,
  ownedByDefault,
  atLimit,
  retryLater,
  unavailable,
  busy,
}

/// What one shelf card shows. [price] is the next price (slots: next slot).
final class PointsCardState {
  const PointsCardState(
    this.status, {
    this.price,
    this.missing,
    this.total,
    this.notLive = false,
  });
  final bool notLive;
  final PointsCardStatus status;
  final int? price, missing, total;

  bool showsDiscount(PointsCatalogItem item) =>
      item.isDiscounted &&
      status != PointsCardStatus.owned &&
      status != PointsCardStatus.ownedByDefault;
}

/// Eligibility keys from the authenticated SCM account map to shop items.
final legacyPointsItems = Map<String, String>.unmodifiable({
  for (final entry in overlayAppearanceTable) ?entry.entitlement: entry.itemId,
});

/// Owns the shop reads and redemption requests.
class PointsShopController extends ChangeNotifier {
  PointsShopController(this._port, {PointsShopTabStore? tabStore})
    : tabs = PointsShopTabMemory(tabStore);

  final PointsShopPort _port;
  bool _disposed = false;
  int _scope = 0;
  int _refresh = 0;
  int _ownedRead = 0;
  int _appliedOwnedRead = 0;
  bool _ownedReadable = false;

  PointsShopPhase phase = PointsShopPhase.loading;

  /// True when the last refresh failed but earlier data is still shown.
  bool stale = false;
  PointsSummary? summary;
  PointsCatalog? catalog;
  List<PointsOwnedItem> owned = const [];
  List<PointsEntry> entries = const [];
  int? _nextBefore;
  bool loadingMore = false;

  /// The shop's last tab, kept across starts by the Host (D415 "记住").
  final PointsShopTabMemory tabs;

  /// null for 全部, `mine`, `discount`, or a [PointsItemKind] name.
  String? get lastTab => tabs.tab;
  set lastTab(String? value) => tabs.tab = value;
  final _pendingRequests = <String, String>{};
  final _justRedeemed = <String>{};
  final _retryLater = <String>{};
  String? busyItem;
  int? _busyPrice;

  int get accountRevision => _scope;

  /// Not gated on a loaded shelf: profile entries redeem without one.
  bool get canRedeem =>
      _port.canRedeem &&
      phase != PointsShopPhase.notLive &&
      phase != PointsShopPhase.signedOut &&
      !_balanceUnavailable;

  PointsBalanceSource? _balanceSource;
  ValueListenable<PointsBalanceState>? get _balance => _balanceSource?.state;
  bool get _balanceUnavailable =>
      _balance?.value is PointsBalanceHidden ||
      _balance?.value is PointsBalanceSignedOut;

  /// Follow the same balance signal as shop entry points, including while
  /// a confirmation dialog is open. Preserve the loaded shelf on notLive.
  void bindBalance(PointsBalanceSource? balance) {
    if (identical(_balanceSource, balance)) return;
    _balance?.removeListener(_balanceChanged);
    _balanceSource = balance;
    _balance?.addListener(_balanceChanged);
    _applyBalance();
  }

  void _balanceChanged() {
    final state = _balance?.value;
    if (state is PointsBalanceHidden ||
        state is PointsBalanceSignedOut ||
        state is PointsBalanceKnown && !state.stale) {
      ++_refresh;
    }
    _applyBalance();
    // The balance source re-reads a failed catalog before it recovers, so the
    // loaded shelf stays; refreshing here could loop against a stale port.
    if (state is PointsBalanceKnown && !state.stale && summary == null) {
      unawaited(refresh());
    }
    notifyListeners();
  }

  void _applyBalance() {
    final state = _balance?.value;
    if (state is PointsBalanceHidden) phase = PointsShopPhase.notLive;
    if (state is PointsBalanceSignedOut) phase = PointsShopPhase.signedOut;
    if (state is PointsBalanceKnown && !state.stale && summary != null) {
      final current = summary!;
      summary = PointsSummary(
        balance: state.balance,
        earnedTotal: current.earnedTotal,
        spentTotal: current.spentTotal,
        backfillPending: current.backfillPending,
        scmBackfillPending: current.scmBackfillPending,
      );
      phase = PointsShopPhase.ready;
    }
  }

  void redemptionCapabilityChanged() => notifyListeners();

  void _reportNotLive({bool sticky = false, bool catalog = false}) {
    if (_balanceSource case final PointsServiceStatusReporter source) {
      source.reportNotLive(sticky: sticky, catalog: catalog);
    } else {
      // Standalone controllers without an app balance still render the failure.
      phase = PointsShopPhase.notLive;
    }
  }

  bool get hasMoreEntries => _nextBefore != null;

  /// Free + bought for a slot item; null while owned has not been read.
  /// A read without a record for [itemId] means only the catalog's free
  /// count (0 for showcases when the catalog is not loaded yet).
  int? slotTotal(String itemId) {
    if (!_ownedReadable) return null;
    final record = _ownedRecord(itemId);
    if (itemId == achievementShowcaseSlotItemId) {
      final slot = catalog?.items
          .where((e) => e.id == itemId && e.isSlot)
          .firstOrNull;
      if (slot == null && record == null) return null;
      return (record?.total ?? (slot?.free ?? 1) + (record?.quantity ?? 0))
          .clamp(1, (slot?.max ?? 5).clamp(1, 5));
    }
    if (record != null) return record.total ?? record.quantity;
    for (final item in catalog?.items ?? const <PointsCatalogItem>[]) {
      if (item.id == itemId) return item.free ?? 0;
    }
    return 0;
  }

  Future<int?> readMilestone(String id) async =>
      (await readCatalog())?.milestones[id];

  Future<PointsCatalog?> readCatalog() async {
    if (_disposed) return null;
    if (catalog case final cached?) return cached;
    final scope = _scope;
    final result = await _port.catalog();
    if (_disposed || scope != _scope) return null;
    return switch (result) {
      PointsReadOk(:final value) => catalog ?? value,
      _ => null,
    };
  }

  Future<void> refreshOwned({bool includeSlotCatalog = false}) async {
    if (_disposed) return;
    final scope = _scope;
    final revision = ++_ownedRead;
    final pending = _port.owned();
    // Profile editing may precede the first visit to the shop.
    if (includeSlotCatalog && catalog == null) {
      final result = await _port.catalog();
      if (result case PointsReadOk<PointsCatalog>(:final value)
          when !_disposed && scope == _scope && revision == _ownedRead) {
        catalog ??= value;
      }
    }
    final read = await pending;
    if (_disposed || scope != _scope) return;
    if (_applyOwnedRead(read, revision)) notifyListeners();
  }

  bool _applyOwnedRead(PointsRead<List<PointsOwnedItem>> read, int revision) {
    if (revision <= _appliedOwnedRead) return false;
    _appliedOwnedRead = revision;
    if (read case PointsReadOk(:final value)) {
      owned = value;
      _ownedReadable = true;
      return true;
    }
    // Offline or a timeout keeps the last known totals; not live or signed
    // out forgets them.
    if (read is PointsUnreachable) return false;
    final changed = _ownedReadable;
    _ownedReadable = false;
    return changed;
  }

  Future<void> refresh() async {
    if (_disposed) return;
    final scope = _scope;
    final refresh = ++_refresh;
    final ownedRead = ++_ownedRead;
    unawaited(tabs.restore());
    final results = await Future.wait([
      _port.summary(),
      _port.catalog(),
      _port.owned(),
      _port.entries(limit: 20),
    ]);
    if (_disposed || scope != _scope || refresh != _refresh) return;
    final read = results.first as PointsRead<PointsSummary>;
    switch (read) {
      case PointsNotLive():
        _reportNotLive();
        stale = false;
      case PointsSignedOut():
        _clear(PointsShopPhase.signedOut);
      case PointsUnreachable():
        stale = summary != null;
        if (summary == null) phase = PointsShopPhase.unreachable;
      case PointsReadOk(:final value):
        if (results[1] is PointsNotLive) {
          _reportNotLive(catalog: true);
          stale = false;
          break;
        }
        if (value.backfillPending == false) {
          _retryLater.clear();
        }
        summary = value;
        stale = results.skip(1).any((result) => result is! PointsReadOk);
        phase = PointsShopPhase.ready;
        if (results[1] case PointsReadOk<PointsCatalog>(:final value)) {
          catalog = value;
          _justRedeemed.clear();
        }
        _applyOwnedRead(
          results[2] as PointsRead<List<PointsOwnedItem>>,
          ownedRead,
        );
        if (results[3] case PointsReadOk<PointsEntriesPage>(:final value)) {
          entries = value.entries;
          _nextBefore = value.nextBefore;
        }
    }
    if (_balanceUnavailable) _applyBalance();
    notifyListeners();
  }

  Future<void> loadMoreEntries() async {
    final scope = _scope;
    final refresh = _refresh;
    final before = _nextBefore;
    if (before == null || loadingMore) return;
    loadingMore = true;
    notifyListeners();
    final read = await _port.entries(before: before);
    if (_disposed || scope != _scope) return;
    loadingMore = false;
    if (read case PointsReadOk(:final value) when refresh == _refresh) {
      entries = [...entries, ...value.entries];
      _nextBefore = value.nextBefore;
    }
    notifyListeners();
  }

  /// Filtering and cards must use the same localized display name.
  PointsItemPresentation lookFor(PointsCatalogItem item, AppStrings strings) =>
      PointsItemPresentation.forItem(item, strings);

  /// Items grouped by shelf; ids without a client presentation are hidden.
  /// Default items are owned by everyone and are not for sale, so they stay
  /// out of the shop (tabs, counts, hero and the discount section all read
  /// from here). [owns] still reports them as owned.
  Map<PointsItemKind, List<PointsCatalogItem>> get shelves {
    final groups = {
      for (final kind in pointsShelfOrder) kind: <PointsCatalogItem>[],
    };
    for (final item in catalog?.items ?? const <PointsCatalogItem>[]) {
      if (item.isDefault) continue;
      if (pointsRetiredItems.contains(item.id)) continue;
      if (item.kind != PointsItemKind.chatBubble &&
          !pointsItemPresentations.containsKey(item.id)) {
        continue;
      }
      groups[item.kind]?.add(item);
    }
    groups[PointsItemKind.chatBubble]!.sort((a, b) {
      final setA = catalog?.bundleFor(a.id);
      final setB = catalog?.bundleFor(b.id);
      if (setA != setB) {
        if (setA == null) return 1;
        if (setB == null) return -1;
        return setA.compareTo(setB);
      }
      return a.id.compareTo(b.id);
    });
    return groups;
  }

  PointsOwnedItem? _ownedRecord(String id) {
    for (final item in owned) {
      if (!item.legacyQualification && item.itemId == id) return item;
    }
    return null;
  }

  bool owns(PointsCatalogItem item) {
    if (item.isDefault) return true;
    if (item.kind == PointsItemKind.background && item.owned != null) {
      return item.owned! || _justRedeemed.contains(item.id);
    }
    if (owned.any(
      (record) =>
          record.legacyQualification &&
          legacyPointsItems[record.itemId] == item.id,
    )) {
      return true;
    }
    return _ownedRecord(item.id) != null;
  }

  PointsCardStatus _purchaseStatus(int balance, int price) => !canRedeem
      ? PointsCardStatus.unavailable
      : balance >= price
      ? PointsCardStatus.redeemable
      : PointsCardStatus.short;

  PointsCardState stateFor(PointsCatalogItem item) {
    if (phase == PointsShopPhase.notLive || _balanceUnavailable) {
      return PointsCardState(
        PointsCardStatus.unavailable,
        price: item.price,
        notLive: true,
      );
    }
    if (item.hasNegativePrice) {
      return const PointsCardState(PointsCardStatus.unavailable);
    }
    final balance = summary?.balance ?? 0;
    if (busyItem == item.id) {
      return PointsCardState(PointsCardStatus.busy, price: _busyPrice);
    }
    if (item.isSlot) {
      final record = _ownedRecord(item.id);
      final total = record?.total ?? (item.free ?? 0) + (record?.quantity ?? 0);
      final next = item.priceAfter(total);
      if (next == null) {
        return PointsCardState(PointsCardStatus.atLimit, total: total);
      }
      if (next < 0) {
        return PointsCardState(PointsCardStatus.unavailable, total: total);
      }
      if (_retryLater.contains(item.id)) {
        return PointsCardState(
          PointsCardStatus.retryLater,
          price: next,
          total: total,
        );
      }
      return PointsCardState(
        _purchaseStatus(balance, next),
        price: next,
        missing: next - balance,
        total: total,
      );
    }
    if (item.isDefault) {
      return const PointsCardState(PointsCardStatus.ownedByDefault);
    }
    if (owns(item)) return const PointsCardState(PointsCardStatus.owned);
    final price = item.price;
    if (_retryLater.contains(item.id) || price == null || summary == null) {
      return const PointsCardState(PointsCardStatus.retryLater);
    }
    return PointsCardState(
      _purchaseStatus(balance, price),
      price: price,
      missing: price - balance,
    );
  }

  /// Sends one redemption. The request id is kept until the server gives a
  /// definite answer, so a retry after a dropped connection cannot charge
  /// twice.
  Future<PointsRedeemOutcome> redeem(PointsCatalogItem item, int price) async {
    if (_disposed ||
        !canRedeem ||
        busyItem != null ||
        item.hasNegativePrice ||
        price < 0) {
      return const PointsRedeemUnreachable(retryable: false);
    }
    final scope = _scope;
    final requestId = _pendingRequests.putIfAbsent(item.id, newPointsRequestId);
    busyItem = item.id;
    _busyPrice = price;
    notifyListeners();
    var outcome = await _port.redeem(
      requestId: requestId,
      itemId: item.id,
      expectedPrice: price,
    );
    if (_disposed || scope != _scope) return const PointsRedeemUnreachable();
    if (outcome is PointsRedeemUnreachable &&
        !outcome.notLive &&
        outcome.retryable &&
        canRedeem) {
      // One quiet retry with the same id.
      outcome = await _port.redeem(
        requestId: requestId,
        itemId: item.id,
        expectedPrice: price,
      );
    }
    if (_disposed || scope != _scope) return const PointsRedeemUnreachable();
    busyItem = null;
    switch (outcome) {
      case PointsRedeemed(:final balance, :final price):
        ++_refresh;
        _appliedOwnedRead = _ownedRead;
        if (item.kind == PointsItemKind.background) _justRedeemed.add(item.id);
        if (!item.isSlot) {
          owned = [
            ...owned.where((record) => record.itemId != item.id),
            PointsOwnedItem(itemId: item.id, source: 'redeem'),
          ];
        }
        _pendingRequests.remove(item.id);
        final current = summary;
        if (current != null) {
          summary = PointsSummary(
            balance: balance,
            earnedTotal: current.earnedTotal,
            spentTotal: current.spentTotal + price,
            backfillPending: current.backfillPending,
            scmBackfillPending: current.scmBackfillPending,
          );
        }
        unawaited(refresh());
      case PointsRedeemRejected(:final code):
        _pendingRequests.remove(item.id);
        if (code == PointsRedeemCode.backfillPending) _retryLater.add(item.id);
        // Reconfirmation needs the refreshed price and balance together.
        if (code == PointsRedeemCode.priceChanged) {
          await refresh();
          if (_disposed || scope != _scope) {
            return const PointsRedeemUnreachable();
          }
        } else {
          unawaited(refresh());
        }
      case PointsRedeemUnreachable(:final notLive):
        if (notLive) {
          ++_refresh; // Do not let an older in-flight read restore the shelf.
          _reportNotLive(sticky: true);
        }
        // Keep the request id for the user's next press.
        break;
    }
    notifyListeners();
    return outcome;
  }

  void invalidateAccount() {
    if (_disposed) return;
    ++_scope;
    tabs.reset();
    _clear(PointsShopPhase.loading);
    notifyListeners();
  }

  void _clear(PointsShopPhase next) {
    phase = next;
    stale = false;
    summary = null;
    catalog = null;
    _justRedeemed.clear();
    owned = const [];
    _ownedReadable = false;
    _appliedOwnedRead = _ownedRead;
    entries = const [];
    _nextBefore = null;
    loadingMore = false;
    busyItem = null;
    _pendingRequests.clear();
    _retryLater.clear();
  }

  @override
  void dispose() {
    _disposed = true;
    _balance?.removeListener(_balanceChanged);
    super.dispose();
  }
}
