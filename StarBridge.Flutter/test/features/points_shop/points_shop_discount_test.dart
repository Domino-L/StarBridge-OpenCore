import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_controller.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_presentation.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_wire.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

PointsCatalogItem _item([Map<String, Object?> overrides = const {}]) =>
    parsePointsCatalog({
      'items': [
        {
          'id': 'visor.verdict-v2',
          'kind': 'visor_appearance',
          'price': 70,
          'regularPrice': 100,
          ...overrides,
        },
      ],
    }).items.single;

void main() {
  test(
    'discount requires a lower nonnegative single price and rounds half up',
    () {
      expect(_item().discountPercent, 30);
      expect(_item({'price': 0}).discountPercent, 100);
      expect(_item({'price': 99, 'regularPrice': 1000}).discountPercent, 90);
      expect(_item({'price': 999, 'regularPrice': 1000}).discountPercent, 1);
      expect(_item({'price': 99, 'regularPrice': 200}).discountPercent, 51);
      for (final overrides in <Map<String, Object?>>[
        {'price': -1},
        {'price': 100},
        {'price': 101},
        {'price': null},
        {'regularPrice': null},
        {'kind': 'showcase_slot'},
        {
          'priceSteps': [
            {'from': 1, 'to': 1, 'price': 70},
          ],
        },
      ]) {
        expect(_item(overrides).isDiscounted, isFalse, reason: '$overrides');
      }
    },
  );

  test('owned and default-owned cards hide a catalog discount', () {
    for (final status in [
      PointsCardStatus.owned,
      PointsCardStatus.ownedByDefault,
    ]) {
      expect(PointsCardState(status).showsDiscount(_item()), isFalse);
    }
  });

  test(
    'optional discount metadata ignores invalid timestamps and malformed keys',
    () {
      expect(_item().discountLabelKey, isNull);
      expect(_item().discountEndsAt, isNull);
      expect(
        _item({'discountEndsAt': '2026-12-01T08:00:00+08:00'}).discountEndsAt,
        DateTime.utc(2026, 12, 1),
      );
      for (final value in [
        false,
        'tomorrow',
        '2026-12-01T08:00:00',
        '2026-02-30T08:00:00Z',
        '2026-12-01T08:00:00+24:00',
        '2026-12-01T24:00:00Z',
      ]) {
        final item = _item({'discountEndsAt': value});
        expect(item.discountEndsAt, isNull, reason: '$value');
        expect(item.discountPercent, 30);
      }
      for (final value in [false, '', 'discountLimited', 'a' * 65]) {
        expect(_item({'discountLabelKey': value}).discountLabelKey, isNull);
      }
      expect(
        _item({'discountLabelKey': 'discount.future'}).discountLabelKey,
        'discount.future',
      );
    },
  );

  testWidgets(
    'discount periods localize with an allowlisted override and fallback',
    (tester) async {
      const anchor = Key('discount-period-context');
      await tester.pumpWidget(
        scopedApp(const SizedBox(key: anchor), InteractionSuite.standard),
      );
      await tester.pumpAndSettle();
      final context = tester.element(find.byKey(anchor));
      for (final (period, key, label) in [
        ('testPeriod', null, '测试期限时'),
        ('limited', null, '限时折扣'),
        ('bundle', null, '套装'),
        ('future', 'discount.future', '折扣'),
        (null, null, '折扣'),
        ('testPeriod', 'discount.limited', '限时折扣'),
        ('limited', 'discount.test-period', '测试期限时'),
        ('limited', 'discount', '折扣'),
        ('testPeriod', 'discount.future', '测试期限时'),
        ('testPeriod', 'discountLimited', '测试期限时'),
      ]) {
        final item = _item({'pricePeriod': period, 'discountLabelKey': key});
        expect(item.discountPercent, 30);
        expect(pointsDiscountPeriod(context, item), label);
      }
    },
  );
}
