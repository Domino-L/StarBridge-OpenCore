import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_comms_composer.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_comms_view.dart';

import '../../features/friends/social_layout_test.dart' show app;

void main() {
  testWidgets(
    'local typing survives late echoes; check does not advance revision',
    (tester) async {
      final actions =
          <({String action, String key, String text, int revision})>[];
      Future<void> subject({
        String draft = '',
        int revision = 0,
        String status = 'idle',
        bool locked = false,
        bool disconnected = false,
      }) => tester.pumpWidget(
        app(
          SizedBox(
            width: 320,
            child: SingleChildScrollView(
              child: MenuCommsComposer(
                view: MenuCommsView(
                  'ready',
                  compose: true,
                  name: 'Fixture',
                  profileKey: 'c1',
                  canSend: true,
                  draft: draft,
                  draftRevision: revision,
                  delivery: status,
                  locked: locked,
                ),
                disconnected: disconnected,
                onCompose: (action, key, text, version) => actions.add((
                  action: action,
                  key: key,
                  text: text,
                  revision: version,
                )),
              ),
            ),
          ),
        ),
      );
      final field = find.byKey(const ValueKey('menu-message-draft'));
      String text() => tester.widget<TextField>(field).controller!.text;
      await subject();
      // app() loads AppStrings asynchronously before mounting the home route.
      await tester.pumpAndSettle();
      expect(field, findsOneWidget);
      await tester.enterText(field, 'hello\nworld');
      expect(actions.single.action, 'edit');
      await subject();
      expect(text(), 'hello\nworld');
      await tester.tap(find.byKey(const ValueKey('menu-message-send')));
      await tester.pump();
      expect(actions.last.action, 'send');
      expect(actions.last.revision, 2);
      expect(actions.last.text, 'hello\nworld');
      expect(text(), isEmpty);
      expect(
        find.byKey(const ValueKey('chat-send-pending-menu-2')),
        findsOneWidget,
      );
      await subject(draft: 'hello\nworld', revision: 1);
      expect(text(), isEmpty, reason: 'late edit echo must not undo the clear');
      expect(find.text('hello\nworld'), findsOneWidget);
      expect(tester.widget<TextField>(field).readOnly, isFalse);
      await tester.enterText(field, '下一条');
      await subject(
        draft: 'hello\nworld',
        revision: 2,
        status: 'sending',
        locked: true,
      );
      expect(text(), '下一条');
      expect(tester.widget<TextField>(field).readOnly, isFalse);
      await tester.enterText(field, '下一条草稿');
      await tester.pump();
      expect(actions.last.action, 'send');
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('menu-message-send')),
            )
            .onPressed,
        isNull,
      );
      await subject(
        draft: 'hello\nworld',
        revision: 3,
        status: 'unknown',
        locked: true,
      );
      expect(
        find.byKey(const ValueKey('chat-send-alert-menu-3')),
        findsOneWidget,
      );
      expect(find.text('发送结果尚未确认'), findsOneWidget);
      expect(find.text('重试'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('menu-message-check')));
      expect(actions.last.action, 'check');
      expect(actions.last.revision, 3);
      expect(actions.last.text, 'hello\nworld');
      expect(actions.where((a) => a.action == 'send'), hasLength(1));
      await subject(revision: 4, status: 'sent');
      expect(text(), '下一条草稿');
      expect(actions.last.action, 'edit');
      expect(actions.last.revision, 5);
      expect(actions.last.text, '下一条草稿');
      expect(find.text('已发送'), findsOneWidget);
      await subject(draft: '下一条草稿', revision: 5);
      expect(text(), '下一条草稿');
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), null);
    },
  );
  testWidgets('retry uses the rejected text and preserves the next draft', (
    tester,
  ) async {
    final calls = <(String, String, int)>[];
    Future<void> show(String delivery, int revision, String draft) async {
      await tester.pumpWidget(
        app(
          MenuCommsComposer(
            view: MenuCommsView(
              'ready',
              compose: true,
              profileKey: 'c1',
              canSend: true,
              delivery: delivery,
              draftRevision: revision,
              draft: draft,
            ),
            onCompose: (action, _, text, version) =>
                calls.add((action, text, version)),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final field = find.byKey(const ValueKey('menu-message-draft'));
    String text() => tester.widget<TextField>(field).controller!.text;
    await show('idle', 0, '第一条');
    await tester.tap(find.byKey(const ValueKey('menu-message-send')));
    await tester.pump();
    expect(text(), isEmpty);
    await tester.enterText(field, '下一条');
    await show('rejected', 2, '第一条');
    expect(text(), '下一条');
    await tester.tap(find.byKey(const ValueKey('chat-send-retry-menu-2')));
    await tester.pump();
    expect(calls, [('send', '第一条', 1), ('send', '第一条', 3)]);
    expect(text(), '下一条');
    await show('sent', 4, '');
    expect(calls.last, ('edit', '下一条', 5));
    expect(text(), '下一条');
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'bridge failure is visible, keeps unsaved text and does not allow a second send',
    (tester) async {
      var disconnected = false;
      late StateSetter update;
      final actions = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return SingleChildScrollView(
                  child: MenuCommsComposer(
                    view: const MenuCommsView(
                      'ready',
                      compose: true,
                      name: 'Fixture',
                      profileKey: 'c1',
                      canSend: true,
                    ),
                    disconnected: disconnected,
                    onCompose: (action, key, text, revision) =>
                        actions.add(action),
                  ),
                );
              },
            ),
          ),
        ),
      );
      final field = find.byKey(const ValueKey('menu-message-draft'));
      await tester.enterText(field, 'draft');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('menu-message-send')));
      update(() => disconnected = true);
      await tester.pump();
      expect(tester.widget<TextField>(field).controller!.text, 'draft');
      expect(tester.widget<TextField>(field).readOnly, false);
      expect(find.textContaining('通讯连接中断'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('menu-message-send')),
            )
            .onPressed,
        isNull,
      );
      expect(actions, ['edit', 'send']);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('input honors transport limit including surrogate pairs', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MenuCommsComposer(
            view: const MenuCommsView(
              'ready',
              compose: true,
              name: 'Fixture',
              profileKey: 'c1',
            ),
            onCompose: (_, key, text, revision) {},
          ),
        ),
      ),
    );
    final field = find.byKey(const ValueKey('menu-message-draft'));
    await tester.enterText(field, '😀' * 500);
    expect(tester.widget<TextField>(field).controller!.text.length, 1000);
    await tester.enterText(field, '😀' * 501);
    expect(tester.widget<TextField>(field).controller!.text.length, 1000);
    await tester.pump(const Duration(seconds: 6));
    expect(find.textContaining('草稿暂未确认保存'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('menu-message-send')))
          .onPressed,
      isNull,
    );
    await tester.pumpWidget(const SizedBox());
  });
}
