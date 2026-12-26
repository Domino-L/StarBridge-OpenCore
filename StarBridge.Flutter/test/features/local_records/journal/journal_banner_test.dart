import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/local_records/journal/view/journal_parts.dart';

void main() {
  test('the banner is a low strip, 17% of the page width', () {
    expect(journalBannerHeight(1056), closeTo(179.5, .5));
    expect(journalBannerHeight(1696), closeTo(288.3, .5));
    expect(journalBannerHeight(2200), closeTo(374, .5));
  });

  test('the figure and the sun stay inside the strip at every page width', () {
    // The sun and the figure stay in the upper 70% of the strip, so the title
    // shade along the bottom does not wash them out.
    for (final width in <double>[600, 820, 1056, 1313, 1696, 2200, 3000]) {
      final rows = journalBannerRows(width);
      final shown = rows.last - rows.first;
      for (final row in [
        journalBannerSunRow,
        journalBannerFigureRows.first,
        journalBannerFigureRows.last,
      ]) {
        expect(row, greaterThan(rows.first), reason: 'width $width row $row');
        expect(
          row,
          lessThan(rows.first + shown * .7),
          reason: 'width $width row $row',
        );
      }
      final alignment = journalBannerAlignment(width);
      expect(alignment.y, inInclusiveRange(-1, 1));
      expect(alignment.x, 0);
    }
  });
}
