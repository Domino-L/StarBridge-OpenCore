// Real Flutter renders for the board: today's Material dialog / radio list
// beside StarBridgeAlertDialog / StarBridgeRadioGroup (D511 real renders).
// Runs only with --dart-define=DIALOG_CAPTURE_DIR=<dir>.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_alert_dialog.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_radio_group.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../features/friends/social_layout_test.dart' show loadFonts;
import 'interaction/interaction_batch3i_test.dart' show scopedApp;

const _dir = String.fromEnvironment('DIALOG_CAPTURE_DIR');

Widget _cell(String label, Widget child) => Builder(
  builder: (context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: Theme.of(context).textTheme.labelMedium),
      const SizedBox(height: 8),
      Expanded(child: Center(child: child)),
    ],
  ),
);

Widget _sheet(InteractionSuite suite, bool light) => RepaintBoundary(
  key: const Key('capture'),
  child: scopedApp(
    Padding(
      padding: const EdgeInsets.all(20),
      child: GridView.count(
        crossAxisCount: 2,
        childAspectRatio: 1.45,
        mainAxisSpacing: 16,
        crossAxisSpacing: 16,
        physics: const NeverScrollableScrollPhysics(),
        children: [
          _cell(
            '现在：Material AlertDialog + TextButton / FilledButton',
            AlertDialog(
              title: const Text('删除这个方案？'),
              content: const Text('删除后无法恢复，已应用的浮层会改回默认方案。'),
              actions: [
                TextButton(onPressed: () {}, child: const Text('取消')),
                FilledButton(onPressed: () {}, child: const Text('删除')),
              ],
            ),
          ),
          _cell(
            '统一后：StarBridgeAlertDialog',
            StarBridgeAlertDialog(
              title: '删除这个方案？',
              message: '删除后无法恢复，已应用的浮层会改回默认方案。',
              actions: [
                const StarBridgeDialogAction.close(label: '取消'),
                StarBridgeDialogAction(
                  label: '删除',
                  kind: StarBridgeActionKind.danger,
                  onActivate: (_) {},
                ),
              ],
            ),
          ),
          _cell(
            '现在：Material RadioListTile',
            SizedBox(
              width: 420,
              child: RadioGroup<int>(
                groupValue: 0,
                onChanged: (_) {},
                child: const Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    RadioListTile<int>(
                      value: 0,
                      title: Text('允许本机统计'),
                      subtitle: Text('只在这台电脑上计算，不上传'),
                    ),
                    RadioListTile<int>(
                      value: 1,
                      title: Text('不统计'),
                      subtitle: Text('以后可以在设置里打开'),
                    ),
                    RadioListTile<int>(
                      value: 2,
                      enabled: false,
                      title: Text('在线同步'),
                    ),
                  ],
                ),
              ),
            ),
          ),
          _cell(
            '统一后：StarBridgeRadioGroup',
            SizedBox(
              width: 420,
              child: StarBridgeRadioGroup<int>(
                value: 0,
                onChanged: (_) {},
                options: const [
                  StarBridgeRadioOption(
                    value: 0,
                    title: '允许本机统计',
                    subtitle: '只在这台电脑上计算，不上传',
                  ),
                  StarBridgeRadioOption(
                    value: 1,
                    title: '不统计',
                    subtitle: '以后可以在设置里打开',
                  ),
                  StarBridgeRadioOption(
                    value: 2,
                    title: '在线同步',
                    enabled: false,
                    disabledReason: '登录后可用',
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
    suite,
    light: light,
  ),
);

void main() {
  testWidgets('capture dialog and radio before/after', (tester) async {
    if (_dir.isEmpty) return;
    await tester.runAsync(loadFonts);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1400, 1000);
    for (final suite in [InteractionSuite.standard, InteractionSuite.scan]) {
      for (final light in [false, true]) {
        await tester.pumpWidget(_sheet(suite, light));
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(const Key('capture')),
          );
          final image = await boundary.toImage(pixelRatio: 1);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          await Directory(_dir).create(recursive: true);
          await File('$_dir/${suite.name}-${light ? 'light' : 'dark'}.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
    }
  });
}
