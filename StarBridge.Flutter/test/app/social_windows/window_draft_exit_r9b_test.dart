import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/runtime/application_draft_exit.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_app.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_binding.dart';
import 'package:starbridge_flutter/app/social_windows/window_draft_authority.dart';
import 'package:starbridge_flutter/app/social_windows/window_draft_store.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_messages_page.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';
import 'package:starbridge_flutter/platform/lifecycle/in_memory_application_lifecycle.dart';
import 'package:starbridge_flutter/shared/draft_flush.dart';

import '../../features/friends/social_layout_test.dart' show loadFonts;
import 'social_window_test.dart' as fixture;
import 'window_draft_cleanup_test.dart' show draftTestAccount;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);
  tearDown(DraftFlushRegistry.stores.clear);

  testWidgets(
    'hidden unsaved edit persists before full exit destroys either engine',
    (t) async {
      const primary = MethodChannel('starbridge/messages-primary');
      const surface = MethodChannel('starbridge/messages-surface');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final root = Directory('.dart_tool/cx-r9b-hidden')
        ..createSync(recursive: true);
      final authority = WindowDraftAuthority(store: WindowDraftStore(root));
      final account = ValueNotifier(draftTestAccount());
      final inbox = NotificationInboxController(null);
      final binding = SocialWindowBinding(
        kind: 'messages',
        messages: fixture.Port(),
        inbox: inbox,
        account: account,
        drafts: authority,
        navigate: (_) async {},
      );
      var writesBlocked = true;
      final saving = Completer<void>();
      messenger.setMockMethodCallHandler(primary, (call) async {
        if (call.method == 'flushDrafts') {
          await saving.future;
          return fixture.native(surface.name, 'flushDrafts', null);
        }
        return true;
      });
      messenger.setMockMethodCallHandler(surface, (call) async {
        if (call.method == 'ready') return binding.snapshot;
        if (call.method == 'rpc') {
          final args = call.arguments as Map;
          if (writesBlocked && args['op'] == 'draftWrite') return false;
          return fixture.native(primary.name, 'rpc', call.arguments);
        }
        return true;
      });
      addTearDown(() {
        binding.dispose();
        inbox.dispose();
        account.dispose();
        messenger.setMockMethodCallHandler(primary, null);
        messenger.setMockMethodCallHandler(surface, null);
        authority.flush();
        root.deleteSync(recursive: true);
      });
      await binding.open(target: fixture.row);
      await t.pumpWidget(const SocialWindowApp(kind: 'messages'));
      await t.pumpAndSettle();
      final module = t
          .widget<DirectMessagesPage>(find.byType(DirectMessagesPage))
          .sharedModule!;
      module.editDraft('hidden unsaved edit');
      await t.pumpAndSettle();
      final hiddenArgs = <String, Object?>{
        'opening': binding.snapshot['opening'],
        'scope': binding.scope,
      };
      await fixture.native(primary.name, 'hidden', hiddenArgs);
      writesBlocked = false;
      final lifecycle = InMemoryApplicationLifecycle();
      addTearDown(lifecycle.dispose);
      var done = false;
      final exit = confirmApplicationDraftExit(lifecycle, null).then((
        saved,
      ) async {
        if (saved) await lifecycle.exitApplication();
        done = true;
      });
      await t.pump(const Duration(seconds: 4));
      expect(done, false);
      expect(lifecycle.exitCount, 0);
      saving.complete();
      await exit;
      expect(lifecycle.exitCount, 1);
      expect(
        WindowDraftStore(root).read(
          authority.owner(account.value)!,
          'dm:${fixture.row.conversationKey ?? fixture.row.ref}',
        )['text'],
        'hidden unsaved edit',
      );
      for (final op in ['draftRead', 'directory', 'send']) {
        await expectLater(
          fixture.native(primary.name, 'rpc', {
            ...hiddenArgs,
            'op': op,
            'key': 'dm:one',
          }),
          throwsA(isA<PlatformException>()),
        );
      }
      for (final invalid in [
        {...hiddenArgs, 'opening': -1},
        {...hiddenArgs, 'scope': 'retired'},
      ]) {
        await expectLater(
          fixture.native(primary.name, 'rpc', {...invalid, 'op': 'draftFlush'}),
          throwsA(isA<PlatformException>()),
        );
      }
      await fixture.native(primary.name, 'rpc', {
        ...hiddenArgs,
        'op': 'draftClear',
        'key': 'dm:${fixture.row.conversationKey ?? fixture.row.ref}',
      });
      expect(
        WindowDraftStore(root).read(
          authority.owner(account.value)!,
          'dm:${fixture.row.conversationKey ?? fixture.row.ref}',
        ),
        isEmpty,
      );
      await t.pumpWidget(const SizedBox());
      binding.dispose();
      await t.pump();
    },
  );
}
