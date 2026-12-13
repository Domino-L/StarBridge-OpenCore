import 'dart:async';

import 'package:starbridge_flutter/app/routing/chat_window_entry.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_menu_entry.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/interaction/panel_dialog_scope.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_tooltip.dart';
import 'package:starbridge_flutter/features/common/bridge_user_interaction.dart';
import 'package:starbridge_flutter/features/common/revocable_user_interaction_port.dart';
import 'package:starbridge_flutter/features/common/user_interaction.dart';
import 'package:starbridge_flutter/features/common/user_profile_page.dart';
import 'package:starbridge_flutter/features/friends/friends_module.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';
import 'package:starbridge_flutter/features/party_rooms/room_commands.dart';
import 'package:starbridge_flutter/features/party_rooms/room_invitations.dart';
import 'package:starbridge_flutter/features/personal_profile/bridge_personal_profile_adapter.dart';
import 'package:starbridge_flutter/features/personal_profile/in_memory_personal_profile_adapter.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_module.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_page.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_view_state.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_visitor_actions.dart';
import 'package:starbridge_flutter/features/personal_profile/profile_room_invite_scope.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_envelope.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

import '../party_rooms/party_rooms_test.dart' show ready, room, wire;
import 'profile_polish_regression_test.dart' show app;

const _target = UserTarget.community('community-ref', 'member-ref');
const _pilot = 'Pilot_42';

Finder _control(String id) => find.byKey(ValueKey('profile-visitor-$id'));

StarBridgeActionButton _button(WidgetTester tester, String id) =>
    tester.widget<StarBridgeActionButton>(_control(id));

class _Users implements UserInteractionPort, RsiCitizenLinkPort {
  _Users(this.relation);

  String relation;
  List<String>? actions;
  String? targetRef = 'social-ref';
  bool chat = true, opensRsi = true;
  final socialTargets = <UserTarget>[];
  final commands = <(String, String)>[];
  final rsiHandles = <String>[];
  Completer<FriendCommandResult>? pending;
  Completer<FriendRow?>? pendingRead;
  final invalidation = StreamController<void>.broadcast();

  @override
  Stream<void> get invalidations => invalidation.stream;

  @override
  Future<FriendRow?> social(UserTarget target) async {
    socialTargets.add(target);
    if (pendingRead case final read?) return read.future;
    return FriendRow(
      'Test Pilot',
      _pilot,
      relation,
      DateTime.utc(2026),
      targetRef: targetRef,
      chatTargetRef: chat ? 'message-ref' : null,
      actions: actions ?? friendActionsFor(relation),
    );
  }

  @override
  Future<FriendCommandResult> execute(String action, String reference) async {
    commands.add((action, reference));
    if (pending case final actionResult?) return actionResult.future;
    return const FriendCommandResult('accepted');
  }

  @override
  Future<bool> openRsiCitizen(String handle) async {
    rsiHandles.add(handle);
    return opensRsi;
  }

  @override
  Future<PersonalProfileSnapshot> profile(UserTarget target) async =>
      parsePersonalProfileSnapshot({
        'schemaVersion': 1,
        'editable': false,
        'profile': {
          'visibility': 'public',
          // The page reads a profile only with a revision and content;
          // without them it shows the unavailable view and no header.
          'revision': 1,
          'identity': {'callSign': 'Test Pilot', 'gameHandle': _pilot},
          'content': {'introduction': '', 'modules': []},
        },
      });

  @override
  Future<void> close() async {}
}

class _Rooms
    implements
        PartyRoomsPort,
        RoomCommandsPort,
        RoomManagementPort,
        RoomInvitationsPort {
  _Rooms({bool host = true, this.target = _match})
    : state = ready(
        wire(
          current: 'test-room',
          rooms: [
            {...room('test-room'), 'viewerIsHost': host},
          ],
        ),
      );

  static const _match = RoomInviteTarget(
    'room-target',
    'Display name',
    gameId: '@pILOT_42',
  );
  final RoomReadResult state;
  RoomInviteTarget target;
  final commands = <RoomCommand>[];

  /// When set, the invite list read fails with this code.
  String? targetsError;

  @override
  bool get supportsCommands => true;
  @override
  bool get supportsManagement => true;
  @override
  bool get supportsInvitations => true;
  @override
  Stream<void> get invalidations => const Stream.empty();

  @override
  Future<RoomReadResult> read() async => state;

  @override
  Future<RoomCommandResult> execute(RoomCommand command) async {
    commands.add(command);
    if (command.operation == RoomOperation.inviteTargets) {
      if (targetsError case final error?) {
        return RoomCommandResult('rejected', error: error);
      }
      return RoomCommandResult('targets', targets: [target]);
    }
    target = RoomInviteTarget(
      target.reference,
      target.name,
      gameId: target.gameId,
      alreadyInvited: true,
    );
    return RoomCommandResult('invited', directory: state.directory);
  }

  @override
  Future<void> close() async {}
}

