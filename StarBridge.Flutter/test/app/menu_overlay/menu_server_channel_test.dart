import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/menu_game_context.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_panels.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_preview.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_style.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_surface_presentation.dart';
import 'package:starbridge_flutter/features/game_log/game_log_controller.dart';
import 'package:starbridge_flutter/platform/window/menu_live_presentation_feeds.dart';

import '../../features/friends/social_layout_test.dart'
    show app, size, loadFonts;

List<String> serverRow(String? version, {bool ready = true}) {
  final game = GameLogView(
    visible: true,
    match: 'match',
    state: 'identified',
    sessionState: ready ? 'ready' : 'unavailable',
    channel: version ?? 'LIVE',
    verifiedChannels: [?version],
  );
  final payload = MenuLivePresentationFeeds.contextPayload([
    '远航者组织',
    '12 人',
    '星座 仙女座',
    '斯坦顿 · 奥里森',
    game.menuInGame ? '美服 · 3' : '未进入游戏',
    'presence.inGame',
    ?game.menuServerChannel,
  ]);
  return receiveRow(payload!);
}

List<String> receiveRow(String payload) {
  final receiver = MenuSurfacePresentation();
  receiver.accept(
    MethodCall('contextView', {
      'opening': 1,
      'revision': 1,
      'payload': payload,
    }),
    opening: 1,
    wanted: true,
    liveFriends: true,
    update: (change) => change(),
    preferencesFailed: () {},
  );
  return receiver.contextValues!;
}

void main() {
  setUpAll(loadFonts);
  test('invalid channels preserve all six fields in both directions', () {
    final base = serverRow(null);
    expect(base, hasLength(6));
    for (final invalid in ['BAD NAME', 'A' * 33, 'A' * 513]) {
      expect(serverRow(invalid), base);
      expect(receiveRow(jsonEncode([...base, invalid])), base);
    }
    expect(receiveRow(jsonEncode([...base, 42])), base);
  });

  for (final width in [1920, 1280]) {
    for (final entry in const <String?, String?>{
      'LIVE': 'LIVE',
      'Live': 'LIVE',
      'ptu': 'PTU',
      'Eptu': 'EPTU',
      '  Live  ': 'LIVE',
      'BAD NAME': null,
      'ABCDEFGHIJKLMNOPQRSTUVWXYZ1234567': null,
      'PTU': 'PTU',
      'EPTU': 'EPTU',
      null: null,
      'TECH-PREVIEW': 'TECH-PREVIEW',
      'HOTFIX': 'HOTFIX',
    }.entries) {
      testWidgets('server ${entry.key} at $width', (tester) async {
        final screen = Size(width.toDouble(), width * 9 / 16);
        size(tester, screen);
        await tester.pumpWidget(
          app(
            MenuBridgePreview(
              visible: true,
              onDismiss: () {},
              contextValues: serverRow(entry.key),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final strip = find.byType(BridgeContextPreview);
        final region = find.descendant(
          of: strip,
          matching: find.text('美服 · 3'),
        );
        expect(region, findsOneWidget);
        final expected = entry.value;
        final captions = find.descendant(
          of: strip,
          matching: find.byType(BridgeCaption),
        );
        expect(captions, findsNWidgets(expected == null ? 5 : 6));
        if (expected == null) return;
        final tag = find.descendant(
          of: captions,
          matching: find.text(expected),
        );
        expect(tag, findsOneWidget);
        final rect = tester.getRect(tag);
        final bounds = tester.getRect(strip);
        expect(bounds.intersect(rect), rect);
        expect((Offset.zero & screen).intersect(rect), rect);
        expect(rect.left, greaterThan(tester.getRect(region).right));
        final items = find.descendant(of: strip, matching: find.byType(Text));
        for (final item in items.evaluate()) {
          final other = tester.getRect(
            find.byElementPredicate((e) => identical(e, item)),
          );
          if (item != tag.evaluate().single) {
            expect(rect.overlaps(other), isFalse);
          }
        }
      });
    }
  }

  testWidgets('inactive verified channel and old rows have no tag', (
    tester,
  ) async {
    for (final row in [
      serverRow('LIVE', ready: false),
      serverRow(null).take(5).toList(),
    ]) {
      await tester.pumpWidget(
        app(BridgeContextPreview(live: true, values: row)),
      );
      await tester.pumpAndSettle();
      expect(find.text(row.length == 6 ? '未进入游戏' : '美服 · 3'), findsOneWidget);
      expect(find.text('LIVE'), findsNothing);
    }
  });
}
