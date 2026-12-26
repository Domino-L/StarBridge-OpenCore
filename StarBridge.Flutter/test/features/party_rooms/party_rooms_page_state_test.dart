import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:starbridge_flutter/design_system/components/starbridge_page_state.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_page.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;
import 'party_rooms_test.dart' show TestRoomsPort;

void main() {
  testWidgets('signed-out rooms open account settings', (tester) async {
    size(tester, const Size(1280, 800));
    final port = TestRoomsPort()
      ..result = RoomReadResult(RoomReadState.signedOut);
    final module = PartyRoomsModule(port);
    addTearDown(module.dispose);
    await module.refresh();
    String? route;
    await tester.pumpWidget(
      scopedApp(
        Scaffold(
          body: Actions(
            actions: {
              OpenDestinationIntent: CallbackAction<OpenDestinationIntent>(
                onInvoke: (intent) => route = intent.route,
              ),
            },
            child: PartyRoomsPage(module: module),
          ),
        ),
        InteractionSuite.scan,
      ),
    );
    await tester.pumpAndSettle();
    final state = tester.widget<StarBridgePageState>(
      find.byType(StarBridgePageState),
    );
    expect(state.kind, StarBridgePageStateKind.signedOut);
    expect(state.size, StarBridgePageStateSize.page);
    expect(find.text('登录后可以查看、创建和加入房间。'), findsOneWidget);
    await tester.tap(find.byKey(const Key('page-state-signedOut-action')));
    await tester.pumpAndSettle();
    expect(route, '/settings/account');
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
