import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart'
    hide AttentionBadgePalette;
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/app/feature_registry.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_bridge_style.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_overlay_frame.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_organization_sidebar.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_organization_view.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/shell_layout_mode.dart';
import 'package:starbridge_flutter/app/shell/widgets/attention_badge.dart';
import 'package:starbridge_flutter/app/shell/widgets/navigation_item.dart';
import 'package:starbridge_flutter/app/shell/widgets/top_bar_actions.dart';
import 'package:starbridge_flutter/design_system/styles/attention_badge_palette.dart';
import 'package:starbridge_flutter/features/communities/community_section_navigation.dart';
import 'package:starbridge_flutter/features/direct_messages/chat_window_list_style.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_row.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_parts.dart';
import 'package:starbridge_flutter/shared/trade_chat_slot.dart';

import '../features/friends/social_layout_test.dart' show app;

// Inspect the decoration on the render object that actually paints the badge.
void expectPaintedRed(WidgetTester tester, Finder scope) {
  final paints = find.descendant(
    of: scope,
    matching: find.byType(DecoratedBox),
    matchRoot: true,
  );
  final backgrounds = tester
      .renderObjectList<RenderDecoratedBox>(paints)
      .map((box) => box.decoration)
      .map(
        (decoration) => switch (decoration) {
          BoxDecoration(:final color) => color,
          ShapeDecoration(:final color) => color,
          _ => null,
        },
      );
  expect(backgrounds, contains(AttentionBadgePalette.background));
}

void main() {
  final count = ValueNotifier(12);
  final descriptor = FeatureDescriptor(
    id: 'messages',
    route: '/messages',
    labelKey: 'navigation.messages',
    descriptionKey: 'navigation.messages',
    icon: StarBridgeIconSemantic.messages,
    navigationRegion: NavigationRegion.primary,
    order: 0,
    attentionCount: count,
    buildDestination: (_) => const SizedBox(),
  );
  tearDownAll(count.dispose);
  final surfaces = <String, Widget>{
    'AttentionCount': const AttentionCount(count: 12),
    'AttentionIconBadge': const AttentionIconBadge(
      count: 12,
      child: Icon(Icons.mail),
    ),
    'AttentionBadge': const AttentionBadge(count: 12, child: Text('Messages')),
    'chat window list count': const ChatWindowUnreadCount(12),
    'trade conversation count': const TradeChatCount(12),
    'trade group switch count': TradeChatGroupSwitch(
      trade: true,
      unread: count,
      onChanged: (_) {},
    ),
    for (final compact in [false, true])
      'package side nav compact=$compact': StarBridgeInteractionRegion(
        child: SuiteSideNav(
          home: const SideNavItem(id: 'home', label: '首页', icon: Icons.home),
          primary: const [
            SideNavSection(
              items: [
                SideNavItem(
                  id: 'messages',
                  label: '消息',
                  icon: Icons.mail,
                  badge: 12,
                ),
              ],
            ),
          ],
          personal: const [],
          selectedId: 'messages',
          compact: compact,
          onSelect: (_, _) {},
        ),
      ),
    for (final mode in ShellLayoutMode.values)
      'navigation item $mode': SizedBox(
        width: mode == ShellLayoutMode.iconOnly ? 56 : 240,
        child: ShellNavigationItem(
          descriptor: descriptor,
          mode: mode,
          selected: false,
          onPressed: () {},
          onKeyboardPressed: () {},
          onPrevious: () {},
          onNext: () {},
        ),
      ),
    'top bar button': TopBarActions(
      descriptors: [descriptor],
      accountMenuDestinations: const [],
      projection: InMemoryShellChrome.disconnectedProjection,
      mode: ShellLayoutMode.compact,
      onSelect: (_) {},
      onAccountLogin: () {},
      onAccountLogout: () {},
      onAccountIssueAction: () {},
    ),
    'menu overlay badge': const BridgeBadge('12'),
    'menu toolbar unread dot': MenuOverlayFrame(
      contextLabel: '聊天',
      returnLabel: '返回',
      settingsLabel: '设置',
      onReturn: () {},
      tools: [
        MenuOverlayTool(
          id: 'messages',
          label: '消息',
          icon: StarBridgeIconSemantic.messages,
          hasUnread: true,
          onActivate: () {},
        ),
      ],
    ),
    // D637 retired FriendMessageAction and NotificationInboxRail. Active chat
    // counts and notification row dots remain covered by their actual widgets.
    for (final compact in [false, true])
      'notification unread dot compact=$compact': NotificationInboxRow(
        title: '通知',
        body: '消息',
        categoryLabel: '社交',
        categoryColor: Colors.blue,
        categoryIcon: StarBridgeIconSemantic.friends,
        time: '12:00',
        unread: true,
        actions: const [],
        compact: compact,
      ),
    'group/org section badge': CommunitySectionNavigation(
      sections: const {'chat': true},
      selected: 'chat',
      chatUnreadCount: 12,
      onSelected: (_) {},
    ),
    'menu org sidebar badge': MenuOrganizationSidebar(
      items: const [
        MenuOrganizationNavigationItem('群', '消息', '', null, 'group', 12, false),
      ],
      onSelect: (_) {},
      busy: false,
    ),
  };
  for (final surface in surfaces.entries) {
    testWidgets('${surface.key} paints the shared unread red', (tester) async {
      await tester.pumpWidget(
        app(
          Center(
            child: SizedBox(
              width: 700,
              height: 400,
              child: Center(child: surface.value),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final dots = find.byKey(const Key('notification-unread-dot'));
      if (dots.evaluate().isNotEmpty) {
        final painted = tester.renderObject<RenderDecoratedBox>(
          find.descendant(of: dots, matching: find.byType(DecoratedBox)),
        );
        expect(
          (painted.decoration as BoxDecoration).color,
          AttentionBadgePalette.background,
        );
      } else if (surface.key.startsWith('package side nav') ||
          surface.key.startsWith('trade ') ||
          surface.key == 'menu toolbar unread dot') {
        expectPaintedRed(tester, find.byWidget(surface.value));
      } else {
        final badge = find.byType(
          surface.value is ChatWindowUnreadCount
              ? ChatWindowUnreadCount
              : AttentionCount,
        );
        expect(badge, findsWidgets);
        for (final element in badge.evaluate()) {
          expectPaintedRed(tester, find.byWidget(element.widget));
        }
      }
      expect(tester.takeException(), isNull);
    });
  }
}
