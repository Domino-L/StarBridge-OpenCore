import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_alert_dialog.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_danger_confirm.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_contract_dialogs.dart';
import 'package:starbridge_flutter/features/notifications/starbridge_notification_toast.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import 'interaction_batch3i_test.dart' show scopedApp;

void main() {
  testWidgets('contract dialog outlines cancel while confirmation is disabled', (
    tester,
  ) async {
    await tester.pumpWidget(
      scopedApp(
        const ContractTextDialog(title: '合约', hint: '原因', required: true),
        InteractionSuite.standard,
      ),
    );
    await tester.pumpAndSettle();
    final cancel = find.descendant(
      of: find.byKey(const Key('market-contract-dialog-cancel')),
      matching: find.byType(OutlinedButton),
    );
    expect(tester.widget<OutlinedButton>(cancel).onPressed, isNotNull);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);
    expect(find.byType(TextButton), findsNothing);
  });

  testWidgets('notification toast outlines its action and dismisses on tap', (
    tester,
  ) async {
    const caller = Key('toast-caller');
    await tester.pumpWidget(
      scopedApp(const SizedBox(key: caller), InteractionSuite.standard),
    );
    await tester.pumpAndSettle();
    var activations = 0;
    final remove = showStarBridgeNotificationToast(
      tester.element(find.byKey(caller)),
      alignment: Alignment.topRight,
      title: '通知',
      message: '操作已完成',
      action: (label: '查看', activate: (_) => activations++),
    );
    addTearDown(remove);
    await tester.pumpAndSettle();
    final action = find.byKey(const Key('notification-toast-action'));
    expect(tester.widget(action), isA<OutlinedButton>());
    await tester.tap(action);
    await tester.pumpAndSettle();
    expect(activations, 1);
    expect(action, findsNothing);
  });

  for (final width in [360.0, 900.0]) {
    testWidgets(
      'alert cancel and primary share a row at width $width',
      (tester) async {
        await _checkRow(
          tester,
          width,
          StarBridgeAlertDialog(
            title: '保存更改？',
            message: '保存本次更改。',
            actions: [
              const StarBridgeDialogAction.close(label: '取消'),
              StarBridgeDialogAction(
                label: '保存',
                kind: StarBridgeActionKind.primary,
                onActivate: (_) {},
              ),
            ],
          ),
          '保存',
        );
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    testWidgets(
      'danger cancel and confirm share a row at width $width',
      (tester) async {
        await _checkRow(
          tester,
          width,
          const StarBridgeDangerConfirm(
            title: '删除记录？',
            message: '删除后无法恢复。',
            cancelLabel: '取消',
            actionLabel: '删除',
          ),
          '删除',
        );
        final cancel = tester.widget<OutlinedButton>(
          find.byType(OutlinedButton),
        );
        expect(cancel.autofocus, isTrue);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }
}

Future<void> _checkRow(
  WidgetTester tester,
  double width,
  Widget dialog,
  String confirmLabel,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 640);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(scopedApp(dialog, InteractionSuite.standard));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);

  final cancel = find.widgetWithText(OutlinedButton, '取消');
  final confirm = find.widgetWithText(FilledButton, confirmLabel);
  expect(cancel, findsOneWidget);
  expect(confirm, findsOneWidget);
  expect(find.byType(TextButton), findsNothing);
  final left = tester.getRect(cancel);
  final right = tester.getRect(confirm);
  expect(left.height, closeTo(right.height, 0.5));
  expect(left.top, closeTo(right.top, 0.5));
  expect(left.right, lessThanOrEqualTo(right.left));
  expect(left.left, greaterThanOrEqualTo(0));
  expect(right.right, lessThanOrEqualTo(width));
}
