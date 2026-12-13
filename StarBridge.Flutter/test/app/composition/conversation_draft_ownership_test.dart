import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/conversation_draft_composition.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/features/account/account_module.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/shared/draft_flush.dart';

void main() {
  test(
    'composition replacement retains one runtime writer and exit participant',
    () {
      final lifetime = InMemoryAppPreferences();
      final first = createAccountModule(InMemoryAccountAdapter());
      final next = createAccountModule(InMemoryAccountAdapter());
      final participants = DraftFlushRegistry.stores.length;
      bindConversationDrafts(first, lifetime);
      final writer = conversationDraftAuthority(first);
      writer.store.write('fixture', 'dm:one', {'text': 'old'});
      bindConversationDrafts(next, lifetime);
      final replacement = conversationDraftAuthority(next);
      expect(identical(writer, replacement), isTrue);
      replacement.store.write('fixture', 'dm:one', {'text': 'latest'});
      retireConversationDrafts(first);
      expect(DraftFlushRegistry.stores.length, participants + 1);
      writer.flush();
      expect(replacement.store.read('fixture', 'dm:one')['text'], 'latest');
      retireConversationDrafts(next);
      expect(DraftFlushRegistry.stores.length, participants);
      first.dispose();
      next.dispose();
      lifetime.dispose();
    },
  );
}
