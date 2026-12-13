// 0.7.2 G5–G7 pages (approved preview trade-records-preview, 2026-10-21):
// reviews with summary, reports with SCM outcome, blocklist with a confirmed
// unblock. Renders go to OUT when given (review only, never committed).
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/controls/semantic_action_style.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_row.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_snack_bar_readout.dart';
import 'package:starbridge_flutter/features/common/user_interaction.dart';
import 'package:starbridge_flutter/features/common/user_profile_page.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_identity_avatar.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_records_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_records_page.dart';
import 'package:starbridge_flutter/shared/remote_image.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;
import '../../design_system/interaction/snack_bar_test_support.dart'
    show snackBarBracketColor;

const _reviewAvatar = 'https://robertsspaceindustries.com/media/reviewer.png';
const _reviewerRef = 'opaque-reviewer';

class _ProfilePort extends Fake implements UserInteractionPort {}

class _Port implements MarketplaceRecordsPort {
  _Port({this.partialReviews = false, this.reviewerIdentity = false});
  final bool partialReviews;
  final bool reviewerIdentity;
  final calls = <(String, MarketRow)>[];
  final blocked = <String>{'r1', 'r2'};
  bool confirmUnblock = true;
  @override
  bool get recordsSupported => true;
  @override
  Future<MarketRow> records(
    String operation, [
    MarketRow input = const {},
  ]) async {
    calls.add((operation, input));
    if (partialReviews && operation == 'reviews' && input['page'] != 1) {
      throw const MarketplaceTradeError('marketplace.unavailable');
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    return switch (operation) {
      'reviews' => {
        'rows': [
          {
            'sourceType': 'trade',
            'reviewer': reviewerIdentity ? 'Aster' : 'A*****y',
            if (reviewerIdentity) 'avatar': _reviewAvatar,
            if (reviewerIdentity) 'traderRef': _reviewerRef,
            'rating': 5,
            'content': '发货很快，在新巴贝奇当场交接，沟通顺畅。',
            'createTime': now - 7200000,
          },
          {
            'sourceType': 'trade',
            'reviewer': 'D*********8',
            'rating': 5,
            'content': '价格公道，推荐。',
            'createTime': now - 86400000,
          },
          {
            'sourceType': 'contract',
            'reviewer': 'L****t',
            'rating': 4,
            'content': '护航任务按时到位，中途改线也配合。',
            'contractTitle': '护航任务',
            'createTime': now - 3 * 86400000,
          },
          {
            'sourceType': 'trade',
            'reviewer': reviewerIdentity ? null : 'K***r',
            'rating': 4,
            'content': '',
            'createTime': now - 5 * 86400000,
          },
        ],
        'total': partialReviews ? 1000 : 4,
        'tradeTotal': partialReviews ? 999 : 3,
        'contractTotal': 1,
      },
      'reports' => {
        'rows': [
          {
            'id': 9,
            'transactionNumber': 'TX2026101700021',
            'reported': 'F*****e',
            'reportType': '未按约定交付',
            'content': '约好 20 点交接，对方一直不上线。',
            'status': '处理中',
            'createTime': now,
          },
          {
            'id': 8,
            'transactionNumber': 'TX2026100900008',
            'reported': 'R***m',
            'reportType': '欺诈',
            'content': '收款后拉黑了我。',
            'status': '已处理',
            'result': '已核实，对方账号封禁 30 天，交易已关闭。',
            'createTime': now,
            'handleTime': now,
          },
        ],
        'total': 2,
      },
      'blocklist' => {
        'rows': [
          for (final ref in blocked)
            {
              'ref': ref,
              'name': ref == 'r1' ? 'D*********8' : 'R***m',
              'reason': ref == 'r1' ? '多次爽约' : '疑似欺诈（已举报）',
              'createTime': now,
            },
        ],
        'total': blocked.length,
      },
      'unblock' => () {
        if (confirmUnblock) blocked.remove(input['ref']);
        return <String, Object?>{
          'ref': input['ref'],
          'confirmed': confirmUnblock,
        };
      }(),
      _ => throw StateError(operation),
    };
  }
}

Future<void> _fonts() async {
  for (final (family, file) in [
    ('Source Sans 3', 'assets/fonts/SourceSans3VF-Upright.ttf'),
    ('Saira', 'assets/fonts/Saira-VF.ttf'),
    ('Rajdhani', 'assets/fonts/Rajdhani-SemiBold.ttf'),
    ('Source Han Sans CN', 'assets/fonts/SourceHanSansCN-VF.ttf'),
    ('Source Code Pro', 'assets/fonts/SourceCodeVF-Upright.ttf'),
    (
      'MaterialIcons',
      '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
    ),
  ]) {
    final bytes = File(file).readAsBytesSync();
    await (FontLoader(
      family,
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  }
}

Future<void> _render(WidgetTester tester, String name) async {
  const out = String.fromEnvironment('OUT');
  if (out.isEmpty) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const Key('records-render')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$out/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}

/// The whole app (dialogs included) on the hall's dark backdrop.
Widget _app(Widget child) => RepaintBoundary(
  key: const Key('records-render'),
  child: scopedApp(
    Scaffold(
      backgroundColor: const Color(0xFF0B1118),
      body: Padding(padding: const EdgeInsets.all(24), child: child),
    ),
    InteractionSuite.scan,
  ),
);

void main() {
  // Use the shell's navigation contract so both menu build profiles can run this test.
  testWidgets('reviewer avatar and name open the profile only with a reference', (tester) async {
    size(tester, const Size(1280, 720));
    final c = MarketplaceRecordsController(_Port(reviewerIdentity: true));
    addTearDown(c.dispose);
    final targets = <UserTarget>[];
    final destinations = <String>[];
    final navigation = UserPageNavigation()
      ..open = (context, builder, destination) async {
        final page = builder(context) as UserProfilePage;
        targets.add(page.target);
        destinations.add(destination);
      };
    await tester.pumpWidget(_app(UserInteractionScope(
      navigation: navigation,
      port: _ProfilePort(),

      child: MarketplaceReviewsView(c),
    )));
    await tester.pumpAndSettle();

    final image = find.byType(RemoteImage);
    expect(image, findsOneWidget);
    expect(tester.widget<RemoteImage>(image).source, _reviewAvatar);
    expect(tester.widget<RemoteImage>(image).followRedirects, isFalse);
    final avatar = find.ancestor(of: image, matching: find.byType(MarketplaceIdentityAvatar));
    final clip = find.descendant(of: avatar, matching: find.byType(ClipRRect));
    expect(tester.widget<ClipRRect>(clip).borderRadius, BorderRadius.circular(6));
    expect(find.descendant(of: avatar, matching: find.byType(ClipOval)), findsNothing);
    final plainName = find.text('D*********8');
    final plainAvatar = find.ancestor(
      of: find.text('D'),
      matching: find.byType(MarketplaceIdentityAvatar),
    );
    final linkedName = find.text('Aster');
    expect(plainAvatar, findsOneWidget);
    expect(find.text('匿名用户'), findsOneWidget);

    final mouse = TestPointer(1, ui.PointerDeviceKind.mouse);
    final tracker = RendererBinding.instance.mouseTracker;
    await tester.sendEventToBinding(mouse.addPointer());
    for (final target in [avatar, linkedName, plainAvatar, plainName]) {
      await tester.sendEventToBinding(mouse.hover(tester.getCenter(target)));
      await tester.pump();
      final linked = target == avatar || target == linkedName;
      final action = find.ancestor(
        of: target,
        matching: find.byType(StarBridgeActionRow),
      );
      if (linked) {
        expect(tracker.debugDeviceActiveCursor(mouse.device), SystemMouseCursors.click);
        expect(tester.widget<StarBridgeActionRow>(action).semanticLabel, '查看个人页');
      } else {
        expect(tracker.debugDeviceActiveCursor(mouse.device), isNot(SystemMouseCursors.click));
        expect(action, findsNothing);
      }
    }
    await tester.sendEventToBinding(mouse.removePointer());

    await tester.tap(plainAvatar);
    await tester.tap(plainName);
    await tester.pump();
    expect(targets, isEmpty);
    await tester.tap(avatar);
    await tester.tap(linkedName);
    await tester.pump();
    expect(targets.map((target) => (target.source, target.reference)), [
      ('market', _reviewerRef),
      ('market', _reviewerRef),
    ]);
    expect(destinations, ['navigation.profile', 'navigation.profile']);
  });

  setUpAll(() async {
    if (const String.fromEnvironment('OUT').isNotEmpty) await _fonts();
  });

  testWidgets('reviews: both sources complete, no invented audit state', (
    tester,
  ) async {
    size(tester, const Size(1280, 720));
    final c = MarketplaceRecordsController(_Port());
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(MarketplaceReviewsView(c)));
    await tester.pumpAndSettle();
    expect(
      find.text('4.5'),
      findsOneWidget,
      reason: '(5+5+4+4)/4; SCM exposes no audit state',
    );
    expect(find.text('共 4 条评价'), findsOneWidget);
    expect(find.text('护航任务'), findsOneWidget);
    expect(find.text('审核中'), findsNothing);
    expect(find.text('（只打了分，没有写评价）'), findsOneWidget);
    expect(find.text('合约'), findsOneWidget);
    await _render(tester, 'records-reviews');
  });

  testWidgets('partial combined reviews do not claim an average or distribution', (tester) async {
    size(tester, const Size(1280, 720));
    final c = MarketplaceRecordsController(_Port(partialReviews: true));
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(MarketplaceReviewsView(c)));
    await tester.pumpAndSettle();
    expect(find.text('按已加载的 4 条'), findsOneWidget);
    expect(find.byKey(const Key('market-reviews-summary')), findsNothing);
    expect(find.textContaining('审核中'), findsNothing);
  });

  testWidgets(
    'reports and blocklist; unblock asks once, cancel is the default',
    (tester) async {
      size(tester, const Size(1280, 720));
      final port = _Port();
      final c = MarketplaceRecordsController(port);
      addTearDown(c.dispose);
      await tester.pumpWidget(_app(MarketplaceReportsBlocksView(c)));
      await tester.pumpAndSettle();
      expect(find.text('处理结果：已核实，对方账号封禁 30 天，交易已关闭。'), findsOneWidget);
      expect(find.text('处理中'), findsOneWidget);
      await _render(tester, 'records-reports');

      await tester.tap(find.byKey(const ValueKey<(String, int)>(('market-records-kind', 1))));
      await tester.pumpAndSettle();
      expect(find.text('原因：多次爽约'), findsOneWidget);
      // D582: a blocked person's name stays plain and says why.
      expect(
        find.byKey(const ValueKey<(String, String)>(('market-blocked-hint', 'r1'))),
        findsOneWidget,
      );
      expect(find.text('已拉黑，解除后可查看资料'), findsWidgets);
      expect(
        find.byWidgetPredicate(
          (w) => w.key is ValueKey && '${(w.key! as ValueKey).value}'.contains('market-trader-profile'),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
      await _render(tester, 'records-block');

      await tester.tap(find.byKey(const ValueKey<(String, String)>(('market-unblock', 'r1'))));
      await tester.pumpAndSettle();
      expect(find.text('解除拉黑 D*********8？'), findsOneWidget);
      await _render(tester, 'records-unblock');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        port.calls.where((x) => x.$1 == 'unblock'),
        isEmpty,
        reason: 'Enter lands on 取消',
      );

      await tester.tap(find.byKey(const ValueKey<(String, String)>(('market-unblock', 'r1'))));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('market-unblock-confirm')));
      await tester.pumpAndSettle();
      expect(port.calls.where((x) => x.$1 == 'unblock').single.$2, {
        'ref': 'r1',
      });
      expect(find.text('原因：多次爽约'), findsNothing, reason: 'list read again');
      expect(find.text('原因：疑似欺诈（已举报）'), findsOneWidget);
    },
  );

