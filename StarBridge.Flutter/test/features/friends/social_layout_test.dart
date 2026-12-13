import 'dart:io';

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/direct_messages/chat_message_bubble.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_page.dart';
import 'package:starbridge_flutter/features/direct_messages/example_direct_messages.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skin.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skin_source.dart';
import 'package:starbridge_flutter/features/direct_messages/chat_avatar.dart';
import 'package:starbridge_flutter/features/party_rooms/room_chat_module.dart';
import 'package:starbridge_flutter/features/party_rooms/room_chat_panel.dart';
import 'package:starbridge_flutter/features/party_rooms/example_room_chat.dart';
import 'package:starbridge_flutter/features/party_rooms/room_tag_picker.dart';
import 'package:starbridge_flutter/features/party_rooms/room_tag_catalog.dart';
import 'package:starbridge_flutter/features/party_rooms/room_tag_colors.dart';
import 'package:starbridge_flutter/features/party_rooms/room_activity_page.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';
import 'package:starbridge_flutter/features/party_rooms/example_party_rooms_adapter.dart';

Widget app(Widget child, [AppearanceMode mode = AppearanceMode.dark]) =>
    MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      supportedLocales: AppStrings.supportedLocales,
      localizationsDelegates: const [
        AppStringsDelegate(),
        ...GlobalMaterialLocalizations.delegates,
      ],
      theme: buildStarBridgeTheme(
        FutureRestraintStyle.resolve(mode),
        const Locale('zh', 'CN'),
      ),
      home: Scaffold(body: child),
    );
