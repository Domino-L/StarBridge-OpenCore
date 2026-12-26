import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_style.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/shared/relay_service_banner.dart';

import 'features/friends/social_layout_test.dart' show app, size;
import 'jp_paused_preview_test.dart' show directoryFixture, fixtureStatus;

void main() {
  tearDown(relayServices.reset);

  testWidgets('Only signed modes change the banner and update action', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      app(const RelayServiceBanner([RelayService.friends])),
    );
    expect(find.textContaining('好友目录'), findsNothing);
    fixtureStatus(RelayService.friends, ServiceMode.paused, null);
    await tester.pump();
    expect(find.text('好友目录已暂停同步'), findsOneWidget);
    expect(find.textContaining('暂无可用更新'), findsOneWidget);
    expect(find.text('立即更新'), findsNothing);
    relayServices.apply({'friends': 'service.unavailable'}, null);
    await tester.pump();
    expect(find.text('好友目录已暂停同步'), findsOneWidget);
    fixtureStatus(RelayService.friends, ServiceMode.retired, () => taps++);
    await tester.pump();
    expect(find.text('好友目录已停止同步'), findsOneWidget);
    await tester.tap(find.text('立即更新'));
    await tester.pumpAndSettle();
    expect(taps, 1);
    fixtureStatus(RelayService.friends, ServiceMode.normal, null);
    await tester.pump();
    expect(find.textContaining('好友目录'), findsNothing);
  });

  for (final mode in ServiceMode.values) {
    testWidgets(
      'Friends window keeps saved rows and explains disabled add - ${mode.name}',
      (tester) async {
        size(tester, const Size(420, 640));
        fixtureStatus(RelayService.friends, mode, null);
        await tester.pumpWidget(app(directoryFixture(false, 0, [])));
        await tester.pump();
        final button = tester.widget<BridgeMenuAction>(
          find.byKey(const ValueKey('friends-add-toggle')),
        );
        expect(button.onPressed == null, mode != ServiceMode.normal);
        expect(find.textContaining('白昼'), findsWidgets);
        expect(
          find.textContaining('无法添加或删除好友'),
          mode == ServiceMode.normal ? findsNothing : findsOneWidget,
        );
      },
    );
  }

  testWidgets(
    'Organization directory keeps details and gates create and apply',
    (tester) async {
      size(tester, const Size(960, 740));
      fixtureStatus(RelayService.organizations, ServiceMode.retired, null);
      await tester.pumpWidget(app(directoryFixture(true, 0, [])));
      await tester.pump();
      expect(find.text('组织服务已停止'), findsOneWidget);
      expect(find.textContaining('无法创建或加入组织'), findsOneWidget);
      expect(find.textContaining('北辰探索队'), findsWidgets);
      StarBridgeActionButton button(String key) =>
          tester.widget<StarBridgeActionButton>(
            find.byWidgetPredicate(
              (w) =>
                  w is StarBridgeActionButton && w.controlKey == ValueKey(key),
            ),
          );
      expect(button('community-create-open').onActivate, isNull);
      expect(button('community-card-primary-group0').onActivate, isNull);
      fixtureStatus(RelayService.organizations, ServiceMode.normal, null);
      await tester.pump();
      expect(button('community-create-open').onActivate, isNotNull);
      expect(button('community-card-primary-group0').onActivate, isNotNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Mixed modes show one offer and unrelated services stay clear', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(
        const RelayServiceBanner([
          RelayService.presence,
          RelayService.shipImages,
        ]),
      ),
    );
    relayServices.apply({
      for (final s in RelayService.values)
        s.name: s == RelayService.presence ? 'paused' : 'retired',
    }, () {});
    await tester.pump();
    expect(find.textContaining('在线状态同步已暂停'), findsOneWidget);
    expect(find.textContaining('舰船图片同步已停止'), findsOneWidget);
    expect(find.text('立即更新'), findsOneWidget);
    expect(find.textContaining('主舰队'), findsNothing);
  });
}
