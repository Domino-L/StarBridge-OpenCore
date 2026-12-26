import 'marketplace_port.dart';

/// Which qualities SCM accepts for an item, as the Host read it from the
/// server. An item without a rule (the SCM before 2026-12-25) takes 0 to 1000.
class ListingQualityRule {
  const ListingQualityRule({this.min = 0, this.max = 1000, this.required = false, this.values, this.fixed});

  factory ListingQualityRule.of(MarketRow item) {
    final raw = item['qualityRule'];
    if (raw is! Map) return const ListingQualityRule();
    final values = raw['values'];
    return ListingQualityRule(
      min: marketNumber(raw['min'])?.toInt() ?? 0,
      max: marketNumber(raw['max'])?.toInt() ?? 1000,
      required: raw['required'] == true,
      values: values is List ? [for (final value in values) ?marketNumber(value)?.toInt()] : null,
      fixed: marketNumber(raw['fixed'])?.toInt(),
    );
  }

  final int min, max;
  final bool required;
  final List<int>? values;
  final int? fixed;

  /// The only qualities to choose from, or null for any number in the range.
  /// A fixed quality is what a sale is; a buy order may ask for less.
  List<int>? choicesFor(String side) =>
      values ?? (fixed == null || side == 'buy' ? null : [fixed!]);
  int maxFor(String side) => side == 'buy' ? fixed ?? max : max;

  String? problem(String text, String side) {
    if (text.isEmpty) return required ? '这件物品必须填写品质' : null;
    final quality = int.tryParse(text);
    if (quality == null || quality < 0 || quality > 1000) return '品质须为 0～1000';
    final choices = choicesFor(side);
    if (choices != null) return choices.contains(quality) ? null : '请重新选择品质';
    return quality < min || quality > maxFor(side) ? '品质不在这件物品能填的范围内，请重新填写' : null;
  }
}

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

  /// The copied listing's quality when it is none of today's grades. The
  /// member chooses again; it is never sent, nor dropped without a word.
  String staleQuality = '';

  /// Shown once when the wizard opens.
  String? startNotice;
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

  ListingQualityRule get qualityRule => ListingQualityRule.of(item);

  /// What the item step has to settle before the wizard moves on.
  String? get itemProblem {
    if (manifestId != null) return null;
    if (item['id'] == null) return '请选择物品';
    if (item['tradable'] == false) return '这件物品不能挂单，请换一件';
    return staleQuality.isNotEmpty ? '请重新选择品质' : qualityRule.problem(quality, side);
  }

  /// The price step, unless the picked item still needs something.
  int get startStep => itemProblem == null ? 2 : 1;

  String? get validation {
    if (itemProblem case final problem?) return problem;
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
    if (side == 'barter' && ListingQualityRule.of(wantedItem).required) {
      return '想要的物品必须写明品质，请到 SCM 网站发布';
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
