import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_row.dart';

import '../../design_system/interaction/interaction_batch3dl_test.dart'
    show Inbox, inboxHost;

/// Context menu batch 3: a notification row's right-click menu offers its
/// own actions and 复制内容. D574: the whole row is the click target (open +
/// read), so right-click on its text opens the same row menu.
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

  Finder card(String ref) => find
      .ancestor(
        of: find.text('Notice $ref'),
        matching: find.byType(NotificationInboxRow),
      )
      .first;
  Finder item(String id) => find.byKey(ValueKey('notification-menu-$id'));

  testWidgets('safety card: view account status and copy the text; the '
      'related-page card: open it; each marks the item read', (t) async {
    final inbox = Inbox();
    addTearDown(inbox.dispose);
    var safety = 0;
    final opened = <String>[];
    await t.pumpWidget(
      Actions(
        actions: {
          OpenDestinationIntent: CallbackAction<OpenDestinationIntent>(
            onInvoke: (intent) => opened.add(intent.route),
          ),
        },
        child: inboxHost(
          inbox,
          InteractionSuite.standard,
          safety: () => safety++,
        ),
      ),
    );
    await t.pumpAndSettle();

    // A blank part of the card (its top-right corner).
    Offset blank(String ref) => t.getTopRight(card(ref)) + const Offset(-6, 6);
    await _rightClick(t, blank('safety'));
    expect(item('safety'), findsOneWidget);
    expect(item('destination'), findsNothing);
    expect(item('copy'), findsOneWidget);
    await t.tap(item('copy'));
    await t.pumpAndSettle();
    expect(clipboard, ['Notice safety\nExact original body']);

    await _rightClick(t, blank('safety'));
    await t.tap(item('safety'));
    await t.pumpAndSettle();
    expect(safety, 1);
    expect(inbox.writes.expand((w) => w).map((i) => i.reference), ['safety']);

    await _rightClick(t, blank('rooms'));
    expect(item('safety'), findsNothing);
    await t.tap(item('destination'));
    await t.pumpAndSettle();
    expect(opened, ['/rooms/invitations']);
    expect(t.takeException(), isNull);
  });

  testWidgets('an open card menu stays with its notification when the list '
      'changes (R1 P2-1)', (t) async {
    final inbox = Inbox();
    addTearDown(inbox.dispose);
    final opened = <String>[];
    await t.pumpWidget(
      Actions(
        actions: {
          OpenDestinationIntent: CallbackAction<OpenDestinationIntent>(
            onInvoke: (intent) => opened.add(intent.route),
          ),
        },
        child: inboxHost(inbox, InteractionSuite.standard, safety: () {}),
      ),
    );
    await t.pumpAndSettle();
    await _rightClick(t, t.getTopRight(card('rooms')) + const Offset(-6, 6));
    expect(item('destination'), findsOneWidget);

    // A new notice arrives on top while the menu is open.
    inbox.items = [
      InboxItem(
        'fresh',
        'system',
        'normal',
        'Notice fresh',
        'New body',
        DateTime(2026, 2),
        false,
        'friend_requests',
        'Open',
        true,
      ),
      ...inbox.items,
    ];
    inbox.announce();
    await t.pumpAndSettle();

    expect(item('destination'), findsOneWidget);
    expect(item('safety'), findsNothing);
    await t.tap(item('destination'));
    await t.pumpAndSettle();
    expect(opened, ['/rooms/invitations'], reason: 'still the rooms notice');
  });

  testWidgets('right-click on the row text opens the row menu (D574)', (
    t,
  ) async {
    final inbox = Inbox();
    addTearDown(inbox.dispose);
    await t.pumpWidget(inboxHost(inbox, InteractionSuite.standard));
    await t.pumpAndSettle();
    await _rightClick(t, t.getCenter(find.text('Notice safety')));
    expect(item('copy'), findsOneWidget);
    expect(find.byKey(const Key('starbridge-text-menu')), findsNothing);
    await t.tap(item('copy'));
    await t.pumpAndSettle();
    expect(clipboard, ['Notice safety\nExact original body']);
  });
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
