import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/chat_reconnect_recovery.dart';
import 'package:starbridge_flutter/features/communities/communities_module.dart';
import 'package:starbridge_flutter/features/communities/communities_page.dart';
import 'package:starbridge_flutter/features/communities/community_workspace_view.dart';
import 'package:starbridge_flutter/features/communities/example_communities.dart';

import '../friends/social_layout_test.dart' show app, size;

/// 0.7.4 TODO 77, organization chat wiring (R1 P1-1, P2-3): a recovery keeps
/// the user in the chat they were reading and never renews a chat that holds
/// something the user would lose.
void main() {
  late ExampleCommunities example;
  late CommunitiesModule module;

  Future<CommunityWorkspaceViewState> openChat(WidgetTester tester) async {
    size(tester, const Size(1600, 1000));
    example = ExampleCommunities();
    module = CommunitiesModule(example);
    await tester.pumpWidget(
      app(
        CommunitiesPage(
          createPort: () => example,
          module: module,
          rereadOnReconnect: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await module.refreshJoined();
    final row = module.joined.firstWhere(
      (r) => const {'owner', 'member'}.contains(r.relationship),
    );
    await module.openJoined(row);
    await tester.pumpAndSettle();
    final view = tester.state<CommunityWorkspaceViewState>(
      find.byType(CommunityWorkspaceView),
    );
    await view.selectWorkspaceSection('chat');
    await tester.pumpAndSettle();
    expect(view.workspaceSection, 'chat');
    expect(view.model.chat, isNotNull);
    return view;
  }

  Future<void> recover(WidgetTester tester) async {
    final page = tester.state(find.byType(CommunitiesPage)) as dynamic;
    var finished = false;
    // The recovery waits for a frame after renewing: pump while it runs.
    (page.rereadChatNow() as Future<void>).whenComplete(() => finished = true);
    for (var i = 0; i < 100 && !finished; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(finished, isTrue, reason: 'the recovery completes');
    await tester.pumpAndSettle();
  }

  Future<void> done(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    module.dispose();
  }

  testWidgets('a stuck chat renews and the user stays in the chat', (
    tester,
  ) async {
    final view = await openChat(tester);
    final key = module.selected!.key;
    view.model.chat!.error = 'refreshRequired';
    await recover(tester);
    final current = tester.state<CommunityWorkspaceViewState>(
      find.byType(CommunityWorkspaceView),
    );
    expect(module.selected?.key, key);
    expect(current.workspaceSection, 'chat', reason: 'not moved to members');
    expect(current.model.chat?.error, isNot('refreshRequired'));
    expect(tester.takeException(), isNull);
    await done(tester);
  });

  testWidgets('a stuck chat with a draft is left for the user', (tester) async {
    final view = await openChat(tester);
    final chat = view.model.chat!;
    chat.updateDraft('未发送的文字');
    chat.error = 'refreshRequired';
    await recover(tester);
    expect(view.model.chat, same(chat), reason: 'no new reference');
    expect(chat.draft, '未发送的文字');
    expect(chat.error, 'refreshRequired', reason: 'the prompt stays');
    await done(tester);
  });

  testWidgets('a user who moved on meanwhile is not pulled back (R2 P2-1)', (
    tester,
  ) async {
    final view = await openChat(tester);
    view.model.chat!.error = 'refreshRequired';
    final page = tester.state(find.byType(CommunitiesPage)) as dynamic;
    var finished = false;
    (page.rereadChatNow() as Future<void>).whenComplete(() => finished = true);
    // The user goes to the ships section while membership is re-read.
    await view.selectWorkspaceSection('ships');
    for (var i = 0; i < 100 && !finished; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
    final current = tester.state<CommunityWorkspaceViewState>(
      find.byType(CommunityWorkspaceView),
    );
    expect(current.workspaceSection, isNot('chat'));
    expect(tester.takeException(), isNull);
    await done(tester);
  });

  testWidgets('outside the chat section nothing is read', (tester) async {
    final view = await openChat(tester);
    await view.selectWorkspaceSection('members');
    await tester.pumpAndSettle();
    final chat = view.model.chat!;
    chat.error = 'refreshRequired';
    await recover(tester);
    expect(view.workspaceSection, 'members');
    expect(chat.error, 'refreshRequired');
    await done(tester);
  });

  test('direct messages recover by waking visible reception', () async {
    var wakes = 0;
    final recovery = ChatReconnectRecovery.waking(() => true, () => wakes++);
    await recovery.recover();
    expect(wakes, 1);
    recovery.dispose();
  });
}
