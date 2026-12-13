import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/shared/profile_card_header.dart';

import '../app/tray_quick_panel_test.dart' show app;

void main() {
  testWidgets('a long name uses the width a short @ID leaves free', (
    tester,
  ) async {
    const name = 'Commander Aurora Northwind Seventh';
    await tester.pumpWidget(
      app(
        const SizedBox(
          width: 300,
          child: ProfileCardHeader(name: name, handle: 'ab'),
        ),
      ),
    );
    final nameWidth = tester.getSize(find.text(name)).width;
    final handleWidth = tester.getSize(find.text('  @ab')).width;
    // 200 px for name and @ID. Before the fix the name was held to half (100)
    // even though the @ID needed far less.
    expect(nameWidth, greaterThan(120));
    expect(nameWidth + handleWidth, greaterThan(180));
  });

  testWidgets('a long @ID is capped and leaves the name room', (tester) async {
    const handle = 'averyveryverylonghandlethatkeepsgoing';
    await tester.pumpWidget(
      app(
        const SizedBox(
          width: 300,
          child: ProfileCardHeader(name: 'Nova', handle: handle),
        ),
      ),
    );
    expect(
      tester.getSize(find.text('  @$handle')).width,
      lessThanOrEqualTo(96),
    );
    expect(tester.getSize(find.text('Nova')).width, greaterThan(20));
  });
}
