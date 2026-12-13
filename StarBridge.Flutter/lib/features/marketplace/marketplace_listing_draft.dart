import 'marketplace_port.dart';

class ListingDraft {
  ListingDraft({
    this.item = const {},
    this.side = 'sell',
    this.price = '',
    this.quantity = '1',
    this.days = 7,
    this.visible = true,
    this.location = '',
    this.quality = '',
    this.wanted = '',
    this.wantedQuantity = '1',
    this.offeredQuantity = '1',
    this.wantedItem = const {},
    this.manifestId,
  });
  MarketRow item, wantedItem;
  String offeredQuantity;
  String side, price, quantity, location, quality, wanted, wantedQuantity;
  int days;
  bool visible;
  Object? manifestId;
  // Accept the grouped prices shown in the prototype without accepting malformed groups.
  num? get amount {
    final text = price.trim();
    if (text.contains(',') &&
        !RegExp(r'^\d{1,3}(,\d{3})+(\.\d+)?$').hasMatch(text)) {
      return null;
    }
    final value = num.tryParse(text.replaceAll(',', ''));
    return value != null && value.isFinite ? value : null;
  }

  String? get validation {
    if (item['id'] == null && manifestId == null) return '请选择物品';
    final count = int.tryParse(quantity);
    if (count == null || count < 1 || count > 999999) return '数量须为 1～999999';
    final amount = this.amount;
    if (manifestId == null && side != 'barter') {
      if (amount == null ||
          !amount.isFinite ||
          amount <= 0 ||
          amount > 1000000000000000) {
        return '单价须为 0～10¹⁵ UEC';
      }
    }
    if (side == 'barter' &&
        ((int.tryParse(wanted) ?? 0) <= 0 || wanted == '${item['id']}')) {
      return '请选择想要的物品';
    }
    if (side == 'barter' &&
        ((int.tryParse(offeredQuantity) ?? 0) < 1 ||
            (int.tryParse(offeredQuantity) ?? 0) > 999 ||
            (int.tryParse(wantedQuantity) ?? 0) < 1 ||
            (int.tryParse(wantedQuantity) ?? 0) > 999)) {
      return '每次数量须为 1～999';
    }
    if (quality.isNotEmpty &&
        (int.tryParse(quality) == null ||
            int.parse(quality) < 0 ||
            int.parse(quality) > 1000)) {
      return '品质须为 0～1000';
    }
    if (location.trim().isEmpty) return '请选择交易地点';
    if (![0, 7, 14].contains(days)) return '请选择有效期';
    return null;
  }

  MarketRow previewRow() => {
    'name': item['name'] ?? item['itemName'],
    'itemId': item['id'],
    'categoryId': item['categoryId'],
    'image': item['thumbnailUrl'],
    'side': side,
    'price': amount,
    'quantity': int.tryParse(quantity),
    'visible': visible,
    'location': location,
    'qualityData': quality,
    'checklist': manifestId != null,
    'displayType': manifestId != null
        ? 2
        : side == 'barter'
        ? 3
        : 1,
  };

  MarketRow toInput() => {
    'itemId': item['id'],
    'side': side,
    'quantity': int.parse(quantity),
    if (manifestId == null && side != 'barter' && price.isNotEmpty)
      'price': amount,
    'expiryDays': days,
    'visible': visible,
    'location': location,
    if (quality.isNotEmpty) 'quality': quality,
    if (side == 'barter') 'offeredQuantity': int.parse(offeredQuantity),
    if (side == 'barter')
      'wanted': [
        {'itemId': int.parse(wanted), 'quantity': int.parse(wantedQuantity)},
      ],
    if (manifestId != null) 'manifestId': manifestId,
  };
}
