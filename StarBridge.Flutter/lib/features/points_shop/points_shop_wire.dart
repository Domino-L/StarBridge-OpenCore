import 'points_shop_models.dart';

int? _int(Object? value) => value is int ? value : null;

PointsSummary parsePointsSummary(Map<String, Object?> fields) => PointsSummary(
  balance: _requiredPointsInt(fields, 'balance'),
  earnedTotal: _requiredPointsInt(fields, 'earnedTotal'),
  spentTotal: _requiredPointsInt(fields, 'spentTotal'),
  backfillPending: switch (fields['backfill']) {
    {'own': 'pending'} => true,
    {'own': 'done'} => false,
    _ => null,
  },
  scmBackfillPending: switch (fields['backfill']) {
    {'scm': 'pending'} => true,
    _ => false,
  },
);

List<PointsOwnedItem> parsePointsOwned(Map<String, Object?> fields) {
  final items = fields['items'];
  if (items is! List) throw const FormatException('points.owned');
  final legacy = fields['legacyEntitlements'];
  return [
    if (legacy is List)
      for (final key in legacy)
        if (key is String) PointsOwnedItem.legacy(key),
    for (final item in items)
      if (item case {'itemId': final String id, 'source': final String source})
        PointsOwnedItem(
          itemId: id,
          source: source,
          quantity: _int(item['quantity']) ?? 1,
          total: _int(item['total']),
        ),
  ];
}

PointsRedeemed parsePointsRedeemed(Map<String, Object?> fields) =>
    PointsRedeemed(
      price: _requiredPointsInt(fields, 'price'),
      balance: _requiredPointsInt(fields, 'balance'),
      redemptionId: _int(fields['redemptionId']),
    );

int _requiredPointsInt(Map<String, Object?> fields, String key) {
  final value = _int(fields[key]);
  if (value == null || value < 0) throw FormatException('points.$key');
  return value;
}

/// `GET /points/catalog` body → [PointsCatalog]. Unknown kinds and malformed
/// items are skipped, never thrown. `drawRules` is optional: field names
/// follow the achievements line's proposal (rule, base, multipliers [low,
/// high], highlight, draw7Bonus) and get rechecked against the V35 handoff.
PointsCatalog parsePointsCatalog(Map<String, Object?> json) {
  Map<String, int> ints(Object? value) => {
    if (value is Map)
      for (final entry in value.entries)
        if (entry.key is String && entry.value is num)
          entry.key as String: (entry.value as num).toInt(),
  };
  final items = <PointsCatalogItem>[];
  final ids = <String>{};
  for (final raw in json['items'] is List ? json['items'] as List : const []) {
    if (raw is! Map) continue;
    final id = raw['id'], kind = raw['kind'];
    if (id is! String || kind is! String) continue;
    final parsedKind = pointsItemKindOf(kind);
    if (parsedKind == PointsItemKind.unknown || !ids.add(id)) continue;
    items.add(
      PointsCatalogItem(
        id: id,
        kind: parsedKind,
        price: _int(raw['price']),
        wallpapers: [
          if (raw['wallpapers'] case final List ids)
            ...ids.whereType<String>().where((id) => id.isNotEmpty),
        ],
        owned: raw['owned'] is bool ? raw['owned'] as bool : null,
        discountCondition: switch (raw['discountCondition']) {
          {
            'kind': final String kind,
            'ids': final List ids,
            'rate': final int rate,
            'met': final bool met,
          }
              when rate > 0 && rate <= 100 =>
            (
              kind: kind,
              ids: ids.whereType<String>().toList(),
              rate: rate,
              met: met,
            ),
          _ => null,
        },
        regularPrice: _int(raw['regularPrice']),
        motion: switch (raw['motion']) {
          'static' => 'static',
          'animated' => 'animated',
          _ => null,
        },
        pricePeriod: raw['pricePeriod'] is String
            ? raw['pricePeriod'] as String
            : null,
        discountEndsAt: _discountEnd(raw['discountEndsAt']),
        discountLabelKey: _discountLabelKey(raw['discountLabelKey']),
        isDefault: raw['default'] == true,
        free: _int(raw['free']),
        max: _int(raw['max']),
        priceSteps: [
          for (final step
              in raw['priceSteps'] is List
                  ? raw['priceSteps'] as List
                  : const [])
            if (step is Map &&
                step['from'] is num &&
                step['to'] is num &&
                step['price'] is num)
              PointsPriceStep(
                (step['from'] as num).toInt(),
                (step['to'] as num).toInt(),
                (step['price'] as num).toInt(),
              ),
        ],
      ),
    );
  }
  final bundles = json['bundles'];
  final discount = _int(json['bundleDiscount']);
  return PointsCatalog(
    quality: ints(json['quality']),
    milestones: ints(json['milestones']),
    items: items,
    draw: _drawRule(json['drawRules']),
    bundles: {
      if (bundles is Map)
        for (final entry in bundles.entries)
          if (entry.key is String && entry.value is List)
            entry.key as String: (entry.value as List)
                .whereType<String>()
                .toList(),
    },
    bundleDiscount: discount != null && discount > 0 ? discount : null,
  );
}

