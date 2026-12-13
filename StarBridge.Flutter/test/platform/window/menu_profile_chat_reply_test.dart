import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/platform/window/menu_preview_window_port.dart';
import 'package:starbridge_flutter/platform/window/menu_profile_navigation.dart';
import 'package:starbridge_flutter/platform/window/method_channel_menu_preview_window.dart';

import '../../app/menu_overlay/menu_preview_window_test.dart' show Lease;

void main() {
  testWidgets('the primary only accepts profile chats for the current opening', (
    tester,
  ) async {
    const channel = MethodChannel('starbridge/menu-primary');
    const codec = StandardMethodCodec();
    const generation = 7;
    final messenger = tester.binding.defaultBinaryMessenger;
    final profiles = _Profiles(), comms = _Comms();
    int? request;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'preview') return null;
      request = (call.arguments as Map)['request'] as int;
      return generation;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final window = MethodChannelMenuPreviewWindow(
      lifetime: MenuWindowLifetime(),
      friends: (_) => _Friends(),
      comms: (publish) => comms..publish = publish,
      profiles: (_) => profiles,
    );
    addTearDown(window.dispose);

    Future<Object?> send(String method, Map<String, Object?> arguments) async {
      Object? reply;
      await messenger.handlePlatformMessage(
        channel.name,
        codec.encodeMethodCall(MethodCall(method, arguments)),
        (bytes) => reply = bytes == null ? null : codec.decodeEnvelope(bytes),
      );
      return reply;
    }

    final opening = window.openLive(
      contextLabel: 'Menu',
      returnLabel: 'Return',
      settingsLabel: 'Settings',
    );
    await tester.pump();
    await send('state', {'request': request, 'state': 'visible'});
    expect(await opening, isTrue);
    await send('friendsVisible', {'opening': generation, 'visible': true});
    await send('profileAction', {
      'opening': generation,
      'window': 'p1',
      'action': 'open',
      'source': 'friends',
      'key': 'f1',
    });
    expect(profiles.window, 'p1');

    Future<Object?> chat({String key = 'p1', int opening = generation}) =>
        send('commsAction', {
          'opening': opening,
          'action': 'profile',
          'key': key,
        });

    expect(await chat(key: 'bad'), {'opened': false});
    expect(await chat(opening: generation - 1), {'opened': false});
    expect(profiles.misses, 0);
    expect(await chat(), {'opened': false});
    expect(profiles.misses, 1);
    expect(comms.visibility, isEmpty);

    profiles.target = const MenuChatTarget('fixture-chat-ref', 'Pilot');
    expect(await chat(), {'opened': true});
    expect(comms.opened, [profiles.target]);
    expect(comms.visibility, [true]);
    await tester.pump(const Duration(seconds: 3));
    expect(comms.visibility.last, isFalse);

    expect(await chat(), {'opened': true});
    await send('commsVisible', {'opening': generation, 'visible': true});
    await tester.pump(const Duration(seconds: 3));
    expect(comms.visibility.last, isTrue);

    comms.acceptsChat = false;
    expect(await chat(), {'opened': false});
    expect(comms.opened, hasLength(2));

    await send('state', {'request': request, 'state': 'hidden'});
    expect(await chat(), {'opened': false});
    expect(comms.visibility.last, isFalse);
  });
}

class _Friends extends Lease implements MenuProfileTargets {
  @override
  MenuProfileTarget? profileTarget(String key) => key == 'f1'
      ? MenuProfileTarget(
          source: 'friends',
          reference: 'fixture-profile-ref',
          query: 'Pilot',
          isCurrent: () => true,
          isAccountCurrent: () => true,
        )
      : null;
}

class _Profiles
    implements MenuProfilesReadLease, MenuChatTargets, MenuProfileChatMisses {
  String? window;
  MenuChatTarget? target;
  int misses = 0;

  @override
  void open(String window, MenuProfileTarget target) => this.window = window;
  @override
  MenuChatTarget? chatTarget(String key) => key == window ? target : null;
  @override
  void chatMissed(String window) => misses++;
  @override
  void refresh(String window) {}
  @override
  void command(String window, String mode, String command) {}
  @override
  void closeWindow(String window) => this.window = null;
  @override
  void hide() => window = null;
  @override
  void dispose() {}
}

class _Comms extends Lease implements MenuCommsReadLease, MenuChatOpener {
  final opened = <MenuChatTarget?>[];
  void Function(Map<String, Object?>)? publish;
  bool acceptsChat = true;
  @override
  void openChat(MenuChatTarget? target) {
    expect(visibility.last, isTrue);
    if (!acceptsChat) return;
    opened.add(target);
    publish?.call({'state': 'loading'});
  }

  @override
  void act(String action, String key) {}
}
