import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/features/achievements/achievement_catalog.dart';
import 'package:starbridge_flutter/features/achievements/swift_leaderboard.dart';
import 'package:starbridge_flutter/features/achievements/swift_leaderboard_page.dart';

import 'achievement_collection_controller_test.dart'
    show achievementTestAccount;
import 'achievement_page_test_support.dart';
import 'restricted_samples.dart';

class _Unsupported implements SwiftLeaderboardPort {
  int reads = 0;
  @override
  Future<Map<String, Object?>> call(
    String action, {
    bool? optIn,
    bool claimPrompt = false,
  }) async {
    expect(action, 'consent.read');
    reads++;
    return {'schemaVersion': 1, 'supported': false};
  }
}

void main() {
  for (final (size, locale, open, ranking) in const [
    (Size(1440, 900), Locale('zh', 'CN'), '排行榜', '查看本赛道排名'),
    (Size(540, 680), Locale('zh', 'TW'), '排行榜', '查看本賽道排名'),
    (Size(480, 640), Locale('en', 'US'), 'Leaderboard', 'View track rankings'),
  ]) {
    leaderboardTestWidgets('hall and timed details select the right board at $size', (
      t,
    ) async {
      sizeAchievementPageTest(t, size);
      final account = ValueNotifier(achievementTestAccount(1));
      final port = _Unsupported();
      final root = SwiftLeaderboardController(
        port,
        others: [
          for (final track in SwiftTrack.values.skip(1))
            SwiftLeaderboardController(port, track: track),
        ],
      );
      addTearDown(account.dispose);
      addTearDown(root.dispose);
      final catalog = achievementCatalog
          .where((d) => d.id.endsWith('-swift') || d.id == 'contract-first')
          .toList();
      await t.pumpWidget(
        achievementPageTestApp(
          account: account,
          locale: locale,
          leaderboard: root,
          catalog: catalog,
          port: PageTestRecords({
            for (final d in catalog) d.id: DateTime.utc(2026, 10, 1),
          }),
        ),
      );
      await t.pumpAndSettle();
      expect(port.reads, 0);
      expect(find.text(open), findsOneWidget);
      if (size.width >= 900) {
        expect(
          t.getRect(find.text(open)).bottom,
          lessThan(
            t
                .getRect(
                  find.byKey(
                    const Key('achievement-hall-group-bridge:contract'),
                  ),
                )
                .top,
          ),
        );
      }
      Future<void> checkBoard(String label, SwiftTrack track) async {
        await t.ensureVisible(find.text(label));
        await t.tap(find.text(label));
        await t.pumpAndSettle();
        final page = find.byType(SwiftLeaderboardPage);
        expect(t.widget<SwiftLeaderboardPage>(page).controller, same(root));
        final active = find.descendant(
          of: page,
          matching: find.byWidgetPredicate(
            (w) =>
                w is StarBridgeActionButton &&
                w.kind == StarBridgeActionKind.primary,
          ),
        );
        expect(active.hitTestable(), findsOneWidget);
        final art = t.widget<Image>(
          find.descendant(of: active, matching: find.byType(Image)),
        );
        expect((art.image as AssetImage).assetName, contains(track.id));
        expect(t.takeException(), isNull);
        Navigator.of(t.element(page)).pop();
        await t.pumpAndSettle();
      }

      await checkBoard(open, SwiftTrack.tsg);
      for (final d in catalog) {
        final card = hallCard(d.id);
        await showHallCard(t, card);
        await t.tap(card);
        await t.pumpAndSettle();
        if (d.id == 'contract-first') {
          expect(find.text(ranking), findsNothing);
        } else {
          await checkBoard(
            ranking,
            SwiftTrack.values.singleWhere(
              (track) => d.id == 'contract-${track.id}',
            ),
          );
        }
        final close = find.byKey(const Key('achievement-detail-close'));
        await t.ensureVisible(close);
        await t.pumpAndSettle();
        await t.tap(close);
        await t.pumpAndSettle();
      }
      await t.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('disconnected entry explains why it is disabled', (t) async {
    final account = ValueNotifier(achievementTestAccount(1));
    addTearDown(account.dispose);
    await t.pumpWidget(
      achievementPageTestApp(account: account, port: PageTestRecords({})),
    );
    await t.pumpAndSettle();
    expect(find.text('未连接到排行榜服务'), findsOneWidget);
    final button = find.descendant(
      of: find.byType(SwiftLeaderboardEntry),
      matching: find.byType(StarBridgeActionButton),
    );
    expect(t.widget<StarBridgeActionButton>(button).onActivate, isNull);
  });
}