Future<void> _mount(
  WidgetTester tester,
  _Users users, {
  UserPageNavigation? navigation,
  Future<void> Function(OpenChatWindowIntent)? openChat,
  _Rooms? rooms,
  String handle = '@$_pilot',
  bool fullPage = false,
  Locale locale = const Locale('zh', 'CN'),
  PersonalProfileVisitorMenu? menu,
}) async {
  Widget child = Actions(
    actions: {
      OpenChatWindowIntent: CallbackAction<OpenChatWindowIntent>(
        onInvoke: (i) {
          openChat?.call(i);
          return null;
        },
      ),
    },
    child: UserInteractionScope(
      navigation:
          navigation ?? (UserPageNavigation()..open = (_, _, _) async {}),
      port: users,
      child: fullPage
          ? UserProfilePage(port: users, target: _target)
          : PersonalProfileVisitorActions(
              port: users,
              target: _target,
              callsign: 'Test Pilot',
              gameHandle: handle,
              menu: menu,
            ),
    ),
  );
  if (rooms != null) {
    final module = PartyRoomsModule(rooms);
    addTearDown(module.dispose);
    await module.refresh();
    child = ProfileRoomInviteScope(module: module, child: child);
  }
  await tester.pumpWidget(app(child, locale: locale));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('CX-074 unmigrated friend without a chat entry hides message', (
    tester,
  ) async {
    final users = _Users('friend')..chat = false;
    final menu = PersonalProfileVisitorMenu();
    await tester.pumpWidget(
      app(
        UserInteractionScope(
          port: users,
          navigation: UserPageNavigation(),
          child: PersonalProfileVisitorActions(
            port: users,
            target: _target,
            callsign: 'Test Pilot',
            gameHandle: '@$_pilot',
            menu: menu,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_control('message'), findsNothing);
    expect(menu.entries().where((entry) => entry.id == 'message'), isEmpty);
    await tester.tap(_control('more'));
    await tester.pumpAndSettle();
    expect(_control('message'), findsNothing);
    expect(
      find.text(
        AppStrings.resolve(const Locale('zh', 'CN')).text('avatar.sendMessage'),
      ),
      findsNothing,
    );
  });

  testWidgets('CX-074 unmigrated friend keeps a disabled message entry', (
    tester,
  ) async {
    await _mount(tester, _Users('friend')..chat = false);
    expect(_control('message'), findsOneWidget);
    expect(_button(tester, 'message').onActivate, isNull);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is StarBridgeTooltip &&
            widget.message == '这位好友的私信还没迁移到新系统，暂时无法发送',
      ),
      findsOneWidget,
    );
  });

  for (final (relation, expected) in [
    ('none', ['message', 'send', 'invite', 'more']),
    ('outgoing', ['message', 'cancel', 'more']),
    ('incoming', ['accept', 'reject', 'message', 'more']),
    ('friend', ['message', 'friend', 'invite', 'more']),
    ('blocked', ['blocked', 'more']),
  ]) {
    testWidgets('$relation shows its permitted controls in order', (
      tester,
    ) async {
      final users = _Users(relation);
      await _mount(tester, users);
      final buttons = tester.widgetList<StarBridgeActionButton>(
        find.descendant(
          of: _control('actions'),
          matching: find.byType(StarBridgeActionButton),
        ),
      );
      expect(
        buttons.map((b) => (b.key! as ValueKey<String>).value),
        expected.map((id) => 'profile-visitor-$id'),
      );
      if (relation == 'blocked') {
        expect(_button(tester, 'blocked').onActivate, isNull);
      } else {
        expect(
          _button(tester, expected.first).kind,
          StarBridgeActionKind.primary,
        );
      }
      if (relation == 'friend') {
        expect(_button(tester, 'friend').onActivate, isNull);
      }
      expect(users.socialTargets.single, same(_target));
    });
  }

  testWidgets('empty Host action list and absent chat reference hide actions', (
    tester,
  ) async {
    final users = _Users('none')
      ..actions = []
      ..chat = false;
    await _mount(tester, users);
    expect(_control('message'), findsNothing);
    expect(_control('send'), findsNothing);
    expect(_control('invite'), findsOneWidget);
  });

  for (final (relation, action, next) in [
    ('none', 'send', 'outgoing'),
    ('incoming', 'accept', 'friend'),
    ('incoming', 'reject', 'none'),
    ('outgoing', 'cancel', 'none'),
  ]) {
    testWidgets('$action uses opaque target ref and reloads relationship', (
      tester,
    ) async {
      final users = _Users(relation)
        ..pending = Completer<FriendCommandResult>();
      await _mount(tester, users);
      await tester.tap(_control(action));
      await tester.pump();
      expect(_button(tester, action).onActivate, isNull);
      expect(_button(tester, 'more').onActivate, isNull);
      users.relation = next;
      users.pending!.complete(const FriendCommandResult('accepted'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(users.commands, [(action, 'social-ref')]);
      expect(users.socialTargets, [_target, _target]);
      expect(_control(action), findsNothing);
      expect(
        find.text(
          AppStrings.resolve(const Locale('zh', 'CN'))
              .text('friends.success.$action'),
        ),
        findsOneWidget,
      );
    });
  }

  testWidgets('message uses scoped navigation and chat reference', (
    tester,
  ) async {
    final users = _Users('friend');
    OpenChatWindowIntent? conversation;
    final navigation = UserPageNavigation()
      ..open = (context, builder, title) async {
        fail('chat must not navigate');
      };
    await _mount(
      tester,
      users,
      navigation: navigation,
      openChat: (intent) async {
        conversation = intent;
      },
    );
    await tester.tap(_control('message'));
    await tester.pumpAndSettle();
    expect(conversation?.target?.ref, 'message-ref');
    expect(users.commands, isEmpty);
  });

  testWidgets('loading and failure retain local menu and allow retry', (
    tester,
  ) async {
    final users = _Users('none')..pendingRead = Completer<FriendRow?>();
    await _mount(tester, users);
    expect(_button(tester, 'message').onActivate, isNull);
    expect(_button(tester, 'send').onActivate, isNull);
    expect(_button(tester, 'more').onActivate, isNotNull);
    expect(_control('retry'), findsNothing);
    // Board 12-03: greyed with a reason, never silently.
    String reason(String id) => tester
        .widget<StarBridgeTooltip>(
          find.ancestor(
            of: _control(id),
            matching: find.byType(StarBridgeTooltip),
          ),
        )
        .message;
    expect(reason('message'), '正在读取好友关系…');
    expect(reason('send'), '正在读取好友关系…');
    users.pendingRead!.completeError(StateError('synthetic failure'));
    users.pendingRead = null;
    await tester.pumpAndSettle();
    expect(_button(tester, 'message').onActivate, isNull);
    expect(_button(tester, 'send').onActivate, isNull);
    expect(reason('send'), '好友关系读到后才能用');
    // The failed part is named next to its retry.
    final status = find.byKey(const ValueKey('profile-visitor-social-status'));
    expect(tester.widget<Text>(status).data, '好友关系没读到。');
    expect(_control('retry'), findsOneWidget);
    await tester.tap(_control('retry'));
    await tester.pumpAndSettle();
    expect(users.socialTargets, [_target, _target]);
    expect(_button(tester, 'send').onActivate, isNotNull);
    expect(status, findsNothing);
  });

  testWidgets('a relationship the Host could not find says so', (tester) async {
    final users = _Users('none')
      ..pendingRead = (Completer<FriendRow?>()..complete(null));
    await _mount(tester, users);
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey('profile-visitor-social-status')),
          )
          .data,
      '没查到你和对方的好友关系。',
    );
    expect(_control('retry'), findsOneWidget);
    expect(_button(tester, 'send').onActivate, isNull);
  });

  testWidgets(
    'invitation verifies a case-insensitive game ID and sends only the room target',
    (tester) async {
      final rooms = _Rooms();
      final users = _Users('friend');
      await _mount(tester, users, rooms: rooms);
      expect(_button(tester, 'invite').onActivate, isNotNull);
      final reads = rooms.commands.length;
      await tester.tap(_control('invite'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(rooms.commands[reads].operation, RoomOperation.inviteTargets);
      expect(rooms.commands[reads].data, {'roomId': 'test-room'});
      final writes = rooms.commands.where(
        (c) => c.operation == RoomOperation.invite,
      );
      expect(writes.single.data, {
        'roomId': 'test-room',
        'targetRef': 'room-target',
      });
      expect(_button(tester, 'invite').onActivate, isNull);
      final strings = AppStrings.resolve(const Locale('zh', 'CN'));
      expect(
        find.text(strings.text('rooms.action.alreadyInvited')),
        findsOneWidget,
      );
      expect(find.text(strings.text('rooms.action.invited')), findsOneWidget);
      expect(users.socialTargets, [_target, _target]);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'unmatched game ID disables invitation even when display names match',
    (tester) async {
      final rooms = _Rooms(
        target: const RoomInviteTarget(
          'other-ref',
          'Test Pilot ($_pilot)',
          gameId: 'NotThePilot',
        ),
      );
      await _mount(tester, _Users('friend'), rooms: rooms);
      expect(_button(tester, 'invite').onActivate, isNull);
      expect(find.byTooltip('只能邀请好友'), findsOneWidget);
      expect(rooms.commands.map((c) => c.operation), [
        RoomOperation.inviteTargets,
      ]);
    },
  );

  testWidgets(
    'only room host can invite and already-invited targets are disabled',
    (tester) async {
      final member = _Rooms(host: false);
      await _mount(tester, _Users('friend'), rooms: member);
      expect(_button(tester, 'invite').onActivate, isNull);
      expect(find.byTooltip('只有房主能邀请'), findsOneWidget);
      expect(member.commands, isEmpty);
      await tester.pumpWidget(const SizedBox());
      final host = _Rooms(
        target: const RoomInviteTarget(
          'room-target',
          'Test Pilot',
          gameId: _pilot,
          alreadyInvited: true,
        ),
      );
      await _mount(tester, _Users('friend'), rooms: host);
      expect(_button(tester, 'invite').onActivate, isNull);
      expect(
        find.text(
          AppStrings.resolve(const Locale('zh', 'CN'))
              .text('rooms.action.alreadyInvited'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('more menu copies public identifiers and asks the RSI port', (
    tester,
  ) async {
    final users = _Users('blocked')..opensRsi = false;
    final copied = <Object?>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add(call.arguments);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await _mount(tester, users);
    for (final id in ['copy-callsign', 'copy-handle', 'rsi']) {
      await tester.tap(_control('more'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(_control('copy-callsign')).dy,
        lessThan(tester.getTopLeft(_control('copy-handle')).dy),
      );
      expect(
        tester.getTopLeft(_control('copy-handle')).dy,
        lessThan(tester.getTopLeft(_control('rsi')).dy),
      );
      await tester.tap(_control(id));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      if (id != 'rsi') {
        expect(find.text('已复制'), findsOneWidget);
        ScaffoldMessenger.of(tester.element(_control('more')))
            .removeCurrentSnackBar();
      }
    }
    expect(copied, [
      {'text': 'Test Pilot'},
      {'text': '@$_pilot'},
    ]);
    expect(users.rsiHandles, [_pilot]);
    expect(find.textContaining('robertsspaceindustries.com'), findsOneWidget);
  });

  // D117: the friends page's remove / block / unblock in the More menu.
  for (final (relation, expected) in [
    ('friend', ['remove', 'block']),
    ('none', ['block']),
    ('incoming', ['block']),
    ('outgoing', ['block']),
    ('blocked', ['unblock']),
  ]) {
    testWidgets('$relation more menu offers ${expected.join('/')} last', (
      tester,
    ) async {
      await _mount(tester, _Users(relation));
      await tester.tap(_control('more'));
      await tester.pumpAndSettle();
      for (final action in ['remove', 'block', 'unblock']) {
        expect(
          _control('friend-$action'),
          expected.contains(action) ? findsOneWidget : findsNothing,
        );
      }
      final zh = AppStrings.resolve(const Locale('zh', 'CN'));
      for (final action in expected) {
        final text = zh.text('friends.action.$action');
        expect(
          find.text(action == 'unblock' ? text : '$text…'),
          findsOneWidget,
        );
        expect(
          tester.getTopLeft(_control('friend-$action')).dy,
          greaterThan(tester.getTopLeft(_control('rsi')).dy),
        );
      }
    });
  }

  for (final action in ['remove', 'block']) {
    testWidgets('$action asks first; cancel runs nothing, confirm runs it', (
      tester,
    ) async {
      final users = _Users('friend');
      await _mount(tester, users);
      await tester.tap(_control('more'));
      await tester.pumpAndSettle();
      await tester.tap(_control('friend-$action'));
      await tester.pumpAndSettle();
      final zh = AppStrings.resolve(const Locale('zh', 'CN'));
      expect(
        find.byKey(const ValueKey('starbridge-danger-confirm')),
        findsOneWidget,
      );
      expect(
        find.text(zh.text('friends.confirmTitle.$action')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('starbridge-danger-confirm-cancel')),
      );
      await tester.pumpAndSettle();
      expect(users.commands, isEmpty);
      expect(users.socialTargets, hasLength(1));

      await tester.tap(_control('more'));
      await tester.pumpAndSettle();
      await tester.tap(_control('friend-$action'));
      await tester.pumpAndSettle();
      users.relation = action == 'remove' ? 'none' : 'blocked';
      await tester.tap(
        find.byKey(const ValueKey('starbridge-danger-confirm-action')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(users.commands, [(action, 'social-ref')]);
      expect(users.socialTargets, hasLength(2));
      expect(find.text(zh.text('friends.success.$action')), findsOneWidget);
      expect(_control(action == 'remove' ? 'send' : 'blocked'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });
  }

  testWidgets('unblock runs at once without a confirmation', (tester) async {
    final users = _Users('blocked');
    await _mount(tester, users);
    await tester.tap(_control('more'));
    await tester.pumpAndSettle();
    users.relation = 'none';
    await tester.tap(_control('friend-unblock'));
    await tester.pump();
    expect(
      find.byKey(const ValueKey('starbridge-danger-confirm')),
      findsNothing,
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(users.commands, [('unblock', 'social-ref')]);
    expect(_control('send'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('an account switch closes the question and runs nothing', (
    tester,
  ) async {
    final users = _Users('friend');
    await _mount(tester, users);
    await tester.tap(_control('more'));
    await tester.pumpAndSettle();
    await tester.tap(_control('friend-block'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('starbridge-danger-confirm')),
      findsOneWidget,
    );
    users.invalidation.add(null);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('starbridge-danger-confirm')),
      findsNothing,
    );
    expect(users.commands, isEmpty);
    expect(tester.takeException(), isNull);
  });

  // D117 R1 P3: the menu follows the Host's action list and needs a ref.
  testWidgets('the More menu follows the Host action list, not the relation', (
    tester,
  ) async {
    await _mount(tester, _Users('friend')..actions = ['block']);
    await tester.tap(_control('more'));
    await tester.pumpAndSettle();
    expect(_control('friend-block'), findsOneWidget);
    expect(_control('friend-remove'), findsNothing);
  });

  testWidgets('a row without a target ref offers no friend command', (
    tester,
  ) async {
    await _mount(tester, _Users('friend')..targetRef = null);
    await tester.tap(_control('more'));
    await tester.pumpAndSettle();
    for (final action in ['remove', 'block', 'unblock']) {
      expect(_control('friend-$action'), findsNothing);
    }
  });

  // D117 R1 P1: a panel keeps its dialogs in its own navigator; an account
  // switch must close the question there, without touching the root.
  testWidgets('an account switch closes a panel question in its navigator', (
    tester,
  ) async {
    final users = _Users('friend');
    await tester.pumpWidget(
      app(
        Navigator(
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (_) => PanelDialogScope(
              child: Scaffold(
                body: PersonalProfileVisitorActions(
                  port: users,
                  target: _target,
                  callsign: 'Test Pilot',
                  gameHandle: '@$_pilot',
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(_control('more'));
    await tester.pumpAndSettle();
    await tester.tap(_control('friend-remove'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('starbridge-danger-confirm')),
      findsOneWidget,
    );
    users.invalidation.add(null);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const ValueKey('starbridge-danger-confirm')),
      findsNothing,
    );
    expect(users.commands, isEmpty);
  });

  // D117 R1 P2: another visitor in the same place closes the old question.
  testWidgets('a new target closes the old question and runs nothing', (
    tester,
  ) async {
    final users = _Users('friend');
    final target = ValueNotifier<UserTarget>(_target);
    addTearDown(target.dispose);
    await tester.pumpWidget(
      app(
        ValueListenableBuilder<UserTarget>(
          valueListenable: target,
          builder: (_, value, _) => PersonalProfileVisitorActions(
            port: users,
            target: value,
            callsign: 'Test Pilot',
            gameHandle: '@$_pilot',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(_control('more'));
    await tester.pumpAndSettle();
    await tester.tap(_control('friend-block'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('starbridge-danger-confirm')),
      findsOneWidget,
    );
    target.value = const UserTarget.community('community-ref', 'other-ref');
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('starbridge-danger-confirm')),
      findsNothing,
    );
    expect(users.commands, isEmpty);
    expect(tester.takeException(), isNull);
  });

  // Context menu step 2 (audit 3.3): the header right-click reads the same
  // entries as "⋯", with message and relationship commands first.
  for (final (relation, expected) in [
    (
      'none',
      [
        'message',
        'send',
        'copy-callsign',
        'copy-handle',
        'rsi',
        'friend-block',
      ],
    ),
    (
      'incoming',
      [
        'message',
        'accept',
        'reject',
        'copy-callsign',
        'copy-handle',
        'rsi',
        'friend-block',
      ],
    ),
    (
      'outgoing',
      [
        'message',
        'cancel',
        'copy-callsign',
        'copy-handle',
        'rsi',
        'friend-block',
      ],
    ),
    (
      'friend',
      [
        'message',
        'copy-callsign',
        'copy-handle',
        'rsi',
        'friend-remove',
        'friend-block',
      ],
    ),
    ('blocked', ['copy-callsign', 'copy-handle', 'rsi', 'friend-unblock']),
  ]) {
    testWidgets('$relation shared right-click entries', (tester) async {
      final menu = PersonalProfileVisitorMenu();
      await _mount(tester, _Users(relation), menu: menu);
      final entries = menu.entries();
      expect(entries.map((e) => e.id), expected);
      expect(entries.every((e) => e.onActivate != null), isTrue);
      final danger = entries.where((e) => e.tone == StarBridgeMenuTone.danger);
      expect(danger.map((e) => e.id), [
        for (final id in expected)
          if (id == 'friend-remove' || id == 'friend-block') id,
      ]);
    });
  }

  testWidgets('a right-click remove asks first like the "⋯" entry', (
    tester,
  ) async {
    final menu = PersonalProfileVisitorMenu();
    final users = _Users('friend');
    await _mount(tester, users, menu: menu);
    final remove = menu.entries().singleWhere((e) => e.id == 'friend-remove');
    remove.onActivate!(InteractionSource.pointer);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('starbridge-danger-confirm')),
      findsOneWidget,
    );
    expect(users.commands, isEmpty);
    users.invalidation.add(null);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('starbridge-danger-confirm')),
      findsNothing,
    );
    expect(users.commands, isEmpty);
    // An invalidated page offers nothing to a right-click.
    expect(menu.entries(), isEmpty);
  });

  // Home line review: an account switch tells the header at once, so it
  // drops its menu instead of showing an empty one.
  testWidgets('an account switch notifies the shared menu', (tester) async {
    final menu = PersonalProfileVisitorMenu();
    var notified = 0;
    menu.changes.addListener(() => notified++);
    final users = _Users('friend');
    await _mount(tester, users, menu: menu);
    expect(notified, 1);
    expect(menu.entries(), isNotEmpty);
    users.invalidation.add(null);
    await tester.pumpAndSettle();
    expect(notified, 2);
    expect(menu.entries(), isEmpty);
  });

  testWidgets('entries are greyed while a command runs and empty when gone', (
    tester,
  ) async {
    final menu = PersonalProfileVisitorMenu();
    var notified = 0;
    menu.changes.addListener(() => notified++);
    final users = _Users('none')..pending = Completer<FriendCommandResult>();
    await _mount(tester, users, menu: menu);
    expect(notified, 1);
    menu.entries().singleWhere((e) => e.id == 'send').onActivate!(
      InteractionSource.pointer,
    );
    await tester.pump();
    expect(menu.entries().every((e) => e.onActivate == null), isTrue);
    users.pending!.complete(const FriendCommandResult('accepted'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(menu.entries(), isEmpty);
    expect(notified, 2);
  });

  testWidgets('own page copy entries write callsign and @handle', (
    tester,
  ) async {
    final copied = <Object?>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied.add(call.arguments);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    late List<StarBridgeMenuEntry> entries;
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) {
            entries = personalProfileCopyMenuEntries(
              context,
              callsign: ' Test Pilot ',
              gameHandle: '@$_pilot',
            );
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(entries.map((e) => e.id), ['copy-callsign', 'copy-handle']);
    for (final entry in entries) {
      entry.onActivate!(InteractionSource.pointer);
      await tester.pump();
    }
    expect(copied, [
      {'text': 'Test Pilot'},
      {'text': '@$_pilot'},
    ]);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    late List<StarBridgeMenuEntry> none;
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) {
            none = personalProfileCopyMenuEntries(
              context,
              callsign: '',
              gameHandle: '',
            );
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(none, isEmpty);
  });

  testWidgets('without a public handle more menu only offers callsign copy', (
    tester,
  ) async {
    await _mount(tester, _Users('none'), handle: '');
    await tester.tap(_control('more'));
    await tester.pumpAndSettle();
    expect(_control('copy-callsign'), findsOneWidget);
    expect(_control('copy-handle'), findsNothing);
    expect(_control('rsi'), findsNothing);
  });

  testWidgets('a stale invite list read leaves the invite usable', (
    tester,
  ) async {
    // S2 R1 P1-1: a room refresh during the list read (contextChanged) is
    // not a verdict; pressing the button reads the list again.
    final rooms = _Rooms()..targetsError = 'contextChanged';
    await _mount(tester, _Users('friend'), rooms: rooms);
    expect(_button(tester, 'invite').onActivate, isNotNull);
    rooms.targetsError = null;
    await tester.tap(_control('invite'));
    await tester.pumpAndSettle();
    // S2 R2: the press reads the list, then writes exactly once to the
    // matched target; the page may read the list again afterwards.
    final operations = rooms.commands.map((c) => c.operation).toList();
    expect(operations.take(3), [
      RoomOperation.inviteTargets,
      RoomOperation.inviteTargets,
      RoomOperation.invite,
    ]);
    final writes = rooms.commands
        .where((c) => c.operation == RoomOperation.invite)
        .toList();
    expect(writes, hasLength(1));
    expect(writes.single.data['targetRef'], 'room-target');
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('a re-read that finds no match greys the invite again', (
    tester,
  ) async {
    // S2 R2 P1: after a failed first read, a successful read without the
    // person is the verdict: no write, and the button is disabled.
    final rooms = _Rooms()..targetsError = 'contextChanged';
    await _mount(tester, _Users('friend'), rooms: rooms);
    expect(_button(tester, 'invite').onActivate, isNotNull);
    rooms
      ..targetsError = null
      ..target = const RoomInviteTarget(
        'other-ref',
        'Someone else',
        gameId: 'NotThePilot',
      );
    await tester.tap(_control('invite'));
    await tester.pumpAndSettle();
    expect(
      rooms.commands.where((c) => c.operation == RoomOperation.invite),
      isEmpty,
    );
    expect(_button(tester, 'invite').onActivate, isNull);
    expect(find.byTooltip('只能邀请好友'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('a refused friend write shows translated copy', (tester) async {
    // S2 R2 P2: friend failures use the existing friends.<code> keys.
    final users = _Users('none')
      ..pending = (Completer<FriendCommandResult>()
        ..complete(
          const FriendCommandResult('rejected', error: 'targetChanged'),
        ));
    await _mount(tester, users);
    await tester.tap(_control('send'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('这条关系已变化或页面已过期，请刷新后再操作。'), findsOneWidget);
    expect(find.textContaining('friends.'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  test('a revoked port refuses friend writes at once', () async {
    // S2 R1 P1-2: the page learns of a revocation asynchronously; the port
    // itself must not forward the old reference in between.
    final users = _Users('none');
    final port = RevocableUserInteractionPort(users);
    port.revoke();
    final result = await port.execute('send', 'social-ref');
    expect(result.status, 'rejected');
    expect(result.error, 'targetChanged');
    expect(users.commands, isEmpty);
    await port.close();
  });

  testWidgets('UserProfilePage places actions in its header', (tester) async {
    await _mount(tester, _Users('none'), fullPage: true);
    expect(
      find.descendant(
        of: find.byKey(const Key('profile-identity-header')),
        matching: _control('actions'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('narrow visitor header wraps actions below the name', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(330, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await _mount(
      tester,
      _Users('none'),
      fullPage: true,
      locale: const Locale('en', 'US'),
    );
    final name = find.byKey(const Key('profile-steam-name'));
    expect(
      tester.getTopLeft(_control('actions')).dy,
      greaterThan(tester.getBottomLeft(name).dy),
    );
    expect(
      tester.getTopLeft(_control('more')).dy,
      greaterThan(tester.getTopLeft(_control('message')).dy),
    );
    expect(tester.takeException(), isNull);
  });

  // batch113 review P2: the page and the actions share their first read. A
  // header that moves between its wide and narrow layout mounts the actions
  // again; after a friend write that new copy must not get the row read
  // before the write.
  testWidgets('actions mounted again after a write show the new relationship', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final users = _Users('none');
    await _mount(tester, users, fullPage: true);
    expect(users.socialTargets, hasLength(1));
    expect(_control('send'), findsOneWidget);
    users.relation = 'outgoing';
    await tester.tap(_control('send'));
    await tester.pumpAndSettle();
    expect(_control('cancel'), findsOneWidget);
    tester.view.physicalSize = const Size(600, 1000);
    await tester.pumpAndSettle();
    expect(_control('cancel'), findsOneWidget);
    expect(_control('send'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  for (final preview in [false, true]) {
    testWidgets(
      'owner profile has no social controls when preview is $preview',
      (tester) async {
        final module = createPersonalProfileModule(
          InMemoryPersonalProfileAdapter.forReview(signedIn: true),
        );
        addTearDown(module.dispose);
        unawaited(module.initialize());
        await tester.pumpWidget(
          app(
            PersonalProfilePage(
              module: module,
              viewState: PersonalProfileViewState()..visitorPreview = preview,
              visitorActions: (_) => const Text('unexpected actions'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('profile-identity-header')),
          findsOneWidget,
        );
        expect(find.text('unexpected actions'), findsNothing);
        expect(_control('actions'), findsNothing);
      },
    );
  }

  test(
    'RSI bridge request has only schema and handle, with no account context',
    () async {
      const name = 'helpSupport.openRsiCitizen';
      final pair = InMemoryBridgeConnection.createPair();
      final session = BridgeClientSession(
        connection: pair.client,
        sessionGeneration: 5,
      );
      final users = BridgeUserInteraction(session);
      final received = <BridgeEnvelope>[];
      final subscription = pair.host.incoming.listen((request) {
        received.add(request);
        pair.host.send(
          BridgeEnvelope(
            protocolVersion: 1,
            messageType: 'response',
            name: request.name,
            correlationId: request.correlationId,
            sessionGeneration: 5,
            status: 'ok',
            payload: const {'schemaVersion': 1, 'opened': true},
          ),
        );
      });
      addTearDown(() async {
        await users.close();
        await subscription.cancel();
        await session.close();
        await pair.host.close();
      });
      expect(await users.openRsiCitizen(_pilot), isFalse);
      session.acceptHostCapabilities([name]);
      expect(await users.openRsiCitizen(_pilot), isTrue);
      expect(received.single.name, name);
      expect(received.single.payload, {'schemaVersion': 1, 'handle': _pilot});
      expect(received.single.accountContext, isNull);
    },
  );

  test('visitor copy resolves in all three locales', () {
    for (final (locale, expected) in [
      (const Locale('zh', 'CN'), ['只有房主能邀请', '只能邀请好友', '查看 RSI 页面', '已复制']),
      (const Locale('zh', 'TW'), ['只有房主能邀請', '只能邀請好友', '查看 RSI 頁面', '已複製']),
      (
        const Locale('en', 'US'),
        [
          'Only the room host can invite',
          'You can only invite friends',
          'View RSI page',
          'Copied',
        ],
      ),
    ]) {
      final strings = AppStrings.resolve(locale);
      const prefix = 'profile.visitor.actions';
      expect(
        [
          'hostOnly',
          'friendsOnly',
          'rsi',
          'copied',
        ].map((k) => strings.text('$prefix.$k')),
        expected,
      );
    }
  });
}
