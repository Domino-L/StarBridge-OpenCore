import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/friends_window/friends_window_binding.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_friends_session.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:starbridge_flutter/app/runtime/example_scene_control.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/starbridge_shell.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_app.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_binding.dart';
import 'package:starbridge_flutter/features/friends/friends_module.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';
import 'package:starbridge_flutter/shared/guide/guide_controller.dart';
import 'package:starbridge_flutter/shared/guide/guide_scope.dart';
import 'package:starbridge_flutter/shared/guide/guide_state.dart';
import 'package:starbridge_flutter/shared/guide/guide_state_adapters.dart';
import 'package:starbridge_flutter/shared/guide/guide_windows_notice.dart';

import '../../features/friends/social_layout_test.dart' as layout;
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import 'social_window_test.dart' as social;

class _Notice implements GuideWindowsNoticePort {
  @override
  final ValueNotifier<GuideWindowsNoticeState> state = ValueNotifier(
    GuideWindowsNoticeState.off,
  );
  Completer<bool>? pending;
  bool succeeds = true;
  int enables = 0;
  @override
  Future<bool> enable() async {
    enables++;
    final ok = pending == null ? succeeds : await pending!.future;
    if (ok) state.value = GuideWindowsNoticeState.on;
    return ok;
  }

  @override
  Widget testButton() => const Text('Settings test only');
}

class _Guide {
  _Guide({void Function(String)? navigate, bool hasPort = true}) {
    hub = GuideHub(
      controller: controller,
      online: online,
      navigate: navigate ?? (_) {},
      windowsNotice: hasPort ? notice : null,
    );
  }
  final reload = ChangeNotifier();
  late final controller = GuideController(
    InMemoryGuideState(const GuideState(available: true, eligible: true)),
    reload: reload,
  );
  final online = ValueNotifier(true);
  final notice = _Notice();
  late final GuideHub hub;
  void dispose() {
    hub.dispose();
    controller.dispose();
    reload.dispose();
    online.dispose();
    notice.state.dispose();
  }
}

class _Inbox extends NotificationInboxController {
  _Inbox() : super(null) {
    ready = true;
    items = [
      InboxItem(
        'a' * 32,
        'system',
        'normal',
        'Fixture notice',
        'Fixture body',
        DateTime.now(),
        true,
        '',
        '',
        true,
      ),
    ];
  }
  @override
  Future<bool> refresh({bool quiet = false, bool reuseFresh = false}) async =>
      true;
}

// Real primary binding and secondary renderer, with only the native relay
// replaced. Both snapshots and button calls cross the production codec.
class _Window {
  _Window(this.tester, GuideHub? hub) {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(primary, (call) async {
      if (call.method == 'show') shows++;
      if (call.method == 'snapshot') {
        pushes.add(call.arguments as Map);
        if (rendering) {
          await social.native(surface.name, 'snapshot', call.arguments);
        }
      }
      return call.method == 'show';
    });
    binding = SocialWindowBinding(
      kind: 'notifications',
      messages: social.Port(),
      inbox: inbox,
      navigate: (_) async {},
      guide: hub,
    );
    messenger.setMockMethodCallHandler(surface, (call) async {
      if (call.method == 'ready') return binding.snapshot;
      if (call.method == 'rpc') {
        calls.add(Map.of(call.arguments as Map));
        return social.native(primary.name, 'rpc', call.arguments);
      }
      return true;
    });
  }
  static const primary = MethodChannel('starbridge/notifications-primary');
  static const surface = MethodChannel('starbridge/notifications-surface');
  final WidgetTester tester;
  final inbox = _Inbox();
  late final SocialWindowBinding binding;
  bool rendering = false;
  int shows = 0;
  final calls = <Map>[];
  final pushes = <Map>[];
  Map get view => jsonDecode(binding.snapshot['view'] as String) as Map;
  Future<Object?> act(String op) => social.native(primary.name, 'rpc', {
    'opening': binding.snapshot['opening'],
    'scope': binding.scope,
    'op': 'windowsNotice',
    'args': {'op': op},
  });
  Future<void> mount() async {
    expect(await binding.open(), isTrue);
    rendering = true;
    await tester.pumpWidget(const SocialWindowApp(kind: 'notifications'));
    await tester.pumpAndSettle();
  }

