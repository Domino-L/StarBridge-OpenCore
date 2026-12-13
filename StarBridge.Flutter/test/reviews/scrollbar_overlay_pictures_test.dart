// Review pictures only (not part of the gate): the four overlay scroll areas
// with the mouse over their end edge. Run with STARBRIDGE_CAPTURE_SOCIAL=1 and
// STARBRIDGE_TEST_VISUAL_DIR=<dir>; without them nothing is written.
import 'dart:io' show Platform;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_browser_tool.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_channel_panel.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_feature_view.dart';
import 'package:starbridge_flutter/design_system/scrolling/starbridge_scroll_behavior.dart';
import 'package:starbridge_flutter/features/overlay_settings/menu_settings_scroll.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_editor_state.dart';
import 'package:starbridge_flutter/features/overlay_settings/overlay_workspace_editor_tools.dart';

import '../app/menu_overlay/menu_browser_tabs_test.dart'
    show BrowserFake, workspace, flush;
import '../app/menu_overlay/menu_comms_channels_test.dart' show channel;
import '../features/friends/social_layout_test.dart'
    show app, size, loadFonts, capture;

final _windows = TargetPlatformVariant.only(TargetPlatform.windows);

List<Widget> _rows(int count) => [
  for (var i = 0; i < count; i++)
    Container(
      height: 32,
      margin: const EdgeInsets.only(bottom: 6),
      alignment: AlignmentDirectional.centerEnd,
      color: const Color(0x22FFFFFF),
      child: Text('设置项 $i · 右对齐的值 100%'),
    ),
];

Future<void> _shoot(
  WidgetTester tester,
  Widget child,
  Size area,
  String name, {
  bool thumbAtBottom = false,
}) async {
  size(tester, area);
  final boundary = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: boundary,
      child: app(
        ScrollConfiguration(
          behavior: const StarBridgeScrollBehavior(),
          child: child,
        ),
      ),
    ),
  );
  await flush(tester);
  await tester.pumpAndSettle();
  // Hover the thumb itself so the hover-only scrollbar (D319) is shown.
  final bar = tester.getRect(find.byType(Scrollbar).first);
  final at = Offset(
    bar.right - 5,
    thumbAtBottom ? bar.bottom - 16 : bar.top + 16,
  );
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: at - const Offset(0, 8));
  await tester.pump();
  await mouse.moveTo(at);
  await tester.pumpAndSettle();
  // Write only when both switches are set, never to the default build/ path.
  if ((Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'] ?? '').isNotEmpty) {
    await capture(tester, boundary, name);
  }
  await mouse.removePointer();
  await tester.pumpWidget(const SizedBox());
}

void main() {
  setUpAll(loadFonts);

  testWidgets('1 menu settings scroll', (tester) async {
    await _shoot(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 380,
          height: 420,
          child: MenuSettingsScroll(child: Column(children: _rows(30))),
        ),
      ),
      const Size(380, 420),
      'scroll-overlay-1-menu-settings',
    );
  }, variant: _windows);

  testWidgets('2 appearance editor tools', (tester) async {
    await _shoot(
      tester,
      Stack(
        children: [
          OverlayWorkspaceFloatingTools(
            available: const Size(460, 640),
            editor: OverlayWorkspaceEditorState(),
            child: Column(children: _rows(30)),
          ),
        ],
      ),
      const Size(460, 640),
      'scroll-overlay-2-editor-tools',
    );
  }, variant: _windows);

  testWidgets('3 menu browser toolbar', (tester) async {
    final native = BrowserFake(), work = workspace();
    await _shoot(
      tester,
      MenuBrowserTool(call: native.call, workspace: work),
      const Size(520, 260),
      'scroll-overlay-3-browser-toolbar',
    );
  }, variant: _windows);

  testWidgets('4 menu chat history', (tester) async {
    final data = channel();
    data['rows'] = [
      for (var i = 0; i < 40; i++) {'title': 'Sender', 'detail': '消息 $i'},
    ];
    data['chat'] = {
      'status': 'idle',
      'revision': 0,
      'receipts': {},
      'messages': [
        for (var i = 0; i < 40; i++)
          {'self': i.isEven, 'time': '2026-09-23T18:20:00Z'},
      ],
    };
    await _shoot(
      tester,
      MenuChannelPanel(
        view: MenuFeatureView.parse(data),
        active: false,
        onAction: (_, _) {},
      ),
      const Size(640, 560),
      'scroll-overlay-4-chat-history',
      thumbAtBottom: true,
    );
  }, variant: _windows);
}