// DateTime.tryParse normalizes out-of-range components, so validate them
// before accepting a catalog timestamp.
final _zonedDateTime = RegExp(
  r'^(\d{4})-?(\d{2})-?(\d{2})[Tt ](\d{2})(?::?(\d{2}))?'
  r'(?::?(\d{2})(?:[.,]\d+)?)?(?:[Zz]|[+-]([01]\d|2[0-3])(?::?([0-5]\d))?)$',
);

DateTime? _discountEnd(Object? value) {
  if (value is! String) return null;
  final match = _zonedDateTime.firstMatch(value);
  if (match == null) return null;
  int part(int index) => int.parse(match[index] ?? '0');
  final date = DateTime.utc(part(1), part(2), part(3));
  if (date.month != part(2) ||
      date.day != part(3) ||
      part(4) > 23 ||
      part(5) > 59 ||
      part(6) > 59) {
    return null;
  }
  return DateTime.tryParse(value);
}

final _discountLabelKeyFormat = RegExp(r'^[a-z0-9._-]{1,64}$');

String? _discountLabelKey(Object? value) =>
    value is String && _discountLabelKeyFormat.hasMatch(value) ? value : null;

PointsDrawRule? _drawRule(Object? raw) {
  if (raw is! Map) return null;
  final base = raw['base'], multipliers = raw['multipliers'];
  if (base is! Map || multipliers is! Map) return null;
  final ranges = <String, (double, double)>{};
  for (final entry in multipliers.entries) {
    final value = entry.value;
    if (entry.key is! String || value is! List || value.length != 2) continue;
    if (value[0] is! num || value[1] is! num) continue;
    ranges[entry.key as String] = (
      (value[0] as num).toDouble(),
      (value[1] as num).toDouble(),
    );
  }
  return PointsDrawRule(
    rule: _int(raw['rule']) ?? 0,
    base: {
      for (final entry in base.entries)
        if (entry.key is String && entry.value is num)
          entry.key as String: (entry.value as num).toInt(),
    },
    multipliers: ranges,
    draw7Bonus: _int(raw['draw7Bonus']) ?? 0,
    highlight: [
      for (final key
          in raw['highlight'] is List ? raw['highlight'] as List : const [])
        if (key is String) key,
    ],
  );
}

/// `GET /points/entries` body → [PointsEntriesPage]. `itemId` exists only on
/// redeem rows (absent key elsewhere); malformed rows are skipped.
PointsEntriesPage parsePointsEntries(Map<String, Object?> json) {
  final rows = <PointsEntry>[];
  for (final raw
      in json['entries'] is List ? json['entries'] as List : const []) {
    if (raw is! Map) continue;
    final id = raw['entryId'], kind = raw['kind'], key = raw['sourceKey'];
    final delta = raw['delta'], after = raw['balanceAfter'];
    final at = DateTime.tryParse('${raw['createdAtUtc']}');
    if (id is! num || kind is! String || key is! String) continue;
    if (delta is! num || after is! num || at == null) continue;
    final item = raw['itemId'];
    rows.add(
      PointsEntry(
        entryId: id.toInt(),
        kind: kind,
        sourceKey: key,
        delta: delta.toInt(),
        balanceAfter: after.toInt(),
        createdAt: at,
        itemId: kind == 'redeem' && item is String ? item : null,
      ),
    );
  }
  final next = json['nextBefore'];
  return PointsEntriesPage(rows, next is num ? next.toInt() : null);
}
