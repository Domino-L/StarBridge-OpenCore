import 'dart:async';
import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_overlay_surface_app.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_profile_view.dart';
import 'package:starbridge_flutter/platform/window/menu_preview_window_port.dart';
import 'package:starbridge_flutter/platform/window/menu_profile_navigation.dart';
import 'package:starbridge_flutter/platform/window/method_channel_menu_profile_chat.dart';

import 'menu_overlay_surface_app_test.dart' show channel, push, snapshot;
import 'menu_profiles_session_test.dart' show fixtureProfile;

final _message = find.byKey(const ValueKey('menu-profile-message'));
final _comms = find.byKey(const ValueKey('menu-panel-comms'));
final _profile = find.byKey(const ValueKey('menu-panel-p1'));
const _opened = {'opened': true, 'profileChatRequest': 1};
const _declined = {'opened': false};

void main() {
  testWidgets('profile waits for an opened reply before showing comms', (
    tester,
  ) async {
    final fixture = await _Surface.mount(tester);
    await fixture.openProfile();
    await fixture.message();
    expect(fixture.commsCalls.single.arguments, {
      'opening': 1,
      'action': 'profile',
      'key': 'p1',
    });
    expect(_comms, findsNothing);
    final primary = _PrimaryChat();
    fixture.replies.single.complete(primary.requestChat(1));
    await fixture.pumpFrames();
    expect(_comms, findsOneWidget);
    expect(fixture.commsCalls.map((call) => call.method), [
      'commsAction',
      'commsVisible',
    ]);
    final visibility = fixture.commsCalls.last.arguments as Map;
    expect(visibility, containsPair('profileChatRequest', 1));
    primary.confirm(visibility);
    await tester.pump(const Duration(seconds: 3));
    expect(primary.selected, _PrimaryChat.target);
  });

  testWidgets('late panel visibility cannot claim another profile chat', (
    tester,
  ) async {
    final fixture = await _Surface.mount(tester);
    await fixture.openProfile();
    await fixture.message();
    final primary = _PrimaryChat();
    final reply = primary.requestChat(1);
    expect(reply, _opened);
    fixture.replies.single.complete(reply);
    await fixture.pumpFrames();
    expect(_comms, findsOneWidget);
    final visibility = fixture.commsCalls.last.arguments as Map;
    expect(visibility, containsPair('profileChatRequest', 1));

    // The surface received success on time, but the primary has not seen
    // its visibility notification. Let that preparation expire.
    await tester.pump(const Duration(seconds: 3));
    expect(primary.visible, isFalse);
    expect(primary.selected, isNull);
    expect(primary.requestChat(2), {'opened': true, 'profileChatRequest': 2});
    expect(primary.selected, _PrimaryChat.target);
    primary.confirm(visibility);
    expect(primary.visible, isTrue);
    expect(primary.selected, isNull);
  });

  testWidgets('a declined profile request leaves the existing notice visible', (
    tester,
  ) async {
    final fixture = await _Surface.mount(tester);
    await fixture.openProfile();
    await fixture.message();
    fixture.replies.single.complete(_declined);
    await fixture.profileView(revision: 2, missed: true);
    await fixture.pumpFrames();
    expect(_comms, findsNothing);
    expect(find.text('好友关系正在更新，请稍后再点“发消息”。'), findsOneWidget);
  });

  testWidgets('a profile reply after three seconds cannot open comms', (
    tester,
  ) async {
    final fixture = await _Surface.mount(tester);
    await fixture.openProfile();
    await fixture.message();
    await tester.pump(const Duration(seconds: 3));
    fixture.replies.single.complete(_opened);
    await fixture.pumpFrames();
    expect(_comms, findsNothing);
  });

  testWidgets('a channel error leaves comms closed without an exception', (
    tester,
  ) async {
    final fixture = await _Surface.mount(tester);
    await fixture.openProfile();
    await fixture.message();
    fixture.replies.single.completeError(PlatformException(code: 'closed'));
    await fixture.pumpFrames();
    expect(_comms, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('only the latest click on the profile can open comms', (
    tester,
  ) async {
    final fixture = await _Surface.mount(tester);
    await fixture.openProfile();
    await fixture.message();
    await fixture.message();
    fixture.replies[0].complete(_opened);
    await tester.pump();
    expect(_comms, findsNothing);
    fixture.replies[1].complete(_declined);
    await fixture.pumpFrames();
    expect(_comms, findsNothing);

    await fixture.message();
    await fixture.message();
    fixture.replies[3].complete(_opened);
    await fixture.pumpFrames();
    expect(_comms, findsOneWidget);
    fixture.replies[2].complete(_declined);
    await tester.pump();
  });

  for (final reason in ['closing the profile', 'hiding', 'reopening']) {
    testWidgets('a reply is ignored after $reason', (tester) async {
      final fixture = await _Surface.mount(tester);
      await fixture.openProfile();
      await fixture.message();
      if (reason == 'closing the profile') {
        await tester.tap(find.byKey(const ValueKey('menu-close-p1')));
      } else {
        await push(tester, snapshot(1, wanted: false));
        if (reason == 'reopening') await fixture.show(2);
      }
      await fixture.pumpFrames();
      expect(_profile, findsNothing);
      fixture.replies.single.complete(_opened);
      await fixture.pumpFrames();
      expect(_comms, findsNothing);
    });
  }

  testWidgets('the friend row still shows comms before sending its action', (
    tester,
  ) async {
    final fixture = await _Surface.mount(tester);
    await fixture.friendMenu();
    await tester.tap(find.text('发消息'));
    await fixture.pumpFrames();
    expect(_comms, findsOneWidget);
    final calls = fixture.commsCalls.toList();
    expect(calls.map((call) => call.method), ['commsVisible', 'commsAction']);
    expect(calls.first.arguments, containsPair('visible', true));
    expect(calls.last.arguments, containsPair('action', 'friend'));
    expect(calls.last.arguments, containsPair('key', 'f1'));
  });
}

final class _Surface {
  _Surface(this.tester);

  final WidgetTester tester;
  final calls = <MethodCall>[];
  final replies = <Completer<Object?>>[];

  Future<void> pumpFrames() async {
    // Loading indicators can tick indefinitely. Advance only the frames
    // needed for the menu route, panel transition and platform callbacks.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 200));
  }

  Iterable<MethodCall> get commsCalls => calls.where(
    (call) => call.method == 'commsVisible' || call.method == 'commsAction',
  );

  static Future<_Surface> mount(WidgetTester tester) async {
    final fixture = _Surface(tester);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1600, 900);
    addTearDown(tester.view.reset);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      fixture.calls.add(call);
      if (call.method == 'ready') return snapshot(0, wanted: false);
      if (call.method == 'commsAction' &&
          (call.arguments as Map)['action'] == 'profile') {
        final reply = Completer<Object?>();
        fixture.replies.add(reply);
        return reply.future;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(const MenuOverlaySurfaceApp());
    await fixture.pumpFrames();
    await fixture.show(1);
    await tester.tap(find.byKey(const ValueKey('menu-tool-friends')));
    await fixture.pumpFrames();
    await fixture._view('friendsView', 1, {
      'state': 'ready',
      'interactive': true,
      'section': 'friends',
      'query': '',
      'feedback': '',
      'busy': false,
      'requiresRefresh': false,
      'incoming': 0,
      'actions': {'f1': ['remove']},
      'chatKeys': ['f1'],
      'rows': [
        {
          'key': 'f1',
          'name': 'Fixture friend',
          'presence': 'offline',
          'relation': 'friend',
        },
      ],
    });
    return fixture;
  }

  Future<void> show(int opening) async {
    await push(tester, {
      ...snapshot(opening),
      'workspacePreview': true,
      'liveFriends': true,
      'liveComms': true,
    });
    await pumpFrames();
  }

  Future<void> friendMenu() async {
    final row = find.byKey(const ValueKey('friend-open-f1'));
    final click = await tester.startGesture(
      tester.getCenter(row),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await click.up();
    await pumpFrames();
  }

  Future<void> openProfile() async {
    await friendMenu();
    await tester.tap(find.text('查看个人页面'));
    await tester.pump();
    expect(_profile, findsOneWidget);
    await profileView(revision: 1);
    await pumpFrames();
  }

  Future<void> message() async {
    // The button is already visible in the 1600x900 view. ensureVisible would
    // scroll it under the profile window's title bar, where taps hit the bar.
    final previousCommsCallCount = commsCalls.length;
    final previousWarningSetting = WidgetController.hitTestWarningShouldBeFatal;
    WidgetController.hitTestWarningShouldBeFatal = true;
    try {
      await tester.tap(_message, warnIfMissed: true);
    } finally {
      WidgetController.hitTestWarningShouldBeFatal = previousWarningSetting;
    }
    await tester.pump();
    expect(
      commsCalls.skip(previousCommsCallCount),
      contains(
        isA<MethodCall>()
            .having((call) => call.method, 'method', 'commsAction')
            .having((call) => call.arguments, 'arguments',
                containsPair('action', 'profile')),
      ),
      reason: 'Tapping menu-profile-message must send a new profile commsAction.',
    );
  }

  Future<void> profileView({required int revision, bool missed = false}) =>
      _view('profileView', revision, {
        'window': 'p1',
        ...MenuProfileView.encode(fixtureProfile),
        'social': {
          'relationship': 'friend',
          'actions': ['remove'],
          'chat': !missed,
        },
        if (missed) 'friendBusy': true,
        if (missed) 'chatMissed': 1,
      });

  Future<void> _view(
    String method,
    int revision,
    Map<String, Object?> view,
  ) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall(method, {
          'opening': 1,
          'revision': revision,
          'payload': jsonEncode(view),
        }),
      ),
      (_) {},
    );
    await tester.pump();
  }
}

final class _PrimaryChat
    implements
        MenuCommsReadLease,
        MenuChatOpener,
        MenuProfilesReadLease,
        MenuChatTargets {
  static const target = MenuChatTarget('fixture-chat-ref', 'Fixture friend');
  final opening = MenuProfileChatOpening();
  MenuChatTarget? selected;
  bool visible = false;

  Map<String, Object?> requestChat(int id) => opening.dispatch(
    {'opening': 1, 'action': 'profile', 'key': 'p1', 'profileChatRequest': id},
    opening: 1,
    profiles: this,
    friends: null,
    comms: this,
    obtainComms: () => this,
    bindAvatars: (_) {},
  )!;

  void confirm(Map<dynamic, dynamic> arguments) =>
      opening.updateVisibility(true, arguments['profileChatRequest'], this);

  @override
  MenuChatTarget? chatTarget(String key) => key == 'p1' ? target : null;

  @override
  void openChat(MenuChatTarget? target) {
    expect(visible, isTrue);
    selected = target;
    opening.commsViewPublished();
  }

  @override
  void show(bool visible) {
    this.visible = visible;
    if (!visible) selected = null;
  }

  @override
  void act(String action, String key) {}
  @override
  void closeWindow(String window) {}
  @override
  void command(String window, String mode, String command) {}
  @override
  void dispose() {}
  @override
  void hide() {}
  @override
  void open(String window, MenuProfileTarget target) {}
  @override
  void refresh(String window) {}
}
