import 'marketplace_port.dart';
import 'marketplace_row_changes.dart';

/// Listing UI contract; SCM request translation belongs to the Host.
abstract interface class MarketplaceListingsPort {
  Future<MarketRow> read();
  Future<void> write(String operation, MarketRow input);
}

/// Independent reads exposed by the listings page on the authenticated bridge.
enum ListingReadSection { listings, profile, timeZones, items, locations }

abstract interface class MarketplaceListingSections {
  int get generation;
  Future<MarketRow> readSection(ListingReadSection section);
}

abstract interface class MarketplaceListingResults {
  Future<MarketRow> writeResult(String operation, MarketRow input);

  /// Returns null only when a targeted read establishes the order is absent.
  Future<MarketRow?> readOrder(String id);
  Future<MarketRow> readFirstPage();
}

abstract interface class MarketplaceListingLookup {
  /// One SCM search page (20 rows); [page] starts at 1.
  Future<List<MarketRow>> searchItems(
    String query, {
    int category = 0,
    int page = 1,
  });
  Future<List<MarketRow>> categories();
  Future<MarketRow> nextPage(int page);
}

Future<MarketRow> marketReadFirstListingPage(MarketplaceListingsPort source) {
  return source is MarketplaceListingResults
      ? (source as MarketplaceListingResults).readFirstPage()
      : source is MarketplaceListingLookup
      ? (source as MarketplaceListingLookup).nextPage(1)
      : source.read();
}

Future<(MarketRow?, bool)> marketReadKnownListing(
  MarketplaceListingsPort source,
  String id, {
  required bool Function() disposed,
  MarketRow? first,
  required bool ownVisibility,
}) async {
  MarketRow? detail;
  if (source is MarketplaceListingResults) {
    try {
      detail = await (source as MarketplaceListingResults).readOrder(id);
      if (detail == null) return (null, true);
    } on Object {
      if (!ownVisibility) rethrow;
    }
    if (disposed() || !ownVisibility || detail?['visible'] is bool) {
      return (detail, false);
    }
  }
  final seen = <Object?>{};
  for (var page = 1; page <= 10 && !disposed(); page++) {
    final data = page == 1
        ? first ?? await marketReadFirstListingPage(source)
        : source is MarketplaceListingLookup
        ? await (source as MarketplaceListingLookup).nextPage(page)
        : null;
    if (data == null || disposed()) break;
    final rows = marketRows(data['rows']);
    for (final row in rows) {
      if (row['id']?.toString() == id) {
        return ({...?detail, ...marketPresentFields(row)}, false);
      }
      if (row['id'] != null) seen.add(row['id']);
    }
    final total = marketNumber(data['total']);
    if (total != null && seen.length >= total) {
      return (detail, false);
    }
    if (rows.isEmpty) break;
  }
  return (detail, false);
}
