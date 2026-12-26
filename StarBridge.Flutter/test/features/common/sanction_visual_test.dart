import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_controls.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_session.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_view.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/features/common/sanction.dart';
import 'package:starbridge_flutter/features/common/sanction_notice.dart';
import 'package:starbridge_flutter/features/communities/community_chat_controller.dart';
import 'package:starbridge_flutter/features/communities/community_chat_panel.dart';
import 'package:starbridge_flutter/features/communities/community_chat_send_port.dart';
import 'package:starbridge_flutter/features/communities/community_directory_details.dart';
import 'package:starbridge_flutter/features/communities/community_directory_models.dart';
import 'package:starbridge_flutter/features/friends/friends_module.dart';
import 'package:starbridge_flutter/features/party_rooms/example_party_rooms_adapter.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';
import 'package:starbridge_flutter/features/party_rooms/room_action_dialogs.dart';
import 'package:starbridge_flutter/features/party_rooms/room_commands.dart';

import '../../_support/restricted_files.dart';
import '../../app/menu_overlay/menu_friend_commands_test.dart' as friends;
import '../../design_system/interaction/interaction_batch3dp_visual_test.dart'
    show loadVisualFonts;
import '../communities/community_chat_controller_test.dart' show FakeChat;
import '../party_rooms/room_commands_test.dart' show CommandPort;
import 'sanction_notice_test.dart' show locales, permanentCopy, restriction, reviewApp, until;

Future<Widget> _friendWindow(WidgetTester tester, String scene, String name) async {
  final port = friends.CommandPort();
  final views = <Map<String, Object?>>[];
  final session = MenuFriendsSession(port, views.add)..show(true);
  MenuFriendsView current() => MenuFriendsView.parse(jsonEncode(views.last));
  try {
    friends.answer(port, friends.directory('friend'));
    await tester.pump();
    session.act('search', '', name);
    friends.answer(port, friends.directory('none', query: name));
    await tester.pump();
    session.act('run', current().rows.single.key!, 'send');
    final write = port.writes.single;
    expect(write.action, 'send');
    // Local friends.execute payload after the host maps a 403 to forbidden.
    final body = <String, Object?>{
      'schemaVersion': 1,
      'status': 'rejected',
      'error': 'forbidden',
      if (scene == 'friend-add')
        'sanction': {'restrictionType': 'social_restriction', 'expiresAt': until},
      if (scene == 'account-permanent')
        'sanction': {'restrictionType': 'account_restriction', 'expiresAt': null},
    };
    write.result.complete(FriendCommandResult(
      body['status']! as String,
      error: body['error']! as String,
      sanction: Sanction.fromResult(body),
    ));
    await tester.pump();
    if (scene == 'd1395-friend-refresh') {
      session.act('section', '', 'friends');
      await tester.pump();
      expect(current().section, 'friends');
    }
    final view = current();
    expect(view.feedback, 'rejected');
    expect(view.requiresRefresh, isTrue);
    return SizedBox(
      width: 490,
      height: 640,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: MenuFriendsPanel(
            embedded: true,
            inWindow: true,
            view: view,
            onClose: () {},
            onAction: (_, _, _) {},
          ),
        ),
      ),
    );
  } finally {
    session.dispose();
  }
}