  testWidgets('a short blocked name leaves its room to the hint', (
    tester,
  ) async {
    // Review P2: the name stays recognisable, the hint is cut first and uses
    // the space a short name does not need; nothing overflows when narrow.
    final hint = find.byKey(
      const ValueKey<(String, String)>(('market-blocked-hint', 'r2')),
    );
    final hintText = find.descendant(of: hint, matching: find.byType(RichText));
    Future<(Rect, Rect, Rect)> rects(double width) async {
      size(tester, Size(width, 720));
      final c = MarketplaceRecordsController(_Port());
      addTearDown(c.dispose);
      await tester.pumpWidget(_app(MarketplaceReportsBlocksView(c)));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<(String, int)>(('market-records-kind', 1))),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'width $width');
      final row = find.ancestor(of: hint, matching: find.byType(Row)).first;
      return (
        tester.getRect(find.text('R***m')),
        tester.getRect(hintText),
        tester.getRect(row),
      );
    }

    final natural = (await rects(1280)).$2.width;
    for (final width in [640.0, 560.0, 500.0]) {
      final (name, text, row) = await rects(width);
      expect(text.left - name.right, closeTo(8, 1), reason: 'width $width');
      final room = row.right - name.right - 8;
      expect(
        text.width,
        greaterThanOrEqualTo(math.min(natural, room) - 1),
        reason: 'width $width: the hint uses what the name leaves',
      );
    }
  });

  testWidgets('an unblock SCM did not confirm shows a red readout', (
    tester,
  ) async {
    size(tester, const Size(1280, 720));
    final port = _Port()..confirmUnblock = false;
    final c = MarketplaceRecordsController(port);
    addTearDown(c.dispose);
    await tester.pumpWidget(_app(MarketplaceReportsBlocksView(c)));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<(String, int)>(('market-records-kind', 1))),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<(String, String)>(('market-unblock', 'r1'))),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('market-unblock-confirm')));
    await tester.pump();
    await tester.pump();
    final message = find.text('没有解除成功，列表已刷新为 SCM 上的当前状态。');
    expect(message, findsOneWidget);
    // D41: an explicit failure is red.
    expect(
      snackBarBracketColor(tester),
      starBridgeSnackBarColor(
        Theme.of(tester.element(message)),
        ActionTone.danger,
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 3));
  });
}
