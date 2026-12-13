import 'dart:io';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_app.dart';
import 'package:starbridge_flutter/app/social_windows/window_draft_store.dart';
import 'package:starbridge_flutter/app/social_windows/window_draft_authority.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_page.dart';

import 'dart:convert';

import 'package:starbridge_flutter/app/social_windows/social_window_codec.dart';

import 'social_window_test.dart' as fixture;
import '../../features/friends/social_layout_test.dart' show loadFonts;
import 'window_draft_cleanup_test.dart' show draftTestAccount;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  test('corrupt JSON is quarantined and later drafts persist', () {
    final directory = Directory('.dart_tool/cx-d637/corrupt');
    directory.createSync(recursive: true);
    addTearDown(() => directory.deleteSync(recursive: true));
    final store = WindowDraftStore(directory);
    store.write('fixture', 'dm:one', {'text': 'old'});
    store.flush();
    final file = directory.listSync().whereType<File>().single;
    file.writeAsStringSync('{broken');
    final recovered = WindowDraftStore(directory);
    expect(recovered.read('fixture', 'dm:one'), isEmpty);
    expect(
      directory.listSync().where((f) => f.path.contains('.corrupt-')),
      hasLength(1),
    );
    recovered.write('fixture', 'dm:one', {'text': 'new'});
    recovered.flush();
    expect(
      WindowDraftStore(directory).read('fixture', 'dm:one')['text'],
      'new',
    );
  });

  test('failed temp write keeps last readable file and retries memory', () {
    final directory = Directory('.dart_tool/cx-d637/write-failure');
    directory.createSync(recursive: true);
    addTearDown(() => directory.deleteSync(recursive: true));
    final store = WindowDraftStore(directory);
    store.write('fixture', 'dm:one', {'text': 'old'});
    store.flush();
    final file = directory.listSync().whereType<File>().single;
    final blocker = Directory('${file.path}.$pid.tmp')..createSync();
    store.write('fixture', 'dm:one', {'text': 'new'});
    expect(store.flush, throwsA(isA<FileSystemException>()));
    expect(store.read('fixture', 'dm:one')['text'], 'new');
    expect(
      WindowDraftStore(directory).read('fixture', 'dm:one')['text'],
      'old',
    );
    blocker.deleteSync();
    store.flush();
    expect(
      WindowDraftStore(directory).read('fixture', 'dm:one')['text'],
      'new',
    );
  });

  for (final scenario in [
    'empty',
    'persisted',
    'failed',
    'flush-failed',
    'pending',
    'slow',
  ]) {
    testWidgets('hidden reclaim $scenario waits for persisted flush', (
      t,
    ) async {
      const surface = MethodChannel('starbridge/messages-surface');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var failing = scenario == 'failed' || scenario == 'flush-failed';
      var flushes = 0;
      final persisted = const {'pending', 'slow'}.contains(scenario)
          ? Completer<void>()
          : null;
      final root = Directory('.dart_tool/cx-d637/widget-$scenario')
        ..createSync(recursive: true);
      addTearDown(() => root.deleteSync(recursive: true));
      final blocked = File('${root.path}/drafts');
      if (scenario == 'failed') {
        blocked.writeAsStringSync('block directory creation');
      }
      final authority = WindowDraftAuthority(
        store: WindowDraftStore(Directory(blocked.path)),
      );
      final account = draftTestAccount();
      messenger.setMockMethodCallHandler(surface, (call) async {
        if (call.method == 'ready') {
          return {
            'opening': 1,
            'revision': 1,
            'view': jsonEncode({
              'scope': 'fixture',
              'targetVersion': 1,
              'drafts': true,
              'target': encodeConversation(fixture.row),
              'supportsSending': true,
            }),
          };
        }
        if (call.method != 'rpc') return true;
        final a = call.arguments as Map;
        if (a['op'] == 'draftWrite' || a['op'] == 'draftClear') {
          return authority.handle(a['op'], a, account);
        }
        if (a['op'] == 'draftFlush') {
          flushes++;
          if (failing) throw PlatformException(code: 'draft.persist_failed');
          await persisted?.future;
          return authority.handle(a['op'], a, account);
        }
        return switch (a['op']) {
          'draftRead' => authority.handle(a['op'], a, account),
          'directory' => [encodeConversation(fixture.row)],
          'history' => {
            'ref': fixture.row.ref,
            'messages': [],
            'oldest': 0,
            'latest': 0,
            'hasOlder': false,
            'state': 'friend',
            'canSend': true,
          },
          _ => true,
        };
      });
      addTearDown(() => messenger.setMockMethodCallHandler(surface, null));
      await t.pumpWidget(const SocialWindowApp(kind: 'messages'));
      await t.pumpAndSettle();
      final module = t
          .widget<DirectMessagesPage>(find.byType(DirectMessagesPage))
          .sharedModule!;
      if (scenario != 'empty') module.editDraft('retry me');
      await t.pumpAndSettle();
      if (scenario == 'failed') expect(find.text('草稿未能保存'), findsOneWidget);
      await fixture.native(surface.name, 'viewportActive', false);
      var committed = false;
      final capture = fixture
          .native(surface.name, 'captureIdleState', null)
          .then((value) {
            committed = true;
            return value;
          });
      if (persisted != null) {
        await t.pump();
        if (scenario == 'slow') await t.pump(const Duration(seconds: 4));
        expect(
          committed,
          scenario == 'slow',
          reason: 'Reclaim cannot commit before persistence confirmation',
        );
        persisted.complete();
      }
      final captured = await capture as Map;
      expect(captured['canReclaim'], !failing && scenario != 'slow');
      if (!failing) expect(flushes, greaterThan(0));
      if (failing) {
        await t.pump();
        expect(find.text('草稿未能保存'), findsOneWidget);
        expect(module.draft, 'retry me');
        failing = false;
        if (scenario == 'failed') blocked.deleteSync();
        module.editDraft('retry saved');
        await t.pumpAndSettle();
        expect(find.text('草稿未能保存'), findsNothing);
        expect(
          (await fixture.native(surface.name, 'captureIdleState', null)
              as Map)['canReclaim'],
          isTrue,
        );
      }
      await t.pumpWidget(const SizedBox());
    });
  }
}
