// The owner page while a group with old-page tags waits on this device, and
// after pressing Save without a change. PNGs only with
// STARBRIDGE_TEST_VISUAL_DIR.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/personal_profile/bridge_local_personal_profile.dart';
import 'package:starbridge_flutter/features/personal_profile/bridge_personal_profile_adapter.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_module.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_page.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';

import '../friends/social_layout_test.dart' show app, loadFonts, size;
import 'local_personal_profile_test.dart' show SavedHangar;
import 'personal_profile_auto_import_bridge_fixture.dart';

final _dir = Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'] ?? '';

void main() {
  testWidgets('saving without a change clears the pending hint', (
    tester,
  ) async {
    if (_dir.isNotEmpty) {
      await loadFonts();
      await tester.runAsync(() async {
        final bytes = await File('C:/Windows/Fonts/seguisym.ttf').readAsBytes();
        await (FontLoader(
          'Segoe UI Symbol',
        )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
      });
      debugDisableShadows = false;
    }
    size(tester, const Size(1600, 1000));
    final connection = AutoImportPageConnection()
      ..eligibleGroup = null
      ..pageName = 'Kestrel'
      ..pageAbout = '周末晚上在线，常跑采矿和运输。'
      ..groupOrigins['playStyle'] = 'linkedLegacy'
      ..pageFields.addAll({
        'skilledRoles': ['pilot'],
        'participationInterests': ['pve'],
        'supportCapabilities': ['medical', 'transport'],
      })
      ..modules = [
        for (final (index, id) in ['hangar-summary', 'skilled-roles'].indexed)
          {
            'id': id,
            'span': 3,
            'isVisible': true,
            'order': index,
            'position': index * 3,
          },
      ];
    connection.content!.addAll({
      'introduction': connection.pageAbout,
      'playStyle': {
        'roles': ['pilot'],
        'interests': ['mining', 'exploration'],
      },
    });
    final session = BridgeClientSession(
      connection: connection,
      sessionGeneration: 7,
    )..acceptHostCapabilities(['personalProfile.presentation.write.v1']);
    final port = BridgeLocalPersonalProfile(
      session,
      remote: BridgePersonalProfileAdapter(session),
      hangar: SavedHangar.new,
    );
    final module = createPersonalProfileModule(port);
    addTearDown(() async {
      module.dispose();
      await port.close();
      await session.close();
    });
    final boundary = GlobalKey();
    try {
      await module.initialize();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: app(PersonalProfilePage(module: module)),
        ),
      );
      await tester.pumpAndSettle();
      final hint = find.text('有些内容还没同步到服务器，别人暂时看不到');
      expect(hint, findsOneWidget);
      expect(connection.writes, isEmpty);
      await _shot(tester, boundary, 'hint-shown');

      for (final key in ['profile-edit', 'profile-save']) {
        final button = find.byKey(Key(key));
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
      }
      expect(connection.writtenGroups, [
        ['playStyle'],
      ]);
      expect(hint, findsNothing);
      await _shot(tester, boundary, 'hint-gone');
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      debugDisableShadows = true;
    }
  });
}

Future<void> _shot(WidgetTester tester, GlobalKey key, String name) async {
  if (_dir.isEmpty) return;
  await tester.runAsync(() async {
    for (final element in find.byType(Image).evaluate()) {
      await precacheImage((element.widget as Image).image, element);
    }
  });
  await tester.pumpAndSettle();
  final render =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await render.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final dir = await Directory(_dir).create(recursive: true);
    await File('${dir.path}/$name.png').writeAsBytes(
      bytes!.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
    );
  });
}
