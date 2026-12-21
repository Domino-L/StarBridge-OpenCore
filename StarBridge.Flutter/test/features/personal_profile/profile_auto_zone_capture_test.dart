// D986 board capture: "自动设置时区" in the profile schedule editor, on and
// off, dark and light. On: the zone follows this computer and the picker is
// locked with its reason. PNGs only with STARBRIDGE_TEST_VISUAL_DIR.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_schedule_editor.dart';

import '../friends/social_layout_test.dart' show app, loadFonts;

final _dir = Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'] ?? '';

Future<void> _shot(WidgetTester tester, AppearanceMode mode, bool auto) async {
  await loadFonts();
  debugDisableShadows = false;
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(640, 620);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final key = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: app(
        Builder(
          builder: (context) => ColoredBox(
            color: Theme.of(context).scaffoldBackgroundColor,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'D986 · 自动设置时区 · ${auto ? '开（默认）' : '关'}',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  const SizedBox(height: 8),
                  Form(
                    child: PersonalProfileScheduleEditor(
                      initial: const PersonalProfileSchedule(
                        timeZoneId: 'America/Regina',
                        rhythm: PersonalProfileActivityRhythm.regular,
                        windows: [
                          PersonalProfileAvailabilityWindow(
                            days: [1, 2, 3, 4, 5],
                            startTime: '19:00',
                            endTime: '22:00',
                          ),
                        ],
                      ),
                      timeZones: const {
                        'America/Regina': 'America/Regina',
                        'Asia/Shanghai': 'Asia/Shanghai',
                      },
                      enabled: true,
                      autoZone: auto,
                      onAutoZoneChanged: (_) {},
                      onChanged: (_) {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        mode,
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('profile-schedule-editor')));
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  if (_dir.isNotEmpty) {
    await tester.runAsync(() async {
      final image =
          await (key.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage();
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File(
          '$_dir/auto-zone-${auto ? 'on' : 'off'}-${mode.name}.png',
        );
        await file.parent.create(recursive: true);
        await file.writeAsBytes(data!.buffer.asUint8List());
      } finally {
        image.dispose();
      }
    });
  }
  debugDisableShadows = true;
}

void main() {
  for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
    for (final auto in [true, false]) {
      testWidgets('auto zone $auto ${mode.name}', (t) => _shot(t, mode, auto));
    }
  }
}
