import 'marketplace_details.dart' show marketRememberZones;
import 'marketplace_listing_reads.dart';
import 'marketplace_port.dart';
import 'marketplace_read_round.dart';

mixin MarketplaceListingSectionReads {
  List<MarketRow> items = [], locations = [];
  /// Whether the current item search may have another page.
  bool itemsMore = false;
  int? limit;
  String? tradeWindow, error, errorCode;
  MarketRow? tradeProfile;

  static const _listingReadError = '暂时读不到挂单，请重试';
  bool _firstPageFailed = false;
  final _readFailures = <ListingReadSection, String?>{};
  bool get showingListingReadFailure => error == _listingReadError;
  bool get canLoadLaterPages => !_firstPageFailed;
  bool get hasListingReadFailure => _readFailures.containsKey(ListingReadSection.listings);
  Map<ListingReadSection, String?> get readFailures => Map.unmodifiable(_readFailures);

  String? recordListingReadFailure(
    ListingReadSection section,
    Object failure, {
    bool laterPage = false,
  }) {
    final code = failure is MarketplaceTradeError ? failure.code : null;
    _readFailures[section] = code;
    if (section == ListingReadSection.listings) {
      if (!laterPage) _firstPageFailed = true;
      error = _listingReadError;
      errorCode = code;
    }
    return code;
  }

  void clearListingPageFailure({bool firstPage = false}) {
    if (firstPage) _firstPageFailed = false;
    _readFailures.remove(ListingReadSection.listings);
    if (showingListingReadFailure) error = errorCode = null;
  }

  Future<void> readListingSections(
    MarketplaceListingSections source,
    ListingReadSection? section, {
    required bool Function() disposed,
    required void Function(MarketRow) applyPage,
    required bool Function() acceptItems,
    required MarketplaceReadRound round,
  }) async {
    final generation = source.generation;
    for (final target in section == null ? ListingReadSection.values : [section]) {
      try {
        final result = await round.read(() => source.readSection(target));
        if (disposed() || generation != source.generation) return;
        if (target == ListingReadSection.listings) {
          applyPage(result);
        } else {
          applyListingSupport(result, acceptItems: acceptItems());
          _readFailures.remove(target);
        }
      } on Object catch (e) {
        if (disposed() || generation != source.generation) return;
        final code = recordListingReadFailure(target, e);
        if (code == 'marketplace.context_changed') return;
      }
    }
  }

  void applyListingSupport(MarketRow result, {required bool acceptItems}) {
    if (acceptItems && result.containsKey('items')) {
      items = marketRows(result['items']);
      itemsMore = items.length >= 20;
    }
    if (result.containsKey('locations')) locations = marketRows(result['locations']);
    if (result.containsKey('zones')) marketRememberZones(marketRows(result['zones']));
    if (result.containsKey('limit')) limit = result['limit'] as int?;
    if (result.containsKey('tradeWindow')) tradeWindow = result['tradeWindow'] as String?;
    if (result.containsKey('tradeProfile')) {
      final profile = result['tradeProfile'];
      tradeProfile = profile is Map ? Map<String, Object?>.from(profile) : null;
    }
  }
}
