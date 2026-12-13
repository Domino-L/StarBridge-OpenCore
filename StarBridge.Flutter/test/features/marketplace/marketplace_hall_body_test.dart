// D319 follow-up: hall pages that opt in scroll on the window's right edge
// (user 11-27: "交易记录太靠左"); every other page keeps the 24 px margin.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/design_system/scrolling/starbridge_edge_scroll.dart';
import 'package:starbridge_flutter/design_system/scrolling/starbridge_scroll_behavior.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_hall_body.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_market_page.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import 'marketplace_trades_test.dart' show TradesPort;

const _list = Key('list');
const _row = Key('row');
const _header = Key('header');

Widget _app(bool edge) => scopedApp(
  ScrollConfiguration(
    behavior: const StarBridgeScrollBehavior(),
    child: Scaffold(
      body: MarketHallBody(
        edgeScroll: edge,
        page: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: StarBridgeEdgeScroll.insetChildren([
            const SizedBox(key: _header, height: 20),
            Expanded(
              child: Builder(
                builder: (context) => ListView(
                  key: _list,
                  padding: StarBridgeEdgeScroll.padding(context),
                  children: [
                    for (var i = 0; i < 40; i++)
                      SizedBox(key: i == 0 ? _row : null, height: 40),
                  ],
                ),
              ),
            ),
          ]),
        ),
      ),
    ),
  ),
  InteractionSuite.standard,
);

void main() {
  testWidgets('edge pages scroll on the window edge, rows stay in place', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      tester.view.physicalSize = const Size(800, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(_app(true));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byKey(_list)).right, 800);
      expect(tester.getRect(find.byKey(_row)).right, 800 - 24);
      expect(tester.getRect(find.byKey(_header)).right, 800 - 24);

      await tester.pumpWidget(_app(false));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byKey(_list)).right, 800 - 24);
      expect(tester.getRect(find.byKey(_header)).right, 800 - 24);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  // The market page switches to the filters drawer at the same hall width as
  // before the margin moved: 900 px after both 24 px margins (review P1).
  for (final (width, drawer) in [(947.0, true), (948.0, false)]) {
    testWidgets('market filters drawer at hall width $width', (tester) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final c = MarketplaceController(TradesPort());
      addTearDown(c.dispose);
      await tester.pumpWidget(
        scopedApp(
          Scaffold(
            body: MarketHallBody(
              edgeScroll: true,
              page: MarketplaceMarketPage(c),
            ),
          ),
          InteractionSuite.standard,
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('market-filters-open')),
        drawer ? findsOneWidget : findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
