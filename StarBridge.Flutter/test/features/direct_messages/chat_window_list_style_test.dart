import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/shell/widgets/attention_badge.dart';
import 'package:starbridge_flutter/design_system/styles/attention_badge_palette.dart';
import 'package:starbridge_flutter/features/common/social_identity_text.dart';
import 'package:starbridge_flutter/features/direct_messages/chat_window_list_style.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_message_directory.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_module.dart';

import '../friends/social_layout_test.dart' show app, loadFonts, size;

class _Chats implements DirectMessagesPort {
  final rows = [
    Conversation('a', '麦克 · 舰长', '周末一起跑货吗？', DateTime.utc(2026), 2, 'friend'),
    Conversation('b', '露娜', '好啊，周六晚上', DateTime.utc(2026), 0, 'friend'),
    Conversation('c', '星港贸易', '报价已更新', DateTime.utc(2026), 1, 'friend'),
    Conversation('d', 'Harbor 运输', '收到', DateTime.utc(2026), 0, 'friend'),
  ];
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<List<Conversation>> directory() async => rows;
  @override
  Future<DirectPage> history(
    String ref, {
    int before = 0,
    int after = 0,
  }) async => DirectPage(ref, const [], 0, 0, false, 'friend');
  @override
  void cancel() {}
  @override
  Future<void> close() async {}
}

/// ChatFlash074 final design (user 11-21): in the separate chat window only
/// conversations with new messages are bold and the unread count is a
/// red pill; the main window keeps its accepted look.
void main() {
  setUpAll(() async {
    if (Platform.environment['STARBRIDGE_CAPTURE_CHATFLASH'] == '1') {
      await loadFonts();
    }
  });

  Future<DirectMessagesModule> pump(WidgetTester tester, bool window) async {
    size(tester, const Size(360, 420));
    if (Platform.environment['STARBRIDGE_CAPTURE_CHATFLASH'] == '1') {
      // A sharper picture for review: same logical size, twice the pixels.
      tester.view.physicalSize = const Size(720, 840);
      tester.view.devicePixelRatio = 2;
    }
    final module = DirectMessagesModule(_Chats());
    await module.refresh();
    final key = GlobalKey();
    final list = DirectMessageDirectory(
      module: module,
      search: '',
      onOpen: (_) async {},
    );
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: app(window ? ChatWindowListStyle(child: list) : list),
      ),
    );
    await tester.pumpAndSettle();
    if (window && Platform.environment['STARBRIDGE_CAPTURE_CHATFLASH'] == '1') {
      await tester.runAsync(() async {
        final image =
            await (key.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary)
                .toImage(pixelRatio: 2);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        await Directory('build/reviews').create(recursive: true);
        await File('build/reviews/chat-window-list-zh-CN.png')
            .writeAsBytes(data!.buffer.asUint8List());
        image.dispose();
      });
    }
    return module;
  }

  FontWeight? weightOf(WidgetTester tester, String name) => tester
      .widget<SocialIdentityText>(
        find.ancestor(
          of: find.textContaining(name).first,
          matching: find.byType(SocialIdentityText),
        ),
      )
      .callsignStyle
      ?.fontWeight;

  testWidgets(
    'chat window: bold and a red count only with new messages',
    (tester) async {
      final module = await pump(tester, true);
      expect(weightOf(tester, '麦克'), FontWeight.w600);
      expect(weightOf(tester, '星港贸易'), FontWeight.w600);
      expect(weightOf(tester, '露娜'), FontWeight.w400);
      expect(weightOf(tester, 'Harbor'), FontWeight.w400);
      final pills = find.byKey(const ValueKey('chat-window-unread'));
      expect(pills, findsNWidgets(2));
      final decoration =
          tester.widget<Container>(pills.first).decoration! as BoxDecoration;
      expect(decoration.color, AttentionBadgePalette.background);
      expect(find.byType(AttentionCount), findsNothing);
      await tester.pumpWidget(const SizedBox());
      module.dispose();
    },
  );

  testWidgets('main window keeps every name bold and the red count', (
    tester,
  ) async {
    final module = await pump(tester, false);
    for (final name in ['麦克', '露娜', '星港贸易', 'Harbor']) {
      expect(weightOf(tester, name), FontWeight.w600, reason: name);
    }
    expect(find.byKey(const ValueKey('chat-window-unread')), findsNothing);
    expect(find.byType(AttentionCount), findsWidgets);
    await tester.pumpWidget(const SizedBox());
    module.dispose();
  });
}