void _checkFrame(WidgetTester tester, GlobalKey boundary, BuildContext context, String scene) {
  final frame = find.byKey(boundary);
  void visible(Finder target) {
    final inside = find.descendant(of: frame, matching: target);
    expect(inside, findsOneWidget);
    final rect = tester.getRect(inside);
    expect(rect.isEmpty, isFalse);
    expect(rect.intersect(tester.getRect(frame)), rect);
    expect(inside.hitTestable(), findsOneWidget);
  }

  final notice = find.byType(SanctionNotice);
  final appeal = find.byKey(const Key('sanction-appeal'));
  final strings = AppStrings.of(context);
  if (scene == 'missing-expiry-075' || scene == 'd1395-friend-refresh') {
    visible(find.byKey(const ValueKey('friends-refresh-')));
    expect(notice, findsNothing);
    expect(appeal, findsNothing);
    visible(find.descendant(
      of: find.byType(MenuFriendsPanel),
      matching: find.text(strings.text('menu.overlay.friends.rejected')),
    ));
    return;
  }
  final expected = switch (scene) {
    'account-permanent' => restriction('account_restriction', date: null),
    'd1395-chat-permanent' => restriction('chat_mute', date: null),
    'chat-mute' => restriction('chat_mute'),
    'room-create' || 'd1395-room-top' => restriction('room_creation_restriction'),
    'fleet-apply' => restriction('fleet_participation_restriction'),
    _ => restriction('social_restriction'),
  };
  final actual = tester.widget<SanctionNotice>(notice).sanction;
  expect(actual.type, expected.type);
  expect(actual.expiresAt, expected.expiresAt);
  final message = sanctionMessage(context, expected);
  if (expected.expiresAt case final expiry?) {
    expect(message, contains(MaterialLocalizations.of(context).formatShortDate(expiry.toLocal())));
  } else {
    final copy = permanentCopy[expected.type]!;
    expect(message, switch (Localizations.localeOf(context).toLanguageTag()) {
      'zh-CN' => copy.$1,
      'zh-TW' => copy.$2,
      _ => copy.$3,
    });
  }
  visible(find.descendant(of: notice, matching: find.text(message)));
  visible(appeal);
  expect(tester.getTopLeft(appeal).dy, greaterThanOrEqualTo(tester.getBottomLeft(find.text(message)).dy));
  final button = find.descendant(of: notice, matching: find.byType(StarBridgeActionButton));
  expect(tester.widget<StarBridgeActionButton>(button).kind, StarBridgeActionKind.secondary);
  expect(find.descendant(
    of: button,
    matching: find.text(strings.text('settings.capability.accountSafety.title')),
  ), findsOneWidget);
}

Future<void> _room(WidgetTester tester, BuildContext context, String name) async {
  final port = CommandPort();
  final example = ExamplePartyRoomsAdapter();
  port.result = await example.read();
  await example.close();
  port.pendingCommand.complete(RoomCommandResult(
    'rejected', error: 'forbidden', sanction: restriction('room_creation_restriction'),
  ));
  final module = PartyRoomsModule(port);
  addTearDown(module.dispose);
  await module.refresh();
  if (!context.mounted) throw StateError('Missing room host');
  final submit = roomActionText(context, 'create');
  unawaited(createRoomDialog(context, module));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('room-create-title')), name);
  final choose = find.byKey(const Key('room-choose-tags'));
  await tester.ensureVisible(choose);
  await tester.tap(choose);
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('tag-catalog-search')), '不知道玩啥');
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('search-tag-undecided')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('room-tags-confirm')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(submit).last);
  await tester.pumpAndSettle();
  expect(port.calls, 1);
  final field = find.byKey(const Key('room-create-title'));
  final viewport = find.ancestor(of: field, matching: find.byType(SingleChildScrollView)).first;
  final position = Scrollable.of(tester.element(field)).position;
  position.jumpTo(position.minScrollExtent);
  await tester.pumpAndSettle();
  if (!context.mounted) throw StateError('Missing room host');
  final label = find.descendant(of: field, matching: find.text(roomActionText(context, 'title')));
  expect(tester.getTopLeft(label).dy, greaterThanOrEqualTo(tester.getTopLeft(viewport).dy));
}

