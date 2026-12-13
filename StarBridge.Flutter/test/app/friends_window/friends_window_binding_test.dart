import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/friends_window/friends_window_binding.dart';
import 'package:starbridge_flutter/app/friends_window/friends_window_app.dart';

import 'package:starbridge_flutter/app/menu_overlay/menu_friends_session.dart';
import 'package:starbridge_flutter/features/friends/friends_module.dart';
import 'package:starbridge_flutter/features/common/bridge_user_interaction.dart';
import 'package:starbridge_flutter/features/common/user_interaction.dart';
import 'package:starbridge_flutter/platform/window/menu_profile_navigation.dart';

import '../../features/communities/bridge_communities_test.dart'
    show CommunityHarness;
import '../../features/communities/community_visitor_profile_test.dart'
    show visitorPayload;
import '../../features/friends/social_layout_test.dart' show size, loadFonts;

class ManagementPort extends Port implements FriendsCommandPort {
  final queries = <String?>[];
  final commands = <(String, String)>[];
  bool cancelled = false, unblocked = false;

  FriendsSnapshot directory({String? query}) => FriendsSnapshot(
    query: query,
    groups: {
      for (final section in FriendsSection.values)
        section: [
          if (query == null &&
              (section == FriendsSection.outgoing && !cancelled ||
                  section == FriendsSection.blocked && !unblocked))
            FriendRow(
              'Fixture ${section.name}',
              'Fixture',
              section.name,
              DateTime(2026),
              targetRef: 'fixture-${section.name}',
              actions: [
                section == FriendsSection.outgoing ? 'cancel' : 'unblock',
              ],
            ),
        ],
    },
    results: [
      if (query != null)
        FriendRow('Search fixture', 'Fixture', 'none', DateTime(2026)),
    ],
  );

  @override
  Future<FriendsReadResult> read({String? query}) async {
    reads++;
    queries.add(query);
    return FriendsReadResult(
      FriendsReadState.ready,
      snapshot: directory(query: query),
    );
  }

  @override
  bool get commandsAvailable => true;

  @override
  Future<FriendCommandResult> execute(String action, String targetRef) async {
    commands.add((action, targetRef));
    if (action == 'cancel') cancelled = true;
    if (action == 'unblock') unblocked = true;
    return FriendCommandResult('accepted', directory: directory());
  }
}

class Port implements FriendsPort {
  Port({this.chatReference = 'private-chat'});
  final String? chatReference;
  final events = StreamController<void>.broadcast(sync: true);
  int reads = 0;
  bool closed = false;
  @override
  Stream<void> get invalidations => events.stream;
  @override
  Future<FriendsReadResult> read({String? query}) async {
    reads++;
    return FriendsReadResult(
      FriendsReadState.ready,
      snapshot: FriendsSnapshot(
        groups: {
          FriendsSection.friends: [
            FriendRow(
              '测试好友',
              'fixture',
              'friend',
              DateTime(2026),
              targetRef: 'private-authority-$reads',
              chatTargetRef: chatReference,
              conversationKey: 'stable',
              shared: {'presence': 'Offline'},
            ),
          ],
        },
        results: [],
      ),
    );
  }

  @override
  void cancelPending() {}
  @override
  Future<void> close() async {
    closed = true;
    await events.close();
  }
}

