import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_preview.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_comms_view.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_view.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/styles/menu_bridge_palette.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';

import '../features/friends/social_layout_test.dart' show loadFonts;

/// Feedback 14 (12-03): the in-game 通讯 window, rendered through the real
/// menu workspace. Writes PNGs only when STARBRIDGE_TEST_VISUAL_DIR is set.
final _dir = Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'] ?? '';

String _view({required bool conversation}) {
  final rows = [
    for (final (i, name) in ['测试好友', '舰队副官', '采矿搭档'].indexed)
      {
        'key': 'k$i',
        'name': name,
        'time': '2026-12-03T10:0$i:00',
        'unread': i == 1 ? 2 : 0,
        'request': false,
        'preview': ['准备好一起出发了吗？', '集合点在 ARC-L1', '今晚继续挖？'][i],
      },
  ];
  return jsonEncode({
    'state': 'ready',
    'rows': rows,
    if (conversation) ...{
      'name': '测试好友',
      'profileKey': 'p1',
      'presence': 'online',
      'request': false,
      'hasOlder': false,
      'olderPage': false,
      'compose': true,
      'canSend': true,
      'locked': false,
      'draft': '',
      'draftRevision': 0,
      'delivery': 'idle',
      'messages': [
        {
          'incoming': true,
          'text': '准备好一起出发了吗？',
          'time': '2026-12-03T10:00:00',
          'attachment': false,
        },
        {
          'incoming': false,
          'text': '收到，五分钟后出发',
          'time': '2026-12-03T10:01:00',
          'attachment': false,
        },
      ],
    },
  });
}

void main() {
  setUpAll(() async {
    if (_dir.isNotEmpty) await loadFonts();
  });
  for (final conversation in [false, true]) {
    final name = conversation ? 'conversation' : 'directory';
    testWidgets('menu comms window $name renders', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1600, 900);
      addTearDown(tester.view.reset);
      final shot = GlobalKey();
      final view = MenuCommsView.parse(_view(conversation: conversation));
      expect(view.state, 'ready');
      await tester.pumpWidget(
        RepaintBoundary(
          key: shot,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            locale: const Locale('zh', 'CN'),
            supportedLocales: AppStrings.supportedLocales,
            localizationsDelegates: const [
              AppStringsDelegate(),
              ...GlobalMaterialLocalizations.delegates,
            ],
            theme: buildStarBridgeTheme(
              FutureRestraintStyle.resolve(AppearanceMode.dark),
              const Locale('zh', 'CN'),
            ),
            home: MenuBridgePreview(
              visible: true,
              onDismiss: () {},
              friends: const MenuFriendsView('idle'),
              comms: view,
              onCommsAction: (_, _) {},
              onCommsCompose: (_, _, _, _) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('menu-tool-chat')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      // D1052 通透: the drag strip is see-through and holds the close button.
      final band = find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('menu-title-band-'),
      );
      expect(band, findsOneWidget);
      expect(tester.widget<Container>(band).color, BridgeInk.titleFill);
      final close = find.descendant(
        of: band,
        matching: find.byWidgetPredicate(
          (w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>).value.startsWith('menu-close-'),
        ),
      );
      expect(close, findsOneWidget);
      // Hovering the strip shows the move cursor; the button keeps the hand.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(
        location: tester.getTopLeft(band) + const Offset(80, 24),
      );
      await tester.pump();
      final tracker = RendererBinding.instance.mouseTracker;
      expect(tracker.debugDeviceActiveCursor(1), SystemMouseCursors.move);
      await mouse.moveTo(tester.getCenter(close));
      await tester.pump();
      expect(tracker.debugDeviceActiveCursor(1), SystemMouseCursors.click);
      await mouse.moveTo(Offset.zero);
      await tester.pump();
      if (_dir.isEmpty) return;
      await tester.runAsync(() async {
        final image =
            await (shot.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary)
                .toImage();
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('$_dir/menu-comms-$name.png');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(data!.buffer.asUint8List());
        image.dispose();
      });
    });
  }
}
