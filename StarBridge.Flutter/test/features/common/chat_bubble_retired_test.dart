// D417: 座舱 and 星图 left the catalogue without changing anyone's ownership
// record. A retired or otherwise unknown equipped id must show the standard
// bubble, never throw.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skins.dart';
import 'package:starbridge_flutter/features/direct_messages/chat_message_bubble.dart';

import '../friends/social_layout_test.dart' show app;

void main() {
  for (final id in ['bubble.cockpit', 'bubble.starchart', 'bubble.gone']) {
    testWidgets('$id shows the standard bubble', (tester) async {
      await tester.pumpWidget(
        app(
          Builder(
            builder: (context) {
              final skin = resolveChatBubbleSkin(id, context);
              expect(skin, isNull);
              return ChatMessageBubble(
                incoming: true,
                sender: 'Example',
                time: '12:00',
                compact: true,
                skin: skin,
                child: const Text('北门集合。'),
              );
            },
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('北门集合。'), findsOneWidget);
    });
  }
}
