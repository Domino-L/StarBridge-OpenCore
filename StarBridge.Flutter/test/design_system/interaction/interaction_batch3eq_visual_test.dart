import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../features/friends/social_layout_test.dart' show loadFonts, size;
import 'interaction_batch3eo_test.dart' show key;
import 'interaction_batch3eq_test.dart' show validationApp;
import 'interaction_batch3et_test.dart'
    show RoomFormPort, activate, formData, password, primary, roomFormHome;

void main() {
  testWidgets(
    'capture actual room validation at 1.5x text in dark and light',
    (t) async {
      const output = String.fromEnvironment('INTERACTION_CAPTURE_DIR');
      if (output.isEmpty) return;
      await loadFonts();
      for (final suite in [
        InteractionSuite.rail,
        InteractionSuite.scan,
        InteractionSuite.glow,
      ]) {
        for (final light in [false, true]) {
          size(t, const Size(500, 1000));
          final port = RoomFormPort()..result = await formData();
          final module = PartyRoomsModule(port), frame = GlobalKey();
          await module.refresh();
          try {
            await t.pumpWidget(
              RepaintBoundary(
                key: frame,
                child: validationApp(
                  roomFormHome(module, 'create'),
                  suite,
                  light: light,
                  scale: 1.5,
                ),
              ),
            );
            await t.pumpAndSettle();
            await activate(t, key('room-form-open'), 'pointer');
            await t.pumpAndSettle();
            await activate(t, key('room-password-toggle'), 'pointer');
            await t.pumpAndSettle();
            await activate(t, primary(), 'pointer');
            await t.pumpAndSettle();
            await t.ensureVisible(key('room-create-title'));
            await t.tap(key('room-create-title'));
            await t.pumpAndSettle();
            for (final target in [key('room-create-title'), password()]) {
              expect(
                t.state<FormFieldState<String>>(target).hasError,
                isTrue,
              );
            }
            expect(port.calls, 0);
            await t.runAsync(() async {
              final image =
                  await (frame.currentContext!.findRenderObject()!
                          as RenderRepaintBoundary)
                      .toImage();
              final data = await image.toByteData(
                format: ui.ImageByteFormat.png,
              );
              await Directory(output).create(recursive: true);
              await File(
                '$output/${suite.name}-${light ? 'light' : 'dark'}-validation.png',
              ).writeAsBytes(data!.buffer.asUint8List());
              image.dispose();
            });
            expect(t.takeException(), isNull);
          } finally {
            module.stopSession();
            await t.pumpWidget(const SizedBox());
            module.dispose();
          }
        }
      }
    },
  );
}
