// Partner chat package C3: conversations with someone who is not a friend
// say "temporary conversation"; trade conversations keep their own tag.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/direct_messages/direct_message_conversation_tag.dart';

void main() {
  test('Core conversation states map to their tag', () {
    expect(directConversationTag('friend'), isNull);
    expect(directConversationTag('trade'), 'tradeConversation');
    for (final state in [
      'accepted',
      'none',
      'request_incoming',
      'request_outgoing',
    ]) {
      expect(
        directConversationTag(state),
        'temporaryConversation',
        reason: state,
      );
    }
    expect(directConversationTag('unknown'), isNull);
  });

  test('every tag and the new hints have copy in all three languages', () {
    for (final locale in AppStrings.supportedLocales) {
      final strings = AppStrings.resolve(locale);
      for (final key in [
        'direct.temporaryConversation',
        'direct.tradeConversation',
        'direct.identity.upgradeHint',
        'menu.overlay.comms.temporary',
        'menu.overlay.comms.trade',
        'menu.overlay.comms.orderUnavailable',
        'menu.overlay.rooms.movedToMain',
      ]) {
        expect(strings.text(key), isNot(key), reason: '$locale $key');
      }
    }
    expect(
      AppStrings.resolve(const Locale('zh', 'CN'))
          .text('direct.temporaryConversation'),
      '临时对话',
    );
  });
}
