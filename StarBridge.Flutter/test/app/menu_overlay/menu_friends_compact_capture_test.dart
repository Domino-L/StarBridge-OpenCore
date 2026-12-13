import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/friends_window/friends_window_app.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_preview.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friend_row.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_view.dart';

import '../../features/friends/social_layout_test.dart'
    show app, size, capture, loadFonts;
import '../friends_window/friends_window_app_test.dart' show snapshot;

/// The in-game menu friends tool and the top-bar friends window render the
/// same compact panel from the same roster (D638 follow-up).
void main() {
  setUpAll(loadFonts);

  testWidgets(
    'menu friends tool shows the compact panel of the top-bar window',
    (tester) async {
      final view = MenuFriendsView.parse(snapshot()['view']);
      size(tester, const Size(1600, 900));
      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: app(
            MenuBridgePreview(
              visible: true,
              onDismiss: () {},
              friends: view,
              onFriendsAction: (_, _, _) {},
              onCommsAction: (_, _) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('menu-tool-friends')));
      await tester.pumpAndSettle();
      final panel = find.byKey(const ValueKey('menu-panel-friends'));
      expect(panel, findsOneWidget);
      expect(
        find.descendant(of: panel, matching: find.byType(MenuFriendsPanel)),
        findsOneWidget,
      );
      for (final name in const ['北辰', '白鸦', '回声', '长夜']) {
        expect(
          find.descendant(of: panel, matching: find.text(name)),
          findsWidgets,
        );
      }
      // The shared compact roster: one-line rows about 34 px tall.
      final row = find.descendant(
        of: panel,
        matching: find.byType(MenuFriendRow),
      );
      expect(row, findsWidgets);
      expect(tester.getSize(row.first).height, lessThanOrEqualTo(36));
      // The menu keeps its full controls: account search and refresh work
      // here; the small window's open-in-main bar is not used.
      expect(
        find.byKey(const ValueKey('friends-account-search')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('friends-add-main')), findsNothing);
      // The offline toggle is an icon, never a font-dependent text arrow.
      expect(
        find.byKey(const ValueKey('friends-offline-open')),
        findsOneWidget,
      );
      expect(find.text('离线 · 2'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capture(tester, key, 'd638-compact-menu-friends');
    },
  );

  testWidgets('top-bar friends window shows the same roster', (tester) async {
    const channel = MethodChannel('starbridge/friends-surface');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'ready' ? snapshot() : true,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    size(tester, const Size(300, 640));
    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(key: key, child: const FriendsWindowApp()),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MenuFriendsPanel), findsOneWidget);
    // The offline toggle is an icon, never a font-dependent text arrow.
    expect(find.byKey(const ValueKey('friends-offline-open')), findsOneWidget);
    expect(find.text('离线 · 2'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await capture(tester, key, 'd638-compact-window-friends');
    await tester.pumpWidget(const SizedBox());
  });
}