const channel = MethodChannel('starbridge/friends-primary');
const codec = StandardMethodCodec();
Future<Object?> fromNative(String method, Object args) async {
  final result = Completer<Object?>();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        channel.name,
        codec.encodeMethodCall(MethodCall(method, args)),
        (reply) =>
            result.complete(reply == null ? null : codec.decodeEnvelope(reply)),
      );
  return result.future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    '300 wide window search and management fit and execute cancel and unblock',
    (tester) async {
      await loadFonts();
      size(tester, const Size(300, 640));
      const surface = MethodChannel('starbridge/friends-surface');
      final messenger = tester.binding.defaultBinaryMessenger;
      final port = ManagementPort();
      Map<Object?, Object?>? latest;
      final actions = <Map>[];
      final accepted = <Object?>[];
      var rendering = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'snapshot') {
          latest = Map<Object?, Object?>.from(call.arguments as Map);
          if (rendering) {
            await messenger.handlePlatformMessage(
              surface.name,
              codec.encodeMethodCall(MethodCall('snapshot', latest)),
              (_) {},
            );
          }
        }
        return call.method == 'show';
      });
      messenger.setMockMethodCallHandler(surface, (call) async {
        if (call.method == 'ready') return latest;
        if (call.method == 'action') {
          actions.add(Map.of(call.arguments as Map));
          final result = await fromNative('action', call.arguments as Map);
          accepted.add(result);
          return result;
        }
        return true;
      });
      final binding = FriendsWindowBinding(
        create: (publish) => MenuFriendsSession(port, publish),
        openChat: (_, _) async {},
        openMessages: (_) async {},
        openProfile: (_) async {},
      );
      addTearDown(() {
        binding.dispose();
        messenger.setMockMethodCallHandler(channel, null);
        messenger.setMockMethodCallHandler(surface, null);
      });
      Map view() => jsonDecode(latest!['view'] as String) as Map;
      expect(await binding.open(), isTrue);
      await tester.pump();
      rendering = true;
      await tester.pumpWidget(const FriendsWindowApp());
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('friends-add-toggle')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.enterText(
        find.byKey(const ValueKey('friends-account-search')),
        '  Pathfinder  ',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(actions.last, containsPair('action', 'search'));
      expect(actions.last, containsPair('key', ''));
      expect(actions.last, containsPair('value', 'Pathfinder'));
      expect(port.queries, [null, 'Pathfinder']);
      expect(view()['section'], 'search');
      expect(view()['query'], 'Pathfinder');
      expect(find.text('Search fixture'), findsOneWidget);

      for (final (section, command) in [
        ('outgoing', 'cancel'),
        ('blocked', 'unblock'),
      ]) {
        await tester.tap(find.byKey(const ValueKey('friends-manage')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tap(find.byKey(ValueKey('friends-section-$section')));
        await tester.pumpAndSettle();
        expect(actions.last, containsPair('action', 'section'));
        expect(actions.last, containsPair('key', ''));
        expect(actions.last, containsPair('value', section));
        expect(port.queries.last, isNull);
        expect(view()['section'], section);
        expect(view()['query'], isEmpty);
        final row = (view()['rows'] as List).single as Map;
        expect(row['relation'], section);
        final button = find.byKey(
          ValueKey('friend-inline-$command-${row['key']}'),
        );
        expect(button, findsOneWidget);
        expect(
          find.descendant(
            of: button,
            matching: find.text(command == 'cancel' ? '撤回申请' : '解除屏蔽'),
          ),
          findsOneWidget,
        );
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(actions.last, containsPair('action', 'run'));
        expect(actions.last, containsPair('key', row['key']));
        expect(actions.last, containsPair('value', command));
        expect(port.commands.last, (command, 'fixture-$section'));
      }
      expect(port.commands, [
        ('cancel', 'fixture-outgoing'),
        ('unblock', 'fixture-blocked'),
      ]);
      expect(actions, hasLength(5));
      expect(accepted, everyElement(isTrue));
      expect(accepted, hasLength(actions.length));
      expect(tester.takeException(), isNull);
      rendering = false;
      await tester.pumpWidget(const SizedBox());
      binding.dispose();
      await tester.pump();
      expect(port.closed, isTrue);
    },
  );
  testWidgets('retired openMain is rejected without navigation or detach', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    final port = Port();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'show' ? true : null;
    });
    var opened = 0;
    final binding = FriendsWindowBinding(
      create: (publish) => MenuFriendsSession(port, publish),
      openChat: (_, _) async {},
      openMessages: (_) async {},
      openProfile: (_) async {},
      onOpeningFailed: () {
        opened++;
      },
    );
    addTearDown(() {
      binding.dispose();
      messenger.setMockMethodCallHandler(channel, null);
    });
    expect(await binding.open(), isTrue);
    await tester.pump();
    final snapshot =
        calls.lastWhere((call) => call.method == 'snapshot').arguments as Map;
    final view = jsonDecode(snapshot['view'] as String) as Map;
    final action = {
      ...snapshot,
      'scope': view['scope'],
      'action': 'openMain',
      'key': '',
      'value': '',
      'motionSource': 'keyboard',
    };
    expect(await fromNative('action', {...action, 'revision': -1}), isFalse);
    expect(
      await fromNative('action', {...action, 'key': 'unexpected'}),
      isFalse,
    );
    expect(opened, 0);
    expect(await fromNative('action', action), isFalse);
    expect(opened, 0);
    expect(calls.where((call) => call.method == 'detach'), isEmpty);
    expect(await fromNative('action', action), isFalse);
    expect(opened, 0);
    expect(await binding.open(), isTrue);
    expect(
      (calls.lastWhere((call) => call.method == 'show').arguments
          as Map)['opening'],
      snapshot['opening'],
    );
    // The reopened session's read timers end with the binding.
    binding.dispose();
    await tester.pump(const Duration(seconds: 30));
  });
  testWidgets(
    'late account display refresh reaches auxiliary snapshot without rereading friends',
    (tester) async {
      final calls = <MethodCall>[];
      final port = Port();
      final identity = ValueNotifier<String?>('Old call sign');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'show' ? true : null;
      });
      final binding = FriendsWindowBinding(
        create: (publish) => MenuFriendsSession(
          port,
          publish,
          identityChanges: identity,
          identity: () => identity.value == null
              ? null
              : (name: identity.value!, handle: 'FixedHandle', avatar: null),
        ),
        openChat: (_, _) async {},
        onOpeningFailed: () {},
        openMessages: (_) async {},
        openProfile: (_) async {},
      );
      addTearDown(() {
        binding.dispose();
        identity.dispose();
        messenger.setMockMethodCallHandler(channel, null);
      });
      expect(await binding.open(), isTrue);
      await tester.pump();
      Map snapshot() =>
          calls.lastWhere((call) => call.method == 'snapshot').arguments as Map;
      Map view() => jsonDecode(snapshot()['view'] as String) as Map;
      expect((view()['identity'] as Map)['name'], 'Old call sign');
      final scope = view()['scope'], opening = snapshot()['opening'];
      final revision = snapshot()['revision'] as int;
      final reads = port.reads;
      identity.value = 'Confirmed new call sign';
      await tester.pump();
      expect((view()['identity'] as Map)['name'], 'Confirmed new call sign');
      expect((view()['identity'] as Map)['handle'], 'FixedHandle');
      expect(view()['scope'], scope);
      expect(snapshot()['opening'], opening);
      expect(snapshot()['revision'], greaterThan(revision));
      expect(port.reads, reads);
      identity.value = null;
      await tester.pump();
      expect(view().containsKey('identity'), isFalse);
      binding.dispose();
      await tester.pump();
      final count = calls.length;
      identity.value = 'Late result after disposal';
      await tester.pump();
      expect(calls.length, count);
    },
  );
  for (final chatReference in ['d' * 32, null]) {
    testWidgets(
      'native friend-window profile separates read and command references: $chatReference',
      (tester) async {
        final calls = <MethodCall>[], targets = <MenuProfileTarget>[];
        final port = Port(chatReference: chatReference);
        final host = CommunityHarness(
          legacy: true,
          capabilities: ['users.interaction'],
          responses: {'users.profile': visitorPayload},
        );
        final interaction = BridgeUserInteraction(host.session);
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return call.method == 'show' ? true : null;
        });
        final binding = FriendsWindowBinding(
          create: (publish) => MenuFriendsSession(port, publish),
          openChat: (_, _) async {},
          onOpeningFailed: () {},
          openMessages: (_) async {},
          openProfile: (target) async {
            targets.add(target);
            final profile = await interaction.profile(
              UserTarget(target.source, target.reference, query: target.query),
            );
            expect(profile.callSign, 'Visitor Pilot');
          },
        );
        addTearDown(() async {
          binding.dispose();
          messenger.setMockMethodCallHandler(channel, null);
          await interaction.close();
          await host.close();
        });
        Map action(String name) {
          final snapshot =
              calls.lastWhere((call) => call.method == 'snapshot').arguments
                  as Map;
          final view = jsonDecode(snapshot['view'] as String) as Map;
          expect(snapshot['view'], isNot(contains('private-authority')));
          if (chatReference != null) {
            expect(snapshot['view'], isNot(contains(chatReference)));
          }
          return {
            ...snapshot,
            'scope': view['scope'],
            'action': name,
            'key': (view['rows'] as List).first['key'],
            'value': '',
          };
        }

        expect(await binding.open(), true);
        await tester.pump();
        final originalAction = action('profile');
        expect(await fromNative('action', originalAction), true);
        expect(
          targets.single.source,
          chatReference == null ? 'friend' : 'conversation',
        );
        expect(
          targets.single.reference,
          chatReference ?? 'private-authority-1',
        );
        expect(await fromNative('action', action('refresh')), true);
        await tester.pump();
        expect(port.reads, 2);
        expect(targets.first.isCurrent(), false);
        expect(targets.first.isAccountCurrent(), true);
        expect(await fromNative('action', originalAction), false);
        expect(await fromNative('action', action('profile')), true);
        expect(targets.last.reference, chatReference ?? 'private-authority-2');
        expect(host.requests.where((r) => r.name == 'users.profile').length, 2);
        expect(
          host.requests.where((r) => r.name == 'friends.execute'),
          isEmpty,
        );
        port.events.add(null);
        await tester.pump();
        expect(targets.every((target) => !target.isAccountCurrent()), true);
        binding.dispose();
        await tester.pump();
      },
    );
  }
  testWidgets(
    'singleton reopen, hidden lease, no authority over wire, account replay rejected',
    (tester) async {
      final calls = <MethodCall>[], chats = <String>[];
      final port = Port();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'show' ? true : null;
      });
      final binding = FriendsWindowBinding(
        create: (publish) => MenuFriendsSession(port, publish),
        openChat: (target, current) async {
          if (current()) chats.add(target.reference);
        },
        onOpeningFailed: () {},
        openMessages: (_) async {},
        openProfile: (_) async {},
      );
      Map snapshot() =>
          calls.lastWhere((c) => c.method == 'snapshot').arguments as Map;
      Map action(Map snapshot) {
        final view = jsonDecode(snapshot['view'] as String) as Map;
        return {
          ...snapshot,
          'scope': view['scope'],
          'action': 'chat',
          'key': (view['rows'] as List).first['key'],
          'value': '',
        };
      }

      expect(await binding.open(), true);
      await tester.pump();
      final first = snapshot();
      expect(first['view'], isNot(contains('private-authority')));
      expect(first['view'], isNot(contains('private-chat')));
      final request = action(first);
      expect(await fromNative('action', request), true);
      expect(chats, ['private-chat']);
      expect(await binding.open(), true);
      expect(port.reads, 1);
      expect(
        (calls.lastWhere((c) => c.method == 'show').arguments
            as Map)['opening'],
        first['opening'],
      );
      port.events.add(null);
      await tester.pump();
      expect(await fromNative('action', request), false);
      final second = snapshot();
      expect(
        jsonDecode(second['view'] as String)['scope'],
        isNot(request['scope']),
      );
      await fromNative('hidden', {'opening': second['opening']});
      final hiddenReads = port.reads;
      await tester.pump(const Duration(seconds: 30));
      expect(port.reads, hiddenReads);
      expect(await fromNative('action', action(second)), false);
      expect(await binding.open(), true);
      await tester.pump();
      expect(snapshot()['opening'], isNot(first['opening']));
      binding.dispose();
      await tester.pump();
      expect(port.closed, true);
      expect(calls.last.method, 'detach');
      messenger.setMockMethodCallHandler(channel, null);
    },
  );

  testWidgets('missing native runner fails safely without polling', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw MissingPluginException(),
    );
    final port = Port();
    final binding = FriendsWindowBinding(
      create: (publish) => MenuFriendsSession(port, publish),
      openChat: (_, _) async {},
      onOpeningFailed: () {},
      openMessages: (_) async {},
      openProfile: (_) async {},
    );
    expect(await binding.open(), false);
    final reads = port.reads;
    await tester.pump(const Duration(seconds: 30));
    expect(port.reads, reads);
    binding.dispose();
    await tester.pump();
    messenger.setMockMethodCallHandler(channel, null);
  });
}
