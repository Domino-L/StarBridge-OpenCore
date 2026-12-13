import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_menu_anchor.dart';
import 'package:starbridge_flutter/features/common/organization_member_board.dart';
import 'package:starbridge_flutter/features/common/organization_member_row.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

/// Context menu step 3: organization and main-fleet member rows share one
/// right-click menu (profile, copy, then manage rows), and add a Tab stop
/// only when nothing in the row can take focus.
void main() {
  late List<String> clipboard;
  setUp(() {
    clipboard = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard.add((call.arguments as Map)['text'] as String);
          }
          return null;
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null),
  );

  testWidgets('right-click on a member row: profile and copy first, manage '
      'rows after a divider, red actions last', (t) async {
    final log = <String>[];
    await _pump(t, _row(log: log));
    final row = t.getRect(find.byKey(const Key('row')));
    await _rightClick(t, row.topLeft + const Offset(300, 12));

    expect(find.text('查看资料'), findsOneWidget);
    expect(find.text('复制呼号'), findsOneWidget);
    expect(find.text('复制游戏 ID'), findsOneWidget);
    double top(String text) => t.getRect(find.text(text)).top;
    expect(top('复制呼号'), lessThan(top('更改身份…')));
    expect(top('更改身份…'), lessThan(top('移除成员…')));

    await t.tap(find.text('复制游戏 ID'));
    await t.pumpAndSettle();
    expect(clipboard, ['beichen']);

    await _rightClick(t, row.topLeft + const Offset(300, 12));
    await t.tap(find.text('查看资料'));
    await t.pumpAndSettle();
    expect(log, ['profile']);
  });

  testWidgets('no game ID item when it equals the callsign; no menu without '
      'entries', (t) async {
    await _pump(
      t,
      Column(
        children: [
          _row(callsign: 'same', gameId: 'same'),
          _row(key: 'plain', entries: false),
        ],
      ),
    );
    await _rightClick(t, t.getCenter(find.byKey(const Key('row'))));
    expect(find.text('复制呼号'), findsOneWidget);
    expect(find.text('复制游戏 ID'), findsNothing);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    await _rightClick(t, t.getCenter(find.byKey(const Key('plain'))));
    expect(find.text('复制呼号'), findsNothing);
  });

  testWidgets('a row with a focusable button adds no Tab stop and the menu '
      'key works from that button', (t) async {
    await _pump(
      t,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton(onPressed: () {}, child: const Text('before')),
          _row(button: true),
          TextButton(onPressed: () {}, child: const Text('after')),
        ],
      ),
    );
    bool focused(String text) => Focus.of(t.element(find.text(text))).hasFocus;
    Focus.of(t.element(find.text('before'))).requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(focused('⋯'), isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(focused('after'), isTrue, reason: 'no extra stop for the row');

    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await t.pumpAndSettle();
    expect(find.text('复制呼号'), findsOneWidget);
  });

  testWidgets('a row with nothing focusable keeps one Tab stop of its own '
      'so the keyboard can open the menu', (t) async {
    await _pump(
      t,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton(onPressed: () {}, child: const Text('before')),
          _row(),
          TextButton(onPressed: () {}, child: const Text('after')),
        ],
      ),
    );
    Focus.of(t.element(find.text('before'))).requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(Focus.of(t.element(find.text('after'))).hasFocus, isFalse);
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.f10);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.pumpAndSettle();
    expect(find.text('复制呼号'), findsOneWidget);
  });

  testWidgets("screen readers keep the row's own buttons as separate nodes", (
    t,
  ) async {
    final semantics = t.ensureSemantics();
    await _pump(t, _row(button: true));
    // Merged into the row, "⋯" would only be part of the row's label.
    expect(find.bySemanticsLabel('⋯'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets("a real '⋯' menu inside the row takes focus and Esc closes "
      'it; the row menu and the button menu are never open together', (
    t,
  ) async {
    final dots = Builder(
      builder: (context) => StarBridgeMenuAnchor(
        semanticLabel: '操作',
        entries: [
          StarBridgeMenuEntry(
            id: 'dots-item',
            label: '更改身份…',
            child: const Text('点出来的'),
            onActivate: (_) {},
          ),
        ],
        builder: (context, controller, focus, toggle) => TextButton(
          key: const Key('dots'),
          focusNode: focus,
          onPressed: () => toggle(InteractionSource.pointer),
          child: const Text('⋯'),
        ),
      ),
    );
    await _pump(t, _row(actionsWidget: dots));

    await t.tap(find.byKey(const Key('dots')));
    await t.pumpAndSettle();
    expect(find.text('点出来的'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.text('点出来的'), findsNothing, reason: 'Esc reaches it');

    await t.tap(find.byKey(const Key('dots')));
    await t.pumpAndSettle();
    final row = t.getRect(find.byKey(const Key('row')));
    await _rightClick(t, row.topLeft + const Offset(400, 12));
    expect(find.text('复制呼号'), findsOneWidget);
    expect(find.text('点出来的'), findsNothing);

    await t.tap(find.byKey(const Key('dots')));
    await t.pumpAndSettle();
    expect(find.text('点出来的'), findsOneWidget);
    expect(find.text('复制呼号'), findsNothing);
  });
}

Widget _row({
  String key = 'row',
  bool entries = true,
  bool button = false,
  Widget? actionsWidget,
  String callsign = '北辰',
  String gameId = 'beichen',
  List<String>? log,
}) => Builder(
  builder: (context) => OrganizationMemberRow(
    key: Key(key),
    columns: const OrganizationMemberColumns.all(),
    roleLabel: '角色',
    showActions: button || actionsWidget != null,
    entry: OrganizationMemberEntry(
      reference: key,
      role: '成员',
      identity: Text(callsign),
      actions:
          actionsWidget ??
          (button
              ? TextButton(onPressed: () {}, child: const Text('⋯'))
              : null),
      contextLabel: '成员操作',
      contextEntries: !entries
          ? const []
          : [
              ...organizationMemberEntries(
                context,
                reference: key,
                openProfile: () => log?.add('profile'),
                callsign: callsign,
                gameId: gameId,
              ),
              StarBridgeMenuEntry(
                id: 'assign-$key',
                label: '更改身份…',
                group: 'manage',
                child: const Text('更改身份…'),
                onActivate: (_) {},
              ),
              StarBridgeMenuEntry(
                id: 'remove-$key',
                label: '移除成员…',
                group: 'danger',
                tone: StarBridgeMenuTone.danger,
                child: const Text('移除成员…'),
                onActivate: (_) {},
              ),
            ],
    ),
  ),
);

Future<void> _pump(WidgetTester t, Widget child) async {
  t.view.physicalSize = const Size(1400, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    scopedApp(SizedBox(width: 1200, child: child), InteractionSuite.standard),
  );
  await t.pumpAndSettle();
}

Future<void> _rightClick(WidgetTester t, Offset at) async {
  final gesture = await t.startGesture(
    at,
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryMouseButton,
  );
  await gesture.up();
  await t.pumpAndSettle();
}
