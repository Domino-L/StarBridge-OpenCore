import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_menu_anchor.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_context_region.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_header_menu.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_steam_header.dart';

import '../../design_system/interaction/interaction_batch3at_test.dart'
    show projection;
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

/// Context menu batch 2, profile: the header's avatar-and-name block takes
/// the right-click entries its host provides; without a host scope (the
/// menu overlay) it has no right-click at all.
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

  final name = find.byKey(const Key('profile-steam-name'));
  // The fixture has no @handle: only 复制呼号 is offered (the handle entry
  // itself is the profile line's, tested with its visitor actions).
  final pilot = projection();

  testWidgets('own page: copy the callsign; no handle entry without one', (
    t,
  ) async {
    await _pump(
      t,
      const PersonalProfileHeaderMenu(
        entries: personalProfileCopyEntries,
        child: SizedBox.shrink(),
      ),
      pilot,
    );
    await _rightClick(t, t.getCenter(name));
    expect(find.text('复制呼号'), findsOneWidget);
    expect(find.text('复制 @handle'), findsNothing);
    await t.tap(find.text('复制呼号'));
    await t.pumpAndSettle();
    expect(clipboard, ['Synthetic pilot']);
  });

  testWidgets('no host scope (the menu overlay): no right-click menu', (
    t,
  ) async {
    await _pump(t, null, pilot);
    expect(find.byKey(const Key('profile-header-menu')), findsNothing);
    await _rightClick(t, t.getCenter(name));
    expect(find.text('复制呼号'), findsNothing);
  });

  testWidgets('visitor: no menu until the actions attach; entries are taken '
      'again as the menu opens', (t) async {
    final changes = ValueNotifier(0);
    addTearDown(changes.dispose);
    var label = 'first';
    var calls = 0;
    List<StarBridgeMenuEntry> entries(BuildContext _, Object _) {
      calls++;
      if (changes.value == 0) return const [];
      return [
        StarBridgeMenuEntry(
          id: 'probe',
          label: label,
          child: Text(label),
          onActivate: (_) {},
        ),
      ];
    }

    await _pump(
      t,
      PersonalProfileHeaderMenu(
        entries: entries,
        changes: changes,
        child: const SizedBox.shrink(),
      ),
      pilot,
    );
    await _rightClick(t, t.getCenter(name));
    expect(find.text('first'), findsNothing, reason: 'no actions yet');

    changes.value = 1; // the visitor actions attached
    await t.pumpAndSettle();

    label = 'second'; // e.g. a relation re-read since the last build
    final before = calls;
    await _rightClick(t, t.getCenter(name));
    expect(calls, greaterThan(before));
    expect(find.text('second'), findsOneWidget);
    expect(find.text('first'), findsNothing);
  });

  testWidgets('an entry chosen with Enter that opens a dialog leaves focus '
      'in the dialog, not on the header behind it', (t) async {
    final host = GlobalKey();
    List<StarBridgeMenuEntry> entries(BuildContext _, Object _) => [
      StarBridgeMenuEntry(
        id: 'dialog',
        label: 'dialog',
        child: const Text('dialog'),
        onActivate: (_) => showDialog<void>(
          context: host.currentContext!,
          barrierDismissible: false,
          builder: (_) => const Dialog(
            child: SizedBox(key: Key('dialog'), width: 100, height: 60),
          ),
        ),
      ),
    ];
    await _pump(
      t,
      PersonalProfileHeaderMenu(
        entries: entries,
        child: const SizedBox.shrink(),
      ),
      pilot,
      host: host,
    );
    FocusNode? avatar;
    for (var i = 0; i < 40 && avatar == null; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      final node = FocusManager.instance.primaryFocus;
      node?.context?.visitAncestorElements((element) {
        if (element.widget is StarBridgeContextRegion) {
          avatar = node;
          return false;
        }
        return true;
      });
    }
    expect(avatar, isNotNull, reason: 'Tab reaches the header context menu');
    await t.sendKeyDownEvent(LogicalKeyboardKey.shift);
    await t.sendKeyEvent(LogicalKeyboardKey.f10);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shift);
    await t.pumpAndSettle();
    expect(find.text('dialog'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    final dialog = ModalRoute.of(t.element(find.byKey(const Key('dialog'))));
    final focus = FocusManager.instance.primaryFocus!;
    expect(ModalRoute.of(focus.context!), same(dialog));
  });
}

/// The header alone, below [scope] (its child is replaced by the header).
Future<void> _pump(
  WidgetTester t,
  PersonalProfileHeaderMenu? scope,
  dynamic projection, {
  GlobalKey? host,
}) async {
  t.view.physicalSize = const Size(1440, 1000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final header = SingleChildScrollView(
    key: host,
    child: PersonalProfileSteamHeader(projection: projection, isSelf: true),
  );
  await t.pumpWidget(
    scopedApp(
      scope == null
          ? header
          : PersonalProfileHeaderMenu(
              entries: scope.entries,
              changes: scope.changes,
              child: header,
            ),
      InteractionSuite.standard,
    ),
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
