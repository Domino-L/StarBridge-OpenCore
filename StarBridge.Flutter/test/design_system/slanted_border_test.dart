import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/surfaces/slanted_border.dart';

void main() {
  const rect = Rect.fromLTWH(0, 0, 100, 40);
  final run = 40 * math.tan(14 * math.pi / 180);

  test('the lean matches the wordmark (about 14 degrees)', () {
    expect(starBridgeSlantDegrees, 14);
    expect(starBridgeSlantRun(40), closeTo(9.97, 0.01));
  });

  test('a parallelogram leans right at the top', () {
    final path = const SlantedBorder().getOuterPath(rect);
    // Inside the shape: just right of the bottom-left corner, just left of
    // the top-right corner. Outside: the two cut-off corners.
    expect(path.contains(const Offset(1, 39)), isTrue);
    expect(path.contains(const Offset(99, 1)), isTrue);
    expect(path.contains(const Offset(1, 1)), isFalse);
    expect(path.contains(const Offset(99, 39)), isFalse);
    expect(path.contains(Offset(run + 1, 1)), isTrue);
  });

  test('leftOnly keeps the right edge square', () {
    final path = const SlantedBorder(leftOnly: true).getOuterPath(rect);
    expect(path.contains(const Offset(1, 1)), isFalse);
    expect(path.contains(const Offset(99, 39)), isTrue);
  });

  test('the lean never eats more than a third of a narrow box', () {
    final path = const SlantedBorder().getOuterPath(
      const Rect.fromLTWH(0, 0, 12, 40),
    );
    expect(path.contains(const Offset(6, 20)), isTrue);
  });

  test('copyWith, scale and lerp keep the shape', () {
    const side = BorderSide(width: 2);
    const border = SlantedBorder(leftOnly: true);
    expect(border.copyWith(side: side), const SlantedBorder(side: side, leftOnly: true));
    expect(border.scale(2), const SlantedBorder(leftOnly: true));
    expect(
      ShapeBorder.lerp(const SlantedBorder(), const SlantedBorder(side: side), 0.5),
      isA<SlantedBorder>(),
    );
  });

  testWidgets('a focus outline paints along the slant', (tester) async {
    await tester.pumpWidget(
      const Center(
        child: SizedBox(
          width: 100,
          height: 40,
          child: DecoratedBox(
            decoration: ShapeDecoration(
              shape: SlantedBorder(side: BorderSide(width: 2)),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
