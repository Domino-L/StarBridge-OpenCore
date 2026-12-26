import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/icons/points_sparkle_mark.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_flow.dart';
import 'package:starbridge_flutter/features/points_shop/points_chat_bubbles.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_band_card.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_controller.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_models.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_page.dart';

import '../../support/decoration_clearance.dart';
import '../friends/social_layout_test.dart' show size, loadFonts;
import 'points_chat_bubbles_test.dart' show bubbleShopApp, bubbleTestHost;
import 'points_shop_capacity_fixture.dart';
import 'points_shop_fake_port.dart';
import 'points_shop_layout_fixture.dart';

void main() {
  setUpAll(loadFonts);
  final items = layoutItems
      .where((item) => item.kind == PointsItemKind.chatBubble)
      .toList();
  testWidgets('sparkles clear the label and bubble in all locales', (t) async {
    final host = bubbleTestHost();
    addTearDown(host.close);
    final clock = ChatBubbleFlowClock(enabled: false);
    for (final (locale, label) in const [
      (Locale('zh', 'CN'), '动态'),
      (Locale('zh', 'TW'), '動態'),
      (Locale('en', 'US'), 'Animated'),
    ]) {
      await t.pumpWidget(
        bubbleShopApp(
          host,
          Builder(
            builder: (context) => Localizations.override(
              context: context,
              locale: locale,
              child: ChatBubbleFlowScope(
                clock: clock,
                child: Center(
                  child: SizedBox(
                    width: 220,
                    child: PointsShopBandCard(
                      item: items.firstWhere((it) => it.id == 'bubble.sky'),
                      name: 'Sky',
                      state: const PointsCardState(
                        PointsCardStatus.unavailable,
                      ),
                      onOpen: (_) {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final mark = find.byType(PointsSparkleMark);
      expect(
        find.descendant(of: mark, matching: find.byType(ExcludeSemantics)),
        findsOneWidget,
      );
      expect(
        t.widget<PointsSparkleMark>(mark).color,
        t.widget<Text>(find.text(label)).style!.color,
      );
      expectInlineDecorationClearance(
        container: t.getRect(find.byType(PointsShopBandCard)),
        label: t.getRect(find.text(label)),
        mark: t.getRect(mark),
        preview: t.getRect(find.byType(PointsChatBubblePreview)),
      );
    }
  });

  testWidgets(
    'bubble playback follows visibility, lifecycle and reduced motion',
    (t) async {
      size(t, const Size(800, 600));
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final host = bubbleTestHost();
      addTearDown(host.close);
      final scroller = ScrollController();
      addTearDown(scroller.dispose);
      final clock = ChatBubbleFlowClock();
      Future<void> render(bool reduce, {bool still = false}) async {
        await t.pumpWidget(
          bubbleShopApp(
            host,
            MediaQuery(
              data: MediaQueryData(disableAnimations: reduce),
              child: ChatBubbleFlowScope(
                clock: clock,
                child: SingleChildScrollView(
                  controller: scroller,
                  child: Column(
                    children: [
                      SizedBox(
                        width: 240,
                        child: PointsShopBandCard(
                          item: items.firstWhere(
                            (it) =>
                                it.id ==
                                (still ? 'bubble.carbon' : 'bubble.nightshade'),
                          ),
                          name: '预览',
                          state: const PointsCardState(
                            PointsCardStatus.unavailable,
                          ),
                          onOpen: (_) {},
                        ),
                      ),
                      const SizedBox(height: 1600),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await t.pump(const Duration(seconds: 1));
        await t.pump();
      }

      await render(true);
      final mark = find.byType(PointsSparkleMark);
      expect(mark, findsOneWidget);
      final labels = t.getSemantics(find.text('动态')).label.split('\n');
      expect(labels.where((line) => line == '动态'), hasLength(1));
      expect(t.binding.transientCallbackCount, 0);
      await render(false);
      expect(t.binding.transientCallbackCount, 1);
      expect(mark, findsOneWidget);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      try {
        await t.pump();
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        expect(t.binding.transientCallbackCount, 0);
      } finally {
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      }
      await t.pump();
      await t.pump();
      expect(t.binding.transientCallbackCount, 1);
      scroller.jumpTo(900);
      await t.pump();
      await t.pump();
      expect(t.binding.transientCallbackCount, 0);
      scroller.jumpTo(0);
      await t.pump();
      await t.pump();
      expect(t.binding.transientCallbackCount, 1);
      await render(true);
      expect(t.binding.transientCallbackCount, 0);
      expect(mark, findsOneWidget);
      await render(false, still: true);
      expect(find.text('静态'), findsOneWidget);
      expect(mark, findsNothing);
      expect(t.binding.transientCallbackCount, 0);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'all six animated skins change pixels and all four static cards stay still',
    (t) async {
      const width = 1920;
      size(t, const Size(1920, 1080));
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final host = bubbleTestHost();
      addTearDown(host.close);
      final key = GlobalKey();
      final port = FakePointsShopPort()
        ..catalogRead = PointsReadOk(
          PointsCatalog(quality: const {}, milestones: const {}, items: items),
        )
        ..ownedRead = const PointsReadOk([]);
      final shop = CapacityShop(port)..lastTab = PointsItemKind.chatBubble.name;
      addTearDown(shop.dispose);
      await t.pumpWidget(
        RepaintBoundary(
          key: key,
          child: bubbleShopApp(
            host,
            ChatBubbleFlowScope(
              clock: ChatBubbleFlowClock(),
              child: PointsShopPage(controller: shop, onUse: (_, _, _) {}),
            ),
          ),
        ),
      );
      for (var i = 0; i < 8; i++) {
        await t.pump();
      }
      expect(find.text('动态'), findsNWidgets(6));
      expect(find.text('静态'), findsNWidgets(4));
      final frames = <Uint8List>[];
      Future<void> frame() async {
        await t.runAsync(() async {
          final image =
              await (key.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage();
          try {
            frames.add((await image.toByteData())!.buffer.asUint8List());
          } finally {
            image.dispose();
          }
        });
        expect(t.takeException(), isNull);
      }

      // Nightfall's first burst occupies 1625–1775 ms of the five-second cycle.
      await t.pump(const Duration(milliseconds: 1200));
      await frame();
      await t.pump(const Duration(milliseconds: 500));
      await frame();
      // Verdict's seam light runs from 2000–2500 ms, so sample its midpoint.
      await t.pump(const Duration(milliseconds: 550));
      await frame();
      for (final item in items) {
        final rect = t.getRect(shopKey('card-${item.id}')).deflate(2);
        var changed = 0;
        for (int y = rect.top.ceil(); y < rect.bottom.floor(); y++) {
          for (int x = rect.left.ceil(); x < rect.right.floor(); x++) {
            final pixel = (y * width + x) * 4;
            for (int c = 0; c < 3; c++) {
              final channel = pixel + c;
              if (frames[0][channel] != frames[1][channel] ||
                  frames[1][channel] != frames[2][channel]) {
                changed++;
                break;
              }
            }
          }
        }

        expect(
          changed,
          item.motion == 'animated' ? greaterThan(0) : equals(0),
          reason: item.id,
        );
      }
      expect(t.binding.transientCallbackCount, greaterThan(0));
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      try {
        expect(t.binding.transientCallbackCount, 0);
      } finally {
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      }
      await t.pumpWidget(const SizedBox.shrink());
    },
  );
}
