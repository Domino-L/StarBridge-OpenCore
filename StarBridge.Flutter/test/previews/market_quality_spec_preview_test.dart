// Before and after pictures for SCM's new quality field. Reads only replies the
// Host wrote (MarketplaceQualitySpecTests, STARBRIDGE_QUALITY_PREVIEW_OUT).
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/marketplace/bridge_marketplace_listings_port.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_listing_duplicate.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_listing_errors.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_listing_publish.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_listings_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_order_detail.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_style.dart';

import '../design_system/interaction/interaction_batch3do_test.dart' show loadFonts;
import '../features/marketplace/marketplace_listing_copy_test.dart' show localized;
import '../features/marketplace/marketplace_slice4_test.dart' show ListingsFixture;
import '../features/marketplace/marketplace_test.dart' show FixturePort;

final _replies = Platform.environment['STARBRIDGE_QUALITY_PREVIEW_IN'];
final _pictures = Platform.environment['STARBRIDGE_QUALITY_PREVIEW_PICTURES'];
final _skip = _replies == null || _pictures == null;

/// The same rows with the rule before this change: every bundle warns.
MarketRow _before(MarketRow row) => {...row}..remove('bundlePriceMultiplied');

void main() {
  setUpAll(() async {
    if (_skip) return;
    WidgetsApp.debugAllowBannerOverride = false;
    await loadFonts();
    for (final (family, file) in [
      ('Segoe UI', 'segoeui.ttf'),
      ('Segoe UI Symbol', 'seguisym.ttf'),
      ('Microsoft YaHei UI', 'msyh.ttc'),
      ('Microsoft JhengHei UI', 'msjh.ttc'),
    ]) {
      await (FontLoader(family)
            ..addFont(File('C:/Windows/Fonts/$file').readAsBytes().then(ByteData.sublistView)))
          .load();
    }
  });

  MarketRow reply(String server) => Map<String, Object?>.from(
      jsonDecode(File('$_replies/$server.json').readAsStringSync()) as Map);
  MarketRow data(Object? reply) =>
      Map<String, Object?>.from((reply as Map)['data'] as Map? ?? reply);

  Future<void> picture(WidgetTester tester, String name, Size size, Locale locale, Widget child) async {
    final shadows = debugDisableShadows;
    debugDisableShadows = false;
    try {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      await tester.pumpWidget(RepaintBoundary(key: key, child: localized(child, locale)));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      // Pictures decode outside the test clock.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
      await tester.runAsync(() async {
        final image = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await Directory(_pictures!).create(recursive: true);
        await File('$_pictures/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    } finally {
      debugDisableShadows = shadows;
    }
    await tester.pumpWidget(const SizedBox.shrink());
  }

  for (final (language, locale) in [
    ('zh-CN', const Locale('zh', 'CN')),
    ('zh-TW', const Locale('zh', 'TW')),
    ('en', const Locale('en')),
  ]) {
    for (final after in [false, true]) {
      final side = after ? 'after' : 'before';
      testWidgets('crafted item $language $side', skip: _skip, (tester) async {
        // Before: the reply of today's SCM. After: the reply of the new one.
        final items = marketRows(data(reply(after ? 'new' : 'old')['search'])['rows']).map(listingPickable).toList();
        final c = MarketplaceListingsController(ListingsFixture())..items = items;
        final field = find.byType(TextFormField);
        final draft = ListingDraft(item: items.single);
        await tester.pumpWidget(localized(ListingPublishDialog(c, draft, initialStep: 1), locale));
        await tester.pumpAndSettle();
        expect(find.text('FR-76'), findsOneWidget);
        expect(field, after ? findsNothing : findsOneWidget);
        await picture(tester, '1-crafted-$language-$side', const Size(940, 720), locale,
            ListingPublishDialog(c, ListingDraft(item: items.single), initialStep: 1));
        c.dispose();
      });
      testWidgets('bundle detail $language $side', skip: _skip, (tester) async {
        final order = data(reply('new')['order']);
        final c = MarketplaceController(FixturePort());
        await picture(tester, '2-detail-$language-$side', const Size(620, 640), locale,
            Padding(padding: const EdgeInsets.all(20),
                child: MarketOrderDetail(c, after ? order : _before(order))));
        c.dispose();
      });
      testWidgets('bundle publish $language $side', skip: _skip, (tester) async {
        final manifest = marketRows(data(reply('new')['listings'])['manifests']).single;
        final c = MarketplaceListingsController(ListingsFixture())
          ..manifests = [after ? manifest : _before(manifest)];
        await picture(tester, '3-publish-$language-$side', const Size(680, 640), locale,
            ListingPublishDialog(c, ListingDraft(manifestId: manifest['id'], item: {'name': manifest['name']}), initialStep: 3));
        c.dispose();
      });
      // Before: today's reply, and any number may be typed. After: the grades SCM sends.
      testWidgets('grades $language $side', skip: _skip, (tester) async {
        final items = marketRows(data(reply(after ? 'new' : 'old')['material'])['rows']).map(listingPickable).toList();
        final c = MarketplaceListingsController(ListingsFixture())..items = items;
        await picture(tester, '5-grades-$language-$side', const Size(940, 720), locale,
            ListingPublishDialog(c, ListingDraft(item: items.single), initialStep: 1));
        c.dispose();
      });
      testWidgets('copy $language $side', skip: _skip, (tester) async {
        final replies = reply(after ? 'new' : 'old');
        final c = MarketplaceListingsController(ListingsFixture())
          ..items = marketRows(data(replies['material'])['rows']).map(listingPickable).toList();
        final draft = await duplicateListing(marketRows(data(replies['listings'])['rows']).single, null);
        expect((draft.quality, draft.staleQuality), after ? ('', '922') : ('922', ''));
        await picture(tester, '6-copy-$language-$side', const Size(940, 720), locale,
            ListingPublishDialog(c, draft, initialStep: draft.startStep));
        c.dispose();
      });
      testWidgets('refusals $language $side', skip: _skip, (tester) async {
        const codes = ['listing_quality_invalid', 'listing_not_tradable', 'listing_quality_warehouse', 'listing_quality_locked'];
        await picture(tester, '7-refusals-$language-$side', const Size(620, 280), locale,
            Padding(padding: const EdgeInsets.all(20), child: Builder(builder: (context) => Column(children: [
              for (final (i, code) in codes.indexed)
                Padding(padding: const EdgeInsets.only(bottom: 10), child: TradeNoticeBox(listingErrorText(context,
                    after ? 'marketplace.$code' : i == 1 ? 'marketplace.listing_item_invalid' : 'marketplace.trade_rejected', ''), danger: true)),
            ]))));
      });
      testWidgets('no answer $language $side', skip: _skip, (tester) async {
        await picture(tester, '4-no-answer-$language-$side', const Size(620, 110), locale,
            Padding(padding: const EdgeInsets.all(20), child: Builder(builder: (context) => TradeNoticeBox(
                listingErrorText(context, after ? 'marketplace.quality_unknown' : 'marketplace.offline', ''), danger: true))));
      });
    }
  }
}
