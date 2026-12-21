import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/local_records/journal/view/journal_parts.dart';

void main() {
  test('the banner follows the window instead of a fixed height', () {
    expect(journalBannerHeight(800, 600), 200);
    expect(journalBannerHeight(1313, 800), closeTo(288, .5));
    expect(journalBannerHeight(1920, 1080), closeTo(388.8, .5));
    expect(journalBannerHeight(2560, 1440), 400);
    // A short wide window keeps room for the month below it.
    expect(journalBannerHeight(1920, 700), closeTo(252, .5));
  });
}