void size(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

File chatVisualFile(String fallback) {
  final root = Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'];
  if (root == null || root.isEmpty) return File(fallback);
  const menu = bool.fromEnvironment('STARBRIDGE_ENABLE_MENU_OVERLAY');
  final mode = menu ? 'menu-on' : 'menu-off';
  return File('$root/$mode/${fallback.split('/').last}');
}

Future<void> capture(WidgetTester tester, GlobalKey key, String name) async {
  if (Platform.environment['STARBRIDGE_CAPTURE_SOCIAL'] != '1') return;
  await tester.pumpAndSettle();
  await tester.runAsync(() async {
    final image =
        await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary)
            .toImage();
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = chatVisualFile('build/reviews/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> loadFonts() async {
  for (final font in {
    'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
    'Source Sans 3': 'assets/fonts/SourceSans3VF-Upright.ttf',
    'Saira': 'assets/fonts/Saira-VF.ttf',
    'Rajdhani': 'assets/fonts/Rajdhani-SemiBold.ttf',
    'Source Han Sans CN': 'assets/fonts/SourceHanSansCN-VF.ttf',
  }.entries) {
    await (FontLoader(font.key)..addFont(rootBundle.load(font.value))).load();
  }
}

const fixtureChatSkin = ChatBubbleSkin(
  ownFill: Color(0xff123456),
  ownBorder: Color(0xff234567),
  otherFill: Color(0xff345678),
  otherBorder: Color(0xff456789),
  timeColor: Color(0xffbcddef),
);

ChatBubbleSkinSource fixtureSkinSource(String senderRef) =>
    ChatBubbleSkinSource(
      lookup: (refs) async => {
        if (refs.contains(senderRef))
          senderRef: (itemId: 'fixture-skin', version: 1),
      },
      resolve: (id, _) => id == 'fixture-skin' ? fixtureChatSkin : null,
    );

void expectMessageSkin(
  WidgetTester tester,
  String text,
  ChatBubbleSkin? expected,
) {
  final finder = find.ancestor(
    of: find.text(text),
    matching: find.byType(ChatMessageBubble),
  );
  final bubble = tester.widget<ChatMessageBubble>(finder);
  expect(bubble.skin, expected);
  final skin = expected ?? ChatBubbleSkin.of(tester.element(finder));
  final decoration = skin.decoration(
    mine: !bubble.incoming,
    first: !bubble.continued,
  );
  expect(
    find.descendant(
      of: finder,
      matching: find.byWidgetPredicate(
        (w) => w is Container && w.decoration == decoration,
      ),
    ),
    findsOneWidget,
  );
}

void main() {
  setUpAll(() async {
    if (Platform.environment['STARBRIDGE_CAPTURE_SOCIAL'] == '1') {
      await loadFonts();
    }
  });
  testWidgets('direct conversation preserves received and own bubble skins', (
    tester,
  ) async {
    size(tester, const Size(880, 720));
    final port = ExampleDirectMessages();
    final peer = (await port.directory()).first;
    final source = fixtureSkinSource(peer.ref);
    addTearDown(source.dispose);
    await tester.pumpWidget(
      app(
        ChatBubbleSkinSourceScope(
          source: source,
          selfRef: 'fixture-direct-self',
          child: DirectMessagesPage(
            createPort: () => port,
            initialConversation: peer,
            onBack: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(DirectMessagesPage), findsOneWidget);
    expect(find.byType(ChatMessageBubble), findsWidgets);
    expect(
      find.descendant(
        of: find.byType(ChatMessageBubble),
        matching: find.text('这是会话历史示例 60'),
      ),
      findsOneWidget,
    );
    expectMessageSkin(tester, '这是会话历史示例 59', fixtureChatSkin);
    expectMessageSkin(tester, '这是会话历史示例 60', null);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'notification actions stay inside cards at desktop and narrow widths',
    (tester) async {
      final module = PartyRoomsModule(ExamplePartyRoomsAdapter());
      await module.selectPreviewScene('host');
      for (final width in [1200.0, 390.0]) {
        size(tester, Size(width, 800));
        final key = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: key,
            child: app(RoomActivityPage(module: module)),
          ),
        );
        await tester.pumpAndSettle();
        final actions = find.widgetWithText(OutlinedButton, '前往房间');
        expect(actions, findsNWidgets(2));
        for (final action in actions.evaluate()) {
          final button = find.byWidget(action.widget);
          final card = find.ancestor(of: button, matching: find.byType(Card));
          expect(card, findsOneWidget);
          expect(
            tester.getRect(card).contains(tester.getCenter(button)),
            isTrue,
          );
        }
        expect(
          find.ancestor(
            of: find.widgetWithText(TextButton, '刷新房间'),
            matching: find.byType(Card),
          ),
          findsNothing,
        );
        await capture(tester, key, 'notifications-contained-${width.toInt()}');
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox());
      module.dispose();
    },
  );

  testWidgets(
    'room chat shares private bubbles with avatar sides and attachment action',
    (tester) async {
      size(tester, const Size(1000, 720));
      final module = RoomChatModule(
        ExampleRoomChat(),
        interval: const Duration(hours: 1),
      );
      module.setRoom('example');
      final source = fixtureSkinSource('fixture-room-self');
      addTearDown(source.dispose);
      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: app(
            ChatBubbleSkinSourceScope(
              source: source,
              selfRef: 'fixture-room-self',
              child: RoomChatPanel(module: module),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final bubbles = tester
          .widgetList<ChatMessageBubble>(find.byType(ChatMessageBubble))
          .toList();
      expect(bubbles.map((b) => b.incoming), [true, false]);
      expectMessageSkin(tester, '欢迎加入房间，出发前请确认路线。', null);
      expectMessageSkin(tester, '收到，准备好后在这里回复。', fixtureChatSkin);
      for (final b in bubbles) {
        final bubble = find.byKey(b.key!);
        final avatar = find.descendant(
          of: bubble,
          matching: find.byType(ChatAvatar),
        );
        final text = find.descendant(
          of: bubble,
          matching: find.byType(SelectableText),
        );
        expect(avatar, findsOneWidget);
        expect(
          tester.getCenter(avatar).dx < tester.getCenter(text).dx,
          b.incoming,
        );
      }
      await capture(tester, key, 'room-chat-blue-layout');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      module.dispose();
    },
  );
  testWidgets(
    'tag picker is draft-only, hierarchical and independently colored',
    (tester) async {
      size(tester, const Size(1200, 800));
      Set<String>? result;
      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: app(
            Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  result = await showRoomTagPicker(
                    context,
                    options: RoomTagCatalog.exampleOptions,
                    selected: {'combat'},
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      for (final id in ['combat', 'pve', 'pve_bounty']) {
        await tester.tap(find.byKey(ValueKey('browse-tag-$id')));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(const Key('room-tag-add-current')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('selected-tag-combat')), findsNothing);
      expect(find.byKey(const Key('selected-tag-pve_bounty')), findsOneWidget);
      final context = tester.element(find.byType(AlertDialog));
      expect(
        roomTagColors(context, 'pve_bounty').foreground,
        isNot(FutureRestraintStyle.resolve(AppearanceMode.dark).colors.accent),
      );
      expect(
        roomTagColors(context, 'industry').foreground,
        isNot(roomTagColors(context, 'pve_bounty').foreground),
      );
      await capture(tester, key, 'room-tag-picker');
      expect(result, isNull);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(result, isNull);
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('selected-tag-combat')), findsOneWidget);
      await tester.tap(find.byKey(const Key('room-tags-confirm')));
      await tester.pumpAndSettle();
      expect(result, {'combat'});
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  test('blue accent changes do not recolor semantic domains and meet text contrast', () {
    for (final mode in AppearanceMode.values) {
      final tokens = FutureRestraintStyle.resolve(mode), colors = tokens.colors;
      final a = colors.accent.computeLuminance(),
          b = colors.onAccent.computeLuminance();
      expect(
        ((a > b ? a : b) + .05) / ((a > b ? b : a) + .05),
        greaterThan(4.5),
      );
      expect(colors.accent, isNot(tokens.domainColors.airCombat.foreground));
      expect(colors.accent, isNot(colors.danger));
      expect(tokens.surfaces.selected.fill, colors.accentSoft);
    }
  });
}
