import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_context_region.dart';
import 'package:starbridge_flutter/features/common/user_interaction.dart';
import 'package:starbridge_flutter/features/common/user_profile_page.dart';
import 'package:starbridge_flutter/features/friends/friends_module.dart';
import 'package:starbridge_flutter/features/personal_profile/bridge_personal_profile_adapter.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_models.dart';

import 'profile_polish_regression_test.dart' show app;

/// Context menu batch 2, profile (R1 P2-1/P2-2): the real client visitor page
/// — header right-click offers the visitor "⋯" entries, survives the header
/// changing layout, greys while an action runs, confirms removal, and gives
/// keyboard focus back after closing.
const _target = UserTarget.community('community-ref', 'member-ref');
final _name = find.byKey(const Key('profile-steam-name'));
Finder _item(String id) => find.byKey(ValueKey('profile-visitor-context-$id'));

class _Users implements UserInteractionPort {
  _Users(this.relation);
  String relation;
  Completer<FriendCommandResult>? pending;
  final commands = <String>[];
  final invalidation = StreamController<void>.broadcast();

  @override
  Stream<void> get invalidations => invalidation.stream;

  @override
  Future<FriendRow?> social(UserTarget target) async => FriendRow(
    'Test Pilot',
    'Pilot_42',
    relation,
    DateTime.utc(2026),
    targetRef: 'social-ref',
    chatTargetRef: 'message-ref',
    actions: friendActionsFor(relation),
  );

  @override
  Future<FriendCommandResult> execute(String action, String reference) async {
    commands.add(action);
    if (pending case final result?) return result.future;
    return const FriendCommandResult('accepted');
  }

  @override
  Future<PersonalProfileSnapshot> profile(UserTarget target) async =>
      parsePersonalProfileSnapshot({
        'schemaVersion': 1,
        'editable': false,
        'profile': {
          'visibility': 'public',
          'revision': 1,
          'identity': {'callSign': 'Test Pilot', 'gameHandle': 'Pilot_42'},
          'content': {'introduction': '', 'modules': []},
        },
      });

  @override
  Future<void> close() async {}
}

Future<_Users> _page(WidgetTester t, String relation) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(1440, 1000);
  addTearDown(t.view.reset);
  final users = _Users(relation);
  await t.pumpWidget(
    app(
      UserInteractionScope(
        navigation: UserPageNavigation()..open = (_, _, _) async {},
        port: users,
        child: UserProfilePage(port: users, target: _target),
      ),
    ),
  );
  await t.pumpAndSettle();
  return users;
}

Future<void> _rightClick(WidgetTester t) async {
  final gesture = await t.startGesture(
    t.getCenter(_name),
    kind: PointerDeviceKind.mouse,
    buttons: kSecondaryMouseButton,
  );
  await gesture.up();
  await t.pumpAndSettle();
}

bool _enabled(WidgetTester t, String id) =>
    t.widget<MenuItemButton>(_item(id)).onPressed != null;

void main() {
  testWidgets('friend: header right-click offers the "⋯" entries; removing '
      'asks first', (t) async {
    final users = await _page(t, 'friend');
    await _rightClick(t);
    for (final id in ['message', 'copy-callsign', 'friend-remove']) {
      expect(_item(id), findsOneWidget, reason: id);
    }
    await t.tap(_item('friend-remove'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('starbridge-danger-confirm')), findsOne);
    expect(users.commands, isEmpty, reason: 'nothing runs before confirming');
  });

  testWidgets('the header changing layout keeps the menu working', (t) async {
    await _page(t, 'none');
    for (final width in [700.0, 1440.0, 700.0]) {
      t.view.physicalSize = Size(width, 1000);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull, reason: 'width $width');
    }
    await _rightClick(t);
    expect(_item('message'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('while an action runs, the right-click entries are greyed', (
    t,
  ) async {
    final users = await _page(t, 'none');
    users.pending = Completer<FriendCommandResult>();
    await t.tap(find.byKey(const ValueKey('profile-visitor-send')));
    await t.pump();
    await _rightClick(t);
    expect(_item('message'), findsOneWidget);
    expect(_enabled(t, 'message'), isFalse);
    users.pending!.complete(const FriendCommandResult('accepted'));
    await t.pumpAndSettle();
  });

  testWidgets('keyboard: the menu key opens it from the header, and Esc gives '
      'focus back there', (t) async {
    await _page(t, 'friend');
    FocusNode? avatar;
    for (var i = 0; i < 40 && avatar == null; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      final node = FocusManager.instance.primaryFocus;
      node?.context?.visitAncestorElements((element) {
        if (element.widget is StarBridgeContextRegion) {
          avatar = node;
          return false;
        }
        return true;
      });
    }
    expect(avatar, isNotNull, reason: 'Tab reaches the header context menu');
    await t.sendKeyDownEvent(LogicalKeyboardKey.shift);
    await t.sendKeyEvent(LogicalKeyboardKey.f10);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shift);
    await t.pumpAndSettle();
    expect(_item('message'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(_item('message'), findsNothing);
    expect(FocusManager.instance.primaryFocus, same(avatar));
  });
}
