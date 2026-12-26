import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart' hide LocalHistoryEntry;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/settings/application_support_module.dart';
import 'package:starbridge_flutter/features/settings/diagnostics_settings_page.dart';
import 'package:starbridge_flutter/features/settings/host_unavailable_application_support.dart';
import 'package:starbridge_flutter/features/settings/local_event_clear.dart';
import 'package:starbridge_flutter/features/settings/local_event_export.dart';
import 'package:starbridge_flutter/features/settings/local_event_history.dart';

import '../features/friends/social_layout_test.dart' show loadFonts;
import '../features/settings/event_log_0742_fixtures.dart';

const _root = Key('crash-merge-preview');
const _board =
    'build/crash-merge-preview';

final _t0 = DateTime(2028, 2, 29, 21, 40, 12);

// Same game moment in both captures: the player takes the seat, crashes,
// then respawns. Only the three crash rows differ.
List<List<dynamic>> _timeline({required bool after}) => [
  ['已重生', 'life', 'PlayerRespawned', '本地玩家 已重生', '玩家：本地玩家', 3],
  if (after)
    [
      '撞毁',
      'ship',
      'DriverCrash',
      '本地玩家 驾驶撞毁',
      '飞船：闪电 · 地点：微科星',
      12,
    ]
  else ...[
    ['死亡', 'life', 'PlayerDied', '本地玩家 已死亡，等待重生', '玩家：本地玩家', 12],
    ['离开飞船', 'ship', 'PlayerExitedShip', '本地玩家 离开飞船：闪电', '原始舰船标识：闪电', 12],
    [
      '离开驾驶位',
      'ship',
      'PlayerStoppedDrivingShip',
      '本地玩家 离开驾驶位：闪电',
      '原始舰船标识：闪电',
      12,
    ],
  ],
  ['进入驾驶位', 'ship', 'PlayerControllingShip', '本地玩家 进入驾驶位：闪电', '原始舰船标识：闪电', 300],
];

List<LocalHistoryEntry> _rows(bool after) => [
  for (final (i, r) in _timeline(after: after).indexed)
    eventRow(
      r[1] as String,
      r[3] as String,
      id: 'row-$i',
      type: r[2] as String,
      detail: r[4] as String,
      at: _t0.add(Duration(seconds: -(r[5] as int) + 300)),
    ),
];


Future<void> _capture(WidgetTester tester, String name) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_root),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      for (final dir in [_board]) {
        final file = File('$dir/$name');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(bytes.buffer.asUint8List());
      }
    } finally {
      image.dispose();
    }
  });
}

void main() {
  setUpAll(loadFonts);
  for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
    for (final after in [false, true]) {
      testWidgets('crash merge ${after ? 'after' : 'before'} $mode', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(1440, 1500);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final support = createApplicationSupportModule(
          HostUnavailableApplicationSupport(),
        );
        addTearDown(support.dispose);
        debugDisableShadows = false;
        try {
          final rows = _rows(after);
          await tester.pumpWidget(
            RepaintBoundary(
              key: _root,
              child: eventLogApp(
                DiagnosticsSettingsPage(
                  support: support,
                  historyPort: EventSamplePort(
                    rows: rows,
                    total: rows.length,
                  ),
                  contractRecordsPort: ContractSamplePort(),
                  exportPort: _Export(),
                  clearPort: _Clear(),
                ),
                mode: mode,
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('本地玩家 驾驶撞毁'), after ? findsOneWidget : findsNothing);
          expect(
            find.textContaining('离开驾驶位'),
            after ? findsNothing : findsWidgets,
          );
          await tester.drag(
            find.byType(Scrollable).first,
            const Offset(0, 3000),
          );
          await tester.pumpAndSettle();
          await _capture(tester, '${after ? 'after' : 'before'}-${mode.name}.png');
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        } finally {
          debugDisableShadows = true;
        }
      });
    }
  }
}

final class _Export implements LocalEventExportPort {
  @override
  Future<LocalEventExportResult> export(String locale) =>
      Completer<LocalEventExportResult>().future;
  @override
  void cancel() {}
}

final class _Clear implements LocalEventClearPort {
  @override
  Future<String> clear() async => 'cancelled';
  @override
  void cancel() {}
}
