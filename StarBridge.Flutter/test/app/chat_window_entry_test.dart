import 'package:starbridge_flutter/features/marketplace/marketplace_port.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/routing/chat_window_entry.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/features/common/user_avatar_menu.dart';
import 'package:starbridge_flutter/features/common/user_interaction.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_chat_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_controller.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_entry.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_page.dart';

import '../features/friends/social_layout_test.dart' show app, loadFonts;
import '../features/friends/user_interaction_test.dart' show MenuPort;
import '../features/marketplace/marketplace_test.dart' show FixturePort;
import '../features/marketplace/marketplace_trade_chat_view_test.dart'
    show ChatPort;

class _ContactPort extends ChatPort {
  @override
  Future<MarketRow> chat(String operation, [MarketRow input = const {}]) async {
    if (operation == 'openOrder' || operation == 'open') {
      calls.add((operation, input));
      return {
        'ref': input['ref'] ?? 'p1',
        'name': 'Trader',
        'state': 'trade',
        'orderNumber': input['orderNumber'],
      };
    }
    return super.chat(operation, input);
  }
}

class _Inbox extends NotificationInboxController {
  _Inbox() : super(null) {
    ready = true;
    items = [
      InboxItem(
        'trade-notice',
        'tradeChat',
        'normal',
        'Trade',
        '',
        DateTime(2026),
        true,
        'marketplace_chat',
        '',
        true,
      ),
    ];
  }
  @override
  Future<bool> refresh({bool quiet = false, bool reuseFresh = false}) async =>
      true;
}

void main() {
  setUpAll(loadFonts);
  for (final signedIn in [true, false]) {
    testWidgets(
      'avatar DM opens its conversation only when signed in=$signedIn',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
        final users = MenuPort();
        addTearDown(users.changes.close);
        final chrome = InMemoryShellChrome(
          initial: InMemoryShellChrome.connectedProjection.copyWith(
            accountSignedIn: signedIn,
          ),
        );
        final opened = <OpenChatWindowIntent>[];
        final navigation = UserPageNavigation()
          ..open = (_, _, _) async {
            fail('DM must not open a main-window page');
          };
        await tester.pumpWidget(
          app(
            ChatWindowScope(
              chrome: chrome.projection,
              openWindow: (i) async => opened.add(i),
              child: UserInteractionScope(
                navigation: navigation,
                port: users,
                child: const Center(
                  child: UserAvatarMenu(
                    name: 'Peer',
                    target: UserTarget('friend', 'peer'),
                    child: SizedBox.square(dimension: 48),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byType(UserAvatarMenu),
          buttons: kSecondaryButton,
        );
        await tester.pumpAndSettle();
        final button = find.byKey(
          const ValueKey<Object>('avatar-send-message'),
        );
        expect(
          tester.widget<MenuItemButton>(button).onPressed != null,
          signedIn,
        );
        if (signedIn) {
          await tester.tap(button);
          await tester.pumpAndSettle();
          expect(opened.single.target?.ref, users.row!.chatTargetRef);
        } else {
          expect(find.text('登录后可以聊天'), findsOneWidget);
          expect(opened, isEmpty);
        }
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'notification trade jump is window-only signedIn=$signedIn',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
        final inbox = _Inbox();
        addTearDown(inbox.dispose);
        final opened = <OpenChatWindowIntent>[];
        await tester.pumpWidget(
          app(
            ChatWindowScope(
              reasonKey: signedIn ? null : 'socialWindow.chatSignInRequired',
              openWindow: (i) async => opened.add(i),
              child: NotificationInboxPage(controller: inbox),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final button = find.byKey(
          const ValueKey(('notification-destination', 'trade-notice')),
        );
        if (signedIn) {
          await tester.tap(button);
          await tester.pumpAndSettle();
          expect(opened.single.trade, isTrue);
        } else {
          expect(find.text('登录后可以聊天'), findsWidgets);
          await ChatWindowScope.open(
            tester.element(find.byType(NotificationInboxPage)),
            const OpenChatWindowIntent(trade: true),
          );
          expect(opened, isEmpty);
        }
        await tester.pumpWidget(const SizedBox());
      },
    );

    for (final order in [false, true]) {
      testWidgets(
        'trade contact order=$order keeps target signedIn=$signedIn',
        variant: TargetPlatformVariant.only(TargetPlatform.windows),
        (tester) async {
          final port = _ContactPort();
          final chat = MarketplaceChatController(port);
          final market = MarketplaceController(FixturePort())..tradeChat = chat;
          addTearDown(market.dispose);
          addTearDown(chat.dispose);
          addTearDown(port.pushes.close);
          market.openDestination = (_) =>
              fail('No main-window chat navigation');
          final opened = <OpenChatWindowIntent>[];
          await tester.pumpWidget(
            app(
              ChatWindowScope(
                reasonKey: signedIn ? null : 'socialWindow.chatSignInRequired',
                openWindow: (i) async => opened.add(i),
                child: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => order
                        ? contactOrderOwner(context, market, {
                            'orderNumber': 'order-1',
                            'itemsName': 'Cargo',
                          })
                        : messageTradeCounterparty(context, market, {
                            'counterpartyChat': 'p1',
                          }),
                    child: const Text('contact'),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('contact'));
          await tester.pumpAndSettle();
          if (signedIn) {
            expect(opened.single.trade, isTrue);
            expect(chat.pendingRef, isNotNull);
            if (order) expect(chat.attachment?.orderNumber, 'order-1');
          } else {
            expect(opened, isEmpty);
            expect(port.calls, isEmpty);
          }
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }

  for (final (locale, reason) in const [
    (Locale('zh', 'CN'), '登录后可以聊天'),
    (Locale('zh', 'TW'), '登入後可以聊天'),
    (Locale('en'), 'Sign in to chat'),
  ]) {
    testWidgets(
      'signed-out chat reason $locale is localized and blocks stale callbacks',
      (tester) async {
        var opened = 0;
        await tester.pumpWidget(
          MaterialApp(
            locale: locale,
            supportedLocales: AppStrings.supportedLocales,
            localizationsDelegates: const [
              AppStringsDelegate(),
              ...GlobalMaterialLocalizations.delegates,
            ],
            home: ChatWindowScope(
              reasonKey: 'socialWindow.chatSignInRequired',
              openWindow: (_) async {
                opened++;
              },
              child: Builder(
                builder: (context) => TextButton(
                  onPressed: () => ChatWindowScope.open(context),
                  child: Text(ChatWindowScope.disabledReason(context)!),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text(reason), findsOneWidget);
        await tester.tap(find.text(reason));
        expect(opened, 0);
      },
    );
  }
}
