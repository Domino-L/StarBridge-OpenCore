import 'package:flutter/material.dart';

import 'dart:ui' show PointerDeviceKind;

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_channel_panel.dart';
import 'package:starbridge_flutter/design_system/scrolling/starbridge_scroll_behavior.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_feature_view.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_inline_avatar.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_loading.dart';
import 'package:starbridge_flutter/platform/window/menu_read_feedback.dart';

import 'menu_comms_channels_test.dart' show channel;
import '../../features/friends/social_layout_test.dart' show app, size;

const photo =
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGMAAQAABQABDQottAAAAABJRU5ErkJggg==';

void main() {
  testWidgets(
    'loading animates only for an admitted pointer read with motion enabled',
    (tester) async {
      await tester.pumpWidget(app(const MenuLoading()));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        .5,
      );
      expect(tester.binding.hasScheduledFrame, isFalse);
      const pointerRead = MenuReadFeedback(1, MenuReadOrigin.pointer);
      await tester.pumpWidget(app(const MenuLoading(feedback: pointerRead)));
      await tester.pump();
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        isNull,
      );
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.binding.hasScheduledFrame, isTrue);
      await tester.pumpWidget(
        app(
          const MediaQuery(
            data: MediaQueryData(disableAnimations: true),
            child: MenuLoading(feedback: pointerRead),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        .5,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );
  // D319: the global scroll behavior keeps the scrollbar in its own lane on
  // the history's end edge and shows it on hover. Desktop-only, so Windows.
  testWidgets('right thumb drags history in a separate avatar gutter', (
    tester,
  ) async {
    size(tester, const Size(900, 740));
    final data = channel();
    data['rows'] = [
      for (var i = 0; i < 40; i++)
        {'title': 'Sender', 'detail': 'Message $i', 'avatar': photo},
    ];
    data['chat'] = {
      'status': 'idle',
      'revision': 0,
      'receipts': {},
      'messages': [
        for (var i = 0; i < 40; i++)
          {'self': true, 'time': '2026-09-23T18:20:00Z'},
      ],
    };
    await tester.pumpWidget(
      app(
        ScrollConfiguration(
          behavior: const StarBridgeScrollBehavior(),
          child: MenuChannelPanel(
            view: MenuFeatureView.parse(data),
            active: false,
            onAction: (_, _) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final thumb = find
        .descendant(
          of: find.byKey(const ValueKey('menu-chat-scrollbar')),
          matching: find.byType(Scrollbar),
        )
        .first;
    final scroll = tester.widget<Scrollbar>(thumb);
    expect(scroll.thumbVisibility, isNot(true));
    final rect = tester.getRect(thumb);
    final listRect = tester.getRect(
      find.byKey(const ValueKey('menu-channel-history')),
    );
    expect(rect.right, listRect.right);
    final lane = starBridgeScrollbarGutter(
      tester.element(find.byKey(const ValueKey('menu-channel-history'))),
    );
    for (final avatar in tester.widgetList(find.byType(MenuInlineAvatar))) {
      expect(
        tester.getRect(find.byWidget(avatar)).right,
        lessThanOrEqualTo(listRect.right - lane),
      );
    }
    expect(scroll.controller!.offset, 0);
    // Hover reveals the thumb (D319); then drag it with the same mouse.
    final start = Offset(rect.right - 4, rect.bottom - 24);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: start - const Offset(0, 40));
    await tester.pump();
    await mouse.moveTo(start);
    await tester.pumpAndSettle();
    await mouse.down(start);
    await tester.pump();
    for (var i = 0; i < 7; i++) {
      await mouse.moveBy(const Offset(0, -20));
      await tester.pump();
    }
    await mouse.up();
    await mouse.removePointer();
    await tester.pumpAndSettle();
    expect(scroll.controller!.offset, greaterThan(0));
    (data['rows'] as List).add({
      'title': 'Sender',
      'detail': 'New arrival',
      'avatar': photo,
    });
    ((data['chat'] as Map)['messages'] as List).add({
      'self': false,
      'time': '2026-09-23T18:21:00Z',
    });
    await tester.pumpWidget(
      app(
        ScrollConfiguration(
          behavior: const StarBridgeScrollBehavior(),
          child: MenuChannelPanel(
            view: MenuFeatureView.parse(data),
            active: false,
            onAction: (_, _) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(scroll.controller!.offset, greaterThan(0));
    expect(
      find.byKey(const ValueKey('menu-channel-new-messages')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('menu-channel-new-messages')));
    await tester.pumpAndSettle();
    expect(scroll.controller!.offset, 0);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  testWidgets('channel shows supplied sender portraits', (tester) async {
    size(tester, const Size(900, 740));
    final data = channel();
    for (final row in data['rows'] as List) {
      row['avatar'] = photo;
    }
    await tester.pumpWidget(
      app(
        MenuChannelPanel(
          view: MenuFeatureView.parse(data),
          active: false,
          onAction: (_, _) {},
        ),
      ),
    );
    await tester.pump();
    expect(
      tester
          .widgetList<MenuInlineAvatar>(find.byType(MenuInlineAvatar))
          .where((a) => a.source == photo)
          .length,
      2,
    );
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('refresh retains history with progress and draggable scrollbar', (
    tester,
  ) async {
    size(tester, const Size(900, 740));
    final data = channel()..addAll({'refreshing': true, 'notice': '正在更新消息…'});
    await tester.pumpWidget(
      app(
        ScrollConfiguration(
          behavior: const StarBridgeScrollBehavior(),
          child: MenuChannelPanel(
            view: MenuFeatureView.parse(data),
            active: false,
            onAction: (_, _) {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    final scrollbar = tester.widget<Scrollbar>(
      find
          .descendant(
            of: find.byKey(const ValueKey('menu-chat-scrollbar')),
            matching: find.byType(Scrollbar),
          )
          .first,
    );
    expect(scrollbar.interactive, isNot(false));
    expect(scrollbar.thumbVisibility, isNot(true));
    expect(find.byKey(const ValueKey('menu-channel-history')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