  Future<void> dispose() async {
    rendering = false;
    await tester.pumpWidget(const SizedBox());
    binding.dispose();
    inbox.dispose();
    await tester.pump();
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(primary, null);
    messenger.setMockMethodCallHandler(surface, null);
  }
}

class _RequestPort implements FriendsPort, FriendsCommandPort {
  final result = Completer<FriendCommandResult>();
  final commands = <(String, String)>[];
  FriendsSnapshot directory({String? query}) => FriendsSnapshot(
    groups: {},
    query: query,
    results: [
      if (query != null)
        FriendRow(
          'New pilot',
          'Fixture',
          'none',
          DateTime(2026),
          targetRef: 'fixture-target',
          actions: ['send'],
        ),
    ],
  );
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  bool get commandsAvailable => true;
  @override
  Future<FriendsReadResult> read({String? query}) async => FriendsReadResult(
    FriendsReadState.ready,
    snapshot: directory(query: query),
  );
  @override
  Future<FriendCommandResult> execute(String action, String targetRef) {
    commands.add((action, targetRef));
    return result.future;
  }

  @override
  void cancelPending() {}
  @override
  Future<void> close() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(layout.loadFonts);

  testWidgets(
    'notice enable relays busy, failure, success and close with pushed snapshots',
    (t) async {
      layout.size(t, const Size(340, 700));
      final guide = _Guide();
      await t.pump();
      final window = _Window(t, guide.hub);
      addTearDown(() async {
        await window.dispose();
        guide.dispose();
      });
      await window.mount();
      final card = find.byKey(const Key('notification-popup-notice'));
      expect(card, findsOneWidget);
      expect(
        t.getTopLeft(card).dy,
        lessThan(t.getTopLeft(find.text('Fixture notice')).dy),
      );
      expect(find.text('Settings test only'), findsNothing);
      guide.notice.pending = Completer<bool>();
      await t.tap(find.byKey(const Key('guide-notice-enable')));
      await t.pump();
      expect(
        t
            .widget<GuideWindowsNoticeCardView>(
              find.byType(GuideWindowsNoticeCardView),
            )
            .busy,
        isTrue,
      );
      expect(window.calls.last['op'], 'windowsNotice');
      expect(window.calls.last['args'], {'op': 'enable'});
      expect(guide.controller.value.done, isNot(contains('notify')));
      guide.notice.pending!.complete(false);
      await t.pumpAndSettle();
      expect(find.byKey(const Key('guide-notice-failed')), findsOneWidget);
      expect(find.byKey(const Key('guide-notice-off')), findsOneWidget);
      guide.notice.pending = null;
      final before = window.pushes.length;
      await t.tap(find.byKey(const Key('guide-notice-enable')));
      await t.pumpAndSettle();
      expect(guide.notice.enables, 2);
      expect(guide.controller.value.done, contains('notify'));
      expect(guide.hub.windowsNoticeEnabledHere.value, isTrue);
      expect(find.byKey(const Key('guide-notice-on')), findsOneWidget);
      expect(window.pushes.length, greaterThan(before));
      guide.hub.visit('/tools');
      await t.pumpAndSettle();
      expect(
        card,
        findsOneWidget,
        reason: 'main-window navigation does not retire a detached card',
      );
      await t.tap(find.byKey(const Key('guide-notice-close')));
      await t.pumpAndSettle();
      expect(window.calls.last['args'], {'op': 'close'});
      expect(guide.hub.windowsNoticeEnabledHere.value, isFalse);
      expect(guide.hub.windowsNoticeRequested.value, isFalse);
      expect(window.view['windowsNotice'], isNull);
      expect(
        jsonDecode(window.pushes.last['view'] as String)['windowsNotice'],
        isNull,
      );
      expect(card, findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'pending notice enable survives reopen and duplicate enable shares success',
    (t) async {
      layout.size(t, const Size(340, 700));
      final guide = _Guide();
      await t.pump();
      final window = _Window(t, guide.hub);
      addTearDown(() async {
        await window.dispose();
        guide.dispose();
      });
      await window.mount();
      guide.notice.pending = Completer<bool>();
      await t.tap(find.byKey(const Key('guide-notice-enable')));
      await t.pump();
      expect(window.view['windowsNotice'], {
        'on': false,
        'busy': true,
        'failed': false,
      });
      final oldOpening = window.binding.snapshot['opening'];
      await social.native(_Window.primary.name, 'hidden', {
        'opening': oldOpening,
      });
      window.rendering = false;
      await t.pumpWidget(const SizedBox());
      await window.mount();
      expect(window.binding.snapshot['opening'], isNot(oldOpening));
      expect(window.view['windowsNotice'], {
        'on': false,
        'busy': true,
        'failed': false,
      });
      expect(
        t
            .widget<GuideWindowsNoticeCardView>(
              find.byType(GuideWindowsNoticeCardView),
            )
            .busy,
        isTrue,
      );
      // Even a duplicate RPC from the new opening must join the pending save.
      var completed = false;
      final duplicate = window.act('enable').then((result) {
        completed = true;
        return result;
      });
      await t.pump();
      expect(completed, isFalse);
      expect(guide.notice.enables, 1);
      expect(find.byKey(const Key('guide-notice-failed')), findsNothing);
      guide.notice.pending!.complete(true);
      await t.pumpAndSettle();
      expect(await duplicate, isTrue);
      expect(window.view['windowsNotice'], {
        'on': true,
        'busy': false,
        'failed': false,
      });
      expect(guide.controller.value.done, contains('notify'));
      expect(find.byKey(const Key('guide-notice-on')), findsOneWidget);
      expect(find.byKey(const Key('guide-notice-failed')), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  for (final retire in ['opening', 'scope', 'guide', 'epoch']) {
    testWidgets('notice enable rejects a retired $retire reply', (t) async {
      layout.size(t, const Size(340, 700));
      final guide = _Guide(), next = _Guide();
      await t.pump();
      final window = _Window(t, guide.hub);
      addTearDown(() async {
        await window.dispose();
        guide.dispose();
        next.dispose();
      });
      await window.mount();
      guide.notice.pending = Completer<bool>();
      final pending = window.act('enable');
      await t.pump();
      Future<void>? stale;
      if (retire == 'opening') {
        stale = expectLater(
          pending,
          throwsA(
            isA<PlatformException>().having(
              (error) => error.code,
              'code',
              'window.stale',
            ),
          ),
        );
        await social.native(_Window.primary.name, 'hidden', {
          'opening': window.binding.snapshot['opening'],
        });
        await window.binding.open();
        await social.native(
          _Window.surface.name,
          'snapshot',
          window.binding.snapshot,
        );
      } else if (retire == 'scope') {
        stale = expectLater(
          pending,
          throwsA(
            isA<PlatformException>().having(
              (error) => error.code,
              'code',
              'window.stale',
            ),
          ),
        );
        window.binding.invalidate();
      } else if (retire == 'guide') {
        window.binding.guide = next.hub;
      } else {
        guide.reload.notifyListeners();
      }
      await t.pumpAndSettle();
      guide.notice.pending!.complete(true);
      await t.pumpAndSettle();
      if (stale != null) {
        await stale;
      } else {
        expect(await pending, isFalse);
      }
      expect(next.hub.windowsNoticeEnabledHere.value, isFalse);
      expect(next.controller.value.done, isNot(contains('notify')));
      if (retire == 'opening') {
        expect(window.view['windowsNotice'], {
          'on': true,
          'busy': false,
          'failed': false,
        });
      } else {
        expect(guide.hub.windowsNoticeEnabledHere.value, isFalse);
        expect(guide.controller.value.done, isNot(contains('notify')));
      }
      expect(find.byKey(const Key('guide-notice-failed')), findsNothing);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets(
    'later marks done, clears request and removes the card across reopen',
    (t) async {
      layout.size(t, const Size(340, 700));
      final guide = _Guide();
      await t.pump();
      guide.hub.windowsNoticeRequested.value = true;
      final window = _Window(t, guide.hub);
      addTearDown(() async {
        await window.dispose();
        guide.dispose();
      });
      await window.mount();
      await t.tap(find.byKey(const Key('guide-notice-later')));
      await t.pumpAndSettle();
      expect(window.calls.last['args'], {'op': 'later'});
      expect(guide.notice.enables, 0);
      expect(guide.controller.value.done, contains('notify'));
      expect(guide.hub.windowsNoticeRequested.value, isFalse);
      expect(window.view['windowsNotice'], isNull);
      expect(find.byKey(const Key('notification-popup-notice')), findsNothing);
      await window.binding.open();
      await t.pumpAndSettle();
      expect(window.view['windowsNotice'], isNull);
      // An explicit checklist request can still present the switch after a skip.
      guide.hub.windowsNoticeRequested.value = true;
      await t.pumpAndSettle();
      expect(find.byKey(const Key('guide-notice-off')), findsOneWidget);
      expect(window.view['windowsNotice'], {
        'on': false,
        'busy': false,
        'failed': false,
      });
    },
  );

  testWidgets(
    'absent hub or port and unavailable states send null, with no card',
    (t) async {
      layout.size(t, const Size(340, 700));
      final window = _Window(t, null);
      final guide = _Guide(), noPort = _Guide(hasPort: false);
      addTearDown(() async {
        await window.dispose();
        guide.dispose();
        noPort.dispose();
      });
      await window.mount();
      expect(window.view['windowsNotice'], isNull);
      expect(find.byType(GuideWindowsNoticeCardView), findsNothing);
      expect(await window.act('enable'), isFalse);
      window.binding.guide = noPort.hub;
      await t.pumpAndSettle();
      expect(window.view['windowsNotice'], isNull);
      window.binding.guide = guide.hub;
      for (final state in [
        GuideWindowsNoticeState.loading,
        GuideWindowsNoticeState.unavailable,
        GuideWindowsNoticeState.on,
      ]) {
        guide.notice.state.value = state;
        await t.pumpAndSettle();
        expect(window.view['windowsNotice'], isNull);
        expect(find.byType(GuideWindowsNoticeCardView), findsNothing);
      }
      guide.notice.state.value = GuideWindowsNoticeState.off;
      await t.pumpAndSettle();
      expect(find.byKey(const Key('guide-notice-off')), findsOneWidget);
    },
  );

  testWidgets(
    'main shell checklist notification opens the window with the card requested',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (t) async {
      layout.size(t, const Size(1600, 1000));
      final requests = ValueNotifier<OpenDestinationIntent?>(null);
      final guide = _Guide(
        navigate: (route) => requests.value = OpenDestinationIntent(route),
      );
      final composition = AppComposition.forTest(
        windowChrome: InMemoryWindowChrome(),
        accountPort: InMemoryAccountAdapter.forReview(
          AccountReviewState.signedIn,
        ),
        shellChrome: InMemoryShellChrome(
          initial: InMemoryShellChrome.connectedProjection.copyWith(
            accountSignedIn: true,
          ),
        ),
      );
      final shows = <Map>[], pushes = <Map>[];
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_Window.primary, (call) async {
        if (call.method == 'show') shows.add(call.arguments as Map);
        if (call.method == 'snapshot') pushes.add(call.arguments as Map);
        return call.method == 'show';
      });
      addTearDown(() async {
        await t.pumpWidget(const SizedBox());
        await t.pump();
        composition.dispose();
        guide.dispose();
        requests.dispose();
        messenger.setMockMethodCallHandler(_Window.primary, null);
      });
      await t.pump();
      await t.pumpWidget(
        scopedApp(
          GuideScope(
            hub: guide.hub,
            child: StarBridgeShell(
              composition: composition,
              navigationRequests: requests,
              exampleSceneControl: const ExampleSceneControl.hidden(),
            ),
          ),
          InteractionSuite.standard,
        ),
      );
      await t.pumpAndSettle();
      final button = find.byKey(const Key('guide-checklist-notify-go'));
      // The checklist follows the hero in a lazily built, zero-cache list.
      // ensureVisible alone cannot find a button that has not been built yet.
      await t.scrollUntilVisible(
        button,
        500,
        scrollable: find.descendant(
          of: find.byKey(const Key('home-page-scroll')),
          matching: find.byType(Scrollable),
        ),
      );
      await t.pumpAndSettle();
      expect(button, findsOneWidget);
      await t.tap(button);
      await t.pumpAndSettle();
      expect(requests.value?.route, '/notifications');
      expect(shows, hasLength(1));
      expect(guide.hub.windowsNoticeRequested.value, isTrue);
      expect(jsonDecode(shows.single['view'] as String)['windowsNotice'], {
        'on': false,
        'busy': false,
        'failed': false,
      });
      guide.notice.state.value = GuideWindowsNoticeState.on;
      await t.pumpAndSettle();
      expect(pushes, isNotEmpty);
      expect(jsonDecode(pushes.last['view'] as String)['windowsNotice'], {
        'on': true,
        'busy': false,
        'failed': false,
      });
      expect(t.takeException(), isNull);
    },
  );

  for (final status in ['accepted', 'rejected', 'unknown']) {
    testWidgets('friend window marks guide only for confirmed send: $status', (
      t,
    ) async {
      const channel = MethodChannel('starbridge/friends-primary');
      final messenger = t.binding.defaultBinaryMessenger;
      Map latest = {};
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'snapshot' || call.method == 'show') {
          latest = call.arguments as Map;
        }
        return call.method == 'show';
      });
      final guide = _Guide(), port = _RequestPort();
      await t.pump();
      final binding = FriendsWindowBinding(
        guide: guide.hub,
        create: (publish) => MenuFriendsSession(port, publish),
        openChat: (_, _) async {},
        openMessages: (_) async {},
        openProfile: (_) async {},
      );
      addTearDown(() async {
        binding.dispose();
        await t.pump();
        guide.dispose();
        messenger.setMockMethodCallHandler(channel, null);
      });
      expect(await binding.open(), isTrue);
      await t.pump();
      Future<Object?> act(String action, String key, String value) {
        final view = jsonDecode(latest['view'] as String) as Map;
        return social.native(channel.name, 'action', {
          'opening': latest['opening'],
          'revision': latest['revision'],
          'scope': view['scope'],
          'action': action,
          'key': key,
          'value': value,
        });
      }

      await act('search', '', 'New pilot');
      await t.pump();
      final view = jsonDecode(latest['view'] as String) as Map;
      final key = ((view['rows'] as List).single as Map)['key'] as String;
      await act('run', key, 'send');
      expect(port.commands, [('send', 'fixture-target')]);
      expect(guide.controller.value.done, isNot(contains('friend')));
      port.result.complete(
        FriendCommandResult(status, directory: port.directory()),
      );
      await t.pumpAndSettle();
      expect(
        guide.controller.value.done.contains('friend'),
        status == 'accepted',
      );
      // Cancel the session timer before testWidgets checks pending timers.
      binding.dispose();
      await t.pump();
    });
  }
}
