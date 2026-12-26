import 'marketplace_port.dart';
import 'marketplace_listing_reads.dart';
import 'marketplace_details.dart';

/// SCM search rows use itemName/sellOrderCount/qualityInfo; the wizard reads
/// name/sellCount/hasQuality. Convert once here so every picker sees real data.
MarketRow listingPickable(MarketRow row) {
  String? text(Object? value) =>
      value is String && value.trim().isNotEmpty ? value : null;
  final quality = row['qualityInfo'];
  final qualityText = quality?.toString().trim() ?? '';
  return {
    ...row,
    'name': text(row['name']) ?? text(row['itemName']) ?? text(row['itemNameEn']) ?? '',
    'sellCount': row['sellCount'] ?? row['sellOrderCount'],
    'buyCount': row['buyCount'] ?? row['buyOrderCount'],
    'hasQuality': row['hasQuality'] ??
        (qualityText.isNotEmpty && qualityText != 'null' && qualityText != '{}'),
  };
}

/// Uses the same authenticated bridge and account generation as trading.
class BridgeMarketplaceListingsPort implements MarketplaceListingsPort, MarketplaceListingLookup, MarketplaceListingResults, MarketplaceListingSections {
  BridgeMarketplaceListingsPort(this.port);
  final BridgeMarketplacePort port;
  // Items are picked here to be listed; looking things up in the hall is not narrowed.
  static const _tradable = {'scope': 'TRADABLE'};
  @override
  Future<List<MarketRow>> searchItems(String query, {int category = 0, int page = 1}) async =>
      (await port.read('search', keyword: query, category: category, page: page, options: _tradable)).rows.map(listingPickable).toList();
  @override
  Future<List<MarketRow>> categories() async => (await port.read('categories')).rows;
  @override
  Future<MarketRow> nextPage(int page) => port.listings('read', {'page': page});
  @override
  int get generation => port.generation;

  @override
  Future<MarketRow> readSection(ListingReadSection section) async {
    switch (section) {
      case ListingReadSection.listings:
        return port.listings('read');
      case ListingReadSection.profile:
        final profile = await port.tradeProfile();
        return {'limit': profile['orderLimit'], 'tradeProfile': profile};
      case ListingReadSection.timeZones:
        return {'zones': (await port.read('timezones')).rows};
      case ListingReadSection.items:
        return {'items': (await port.read('search', options: _tradable)).rows.map(listingPickable).toList()};
      case ListingReadSection.locations:
        return {'locations': (await port.read('locations')).rows};
    }
  }

  @override
  Future<MarketRow> read() async {
    final generation = port.generation;
    final data = await readSection(ListingReadSection.listings);
    // The profile only feeds the limit and trade window; its failure must not hide the listings.
    MarketRow? profile;
    try {
      profile = await readSection(ListingReadSection.profile);
    } on MarketplaceTradeError catch (e) {
      if (e.code == 'marketplace.context_changed') rethrow;
    } on FormatException {
      // Older Host without tradeProfile, or a transient read failure.
    }
    marketRememberZones(marketRows((await readSection(ListingReadSection.timeZones))['zones']));
    final items = await readSection(ListingReadSection.items);
    final locations = await readSection(ListingReadSection.locations);
    if (generation != port.generation) {
      throw const MarketplaceTradeError('marketplace.context_changed');
    }
    return {
      ...data,
      ...items,
      ...locations,
      'limit': profile?['limit'],
      'tradeProfile': profile?['tradeProfile'],
    };
  }
  @override
  Future<MarketRow> readFirstPage() => nextPage(1);

  @override
  Future<MarketRow?> readOrder(String id) async {
    final data = (await port.read('order', keyword: id)).data;
    if (data['orderNumber'] != id) {
      throw const MarketplaceTradeError('marketplace.read_failed');
    }
    final item = marketRows(data['items']).firstOrNull;
    return {
      'id': id,
      'updateTime': ?data['updateTime'],
      if (data['status'] == 0 || data['status'] == 1) 'visible': data['status'] == 1,
      if (data['creatorType'] == 0 || data['creatorType'] == 1) 'creatorType': data['creatorType'],
      if (data['displayType'] != null) 'displayType': data['displayType'],
      if (data['locationId'] != null) 'location': data['locationId'],
      if (data['itemName'] != null) 'name': data['itemName'],
      if (item?['itemId'] != null) 'itemId': item!['itemId'],
      if (data['unitPrice'] != null) 'price': data['unitPrice'],
      if (data['remainingQuantity'] != null) 'quantity': data['remainingQuantity'],
      if (data['availableQuantity'] != null) 'availableQuantity': data['availableQuantity'],
      if (data['hasOngoingTransactions'] != null) 'hasOngoingTransactions': data['hasOngoingTransactions'],
      if (data['locationName'] != null) 'locationName': data['locationName'],
      if (data['thumbnailUrl'] != null) 'image': data['thumbnailUrl'],
      if (item?['qualityData'] != null) 'qualityData': item!['qualityData'],
      if (data['wantedItems'] != null) 'wantedItems': data['wantedItems'],
    };
  }

  @override
  Future<void> write(String operation, MarketRow input) async {
    await writeResult(operation, input);
  }

  @override
  Future<MarketRow> writeResult(String operation, MarketRow input) async {
    final result = await port.listings(operation, input);
    if (result['confirmed'] != true) {
      throw const MarketplaceTradeError('marketplace.unknown');
    }
    return result;
  }
}