void main() {
  late ui.Image wallpaper;
  setUpAll(() async {
    await loadVisualFonts();
    // Fail before writing any PNG if the prepared media cannot be decoded.
    final file = File('assets/profile-wallpapers/formation-flight.jpg');
    if (restrictedFileSkip('sanction notices', 'media', file.path) != null) {
      // The public source leaves the wallpaper out; a plain backdrop will do.
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(const Color(0xff101820), BlendMode.src);
      wallpaper = await recorder.endRecording().toImage(1200, 675);
      addTearDown(wallpaper.dispose);
      return;
    }
    final codec = await ui.instantiateImageCodec(await file.readAsBytes(), targetWidth: 1200);
    try {
      wallpaper = (await codec.getNextFrame()).image;
      expect(wallpaper.width, greaterThan(0));
      expect(wallpaper.height, greaterThan(0));
      addTearDown(wallpaper.dispose);
    } finally {
      codec.dispose();
    }
  });

  for (final (i, locale) in locales.indexed) {
    final language = ['zh-CN', 'zh-TW', 'en'][i];
    for (final scene in [
      'friend-add', 'friend-overlay', 'room-create', 'chat-mute',
      'fleet-apply', 'account-permanent', 'missing-expiry-075',
      if (i == 0) ...['d1395-chat-permanent', 'd1395-friend-refresh', 'd1395-room-top'],
    ]) {
      testWidgets('$scene $language', (tester) async {
        final previous = debugDisableShadows;
        debugDisableShadows = false;
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1200, 840);
        final boundary = GlobalKey(), surface = GlobalKey();
        final name = ['远航探索队', '遠航探索隊', 'Voyager Squadron'][i];
        final chat = FakeChat()
          ..sendResult = CommunityChatSendOutcome(
            'rejected', error: 'notAllowed',
            sanction: restriction('chat_mute', date: scene == 'd1395-chat-permanent' ? null : until),
          );
        final controller = CommunityChatController(chat, 'a' * 32);
        final social = restriction('social_restriction');
        try {
          final panel = switch (scene) {
            'fleet-apply' => Builder(builder: (context) => CommunityDirectoryDetails(
              row: CommunityCard(
                name: name, targetRef: 'a' * 32, recruiting: true,
                joinMode: 'application', actions: const ['apply'],
              ),
              text: (key) => AppStrings.of(context).text('communities.$key'),
              sanction: restriction('fleet_participation_restriction'),
              onClose: () {},
            )),
            'chat-mute' || 'd1395-chat-permanent' => SizedBox(
              width: 940, height: 660,
              child: Card(
                child: CommunityChatPanel(
                  port: chat, controller: controller, targetRef: 'a' * 32,
                  name: name, onBack: () {},
                ),
              ),
            ),
            'room-create' || 'd1395-room-top' => const SizedBox.shrink(),
            'friend-add' || 'account-permanent' || 'missing-expiry-075' || 'd1395-friend-refresh' =>
              await _friendWindow(tester, scene, name),
            'friend-overlay' => SizedBox(
              width: 490,
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      MenuFriendsControls(
                        view: MenuFriendsView(
                          'unavailable', interactive: true, section: 'search', query: name,
                          feedback: 'rejected', sanction: social,
                        ),
                        onAction: (_, _, _) {},
                      ),
                    ],
                  ),
                ),
              ),
            ),
            _ => throw ArgumentError.value(scene),
          };
          await tester.pumpWidget(RepaintBoundary(
            key: boundary,
            child: reviewApp(locale, Stack(
              key: surface,
              fit: StackFit.expand,
              children: [
                RawImage(image: wallpaper, fit: BoxFit.cover),
                const ColoredBox(color: Color(0x9908111D)),
                Center(child: panel),
              ],
            )),
          ));
          await tester.pumpAndSettle();
          final context = surface.currentContext!;
          if (scene == 'room-create' || scene == 'd1395-room-top') {
            await _room(tester, context, name);
          } else if (scene == 'chat-mute' || scene == 'd1395-chat-permanent') {
            controller.updateDraft(name);
            await controller.submit();
            await tester.pumpAndSettle();
            expect(chat.sends, hasLength(1));
            expect(controller.invalidated, isTrue);
          }
          _checkFrame(tester, boundary, surface.currentContext!, scene);
          expect(tester.takeException(), isNull);
          // D1395: earlier scenes go to after-d1395/ so the R2 PNGs stay as the "before" set.
          final folder = scene.startsWith('d1395-') ? 'sanction-reason' : 'sanction-reason/after-d1395';
          final box = boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final saved = await tester.runAsync(() async {
            final image = await box.toImage();
            try {
              final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
              final file = File('../_visual/$folder/$scene-$language.png');
              await file.parent.create(recursive: true);
              await file.writeAsBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
              return await file.length();
            } finally {
              image.dispose();
            }
          });
          expect(saved, greaterThan(0));
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          controller.dispose();
          await chat.changes.close();
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          debugDefaultTargetPlatformOverride = null;
          debugDisableShadows = previous;
        }
      });
    }
  }
}
