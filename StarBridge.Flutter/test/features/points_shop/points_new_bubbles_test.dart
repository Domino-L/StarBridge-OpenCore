import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_presentation.dart';

/// D427: the six bubbles the server lists carry their own names in every
/// language, so the shop never shows a raw id.
void main() {
  const names = {
    'bubble.carbon': ('碳纤维', '碳纖維', 'Carbon Fiber'),
    'bubble.contour': ('等高线·黑金', '等高線·黑金', 'Contour · Black Gold'),
    'bubble.contour-jade': ('等高线·黑翡翠', '等高線·黑翡翠', 'Contour · Black Jade'),
    'bubble.contour-titanium': ('等高线·黑钛', '等高線·黑鈦', 'Contour · Black Titanium'),
    'bubble.nebula': ('星云', '星雲', 'Nebula'),
    'bubble.aurora': ('极光', '極光', 'Aurora'),
  };
  final locales = [
    AppStrings.resolve(const Locale('zh', 'CN')),
    AppStrings.resolve(
      const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
    ),
    AppStrings.resolve(const Locale('en')),
  ];

  for (final MapEntry(key: id, value: name) in names.entries) {
    test('$id is named in every language', () {
      final item = PointsCatalogItem(id: id, kind: PointsItemKind.chatBubble);
      final shown = [
        for (final strings in locales)
          PointsItemPresentation.forItem(item, strings).name,
      ];
      expect(shown, [name.$1, name.$2, name.$3]);
    });
  }

  test('retired and unlisted bubbles have no shop presentation', () {
    for (final id in [
      'bubble.cockpit',
      'bubble.starchart',
      'bubble.blueprint',
      'bubble.ceramic',
      'bubble.carbon-fine',
    ]) {
      expect(pointsItemPresentations.containsKey(id), isFalse, reason: id);
    }
  });
}
