import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/app/shell/widgets/shell_workspace_frame.dart';
import 'package:starbridge_flutter/features/party_rooms/example_party_rooms_adapter.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_module.dart';
import 'package:starbridge_flutter/features/party_rooms/room_activity_page.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_page.dart';
import 'package:starbridge_flutter/features/settings/desktop_notification_test_button.dart';
import 'package:starbridge_flutter/platform/host/desktop_notification_port.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

import 'desktop_notification_test.dart' show DesktopFake;
import '../friends/social_layout_test.dart' show app, loadFonts;

import 'package:starbridge_flutter/features/direct_messages/direct_messages_page.dart';
import 'package:starbridge_flutter/features/communities/communities_page.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:starbridge_flutter/features/tools/exec_hangar_page.dart';
import 'package:starbridge_flutter/features/party_rooms/party_rooms_page.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_page.dart';

class _DirectDesktop extends _Desktop
    implements DesktopNotificationDestinationPort {
  String destination = 'directMessages';
  @override
  Future<String?> consumeDestination(DesktopReminderActivation value) async =>
      valid && isCurrent(value) ? destination : null;
}

class _Desktop extends DesktopFake
    implements
        DesktopNotificationActivationPort,
        DesktopNotificationDiagnostics {
  final clicks = StreamController<DesktopReminderActivation>.broadcast();
  int generation = 1;
  bool valid = true;
  @override
  Stream<DesktopReminderActivation> get activations => clicks.stream;
  @override
  bool isCurrent(DesktopReminderActivation value) =>
      value.generation == generation;
  @override
  Future<bool> consume(DesktopReminderActivation value) async =>
      valid && isCurrent(value);
  @override
  Future<DesktopNotificationTestResult> testDesktop() async =>
      const DesktopNotificationTestResult(false, 'doNotDisturb');
}

class _Rooms implements PartyRoomsPort {
  final example = ExamplePartyRoomsAdapter();
  Completer<RoomReadResult>? pending;
  int reads = 0;
  @override
  Future<RoomReadResult> read() {
    reads++;
    return pending?.future ?? example.read();
  }

  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<void> close() async {
    await example.close();
  }
}

// Opening a social window requires an authenticated account. Keep the native
// failure/navigation assertions below focused on an otherwise available entry.
AppComposition _socialComposition(
  DesktopNotificationPort desktop,
  PartyRoomsPort rooms,
) => AppComposition.forTest(
  windowChrome: InMemoryWindowChrome(),
  desktopNotifications: desktop,
  partyRoomsPort: rooms,
  accountPort: InMemoryAccountAdapter.forReview(AccountReviewState.signedIn),
  shellChrome: InMemoryShellChrome(
    initial: InMemoryShellChrome.connectedProjection.copyWith(
      accountSignedIn: true,
    ),
  ),
);

void main() {
  setUpAll(loadFonts);
  final shows = <String>[];
  var allowShow = true;
  setUp(() {
    shows.clear();
    allowShow = true;
    for (final kind in ['friends', 'messages', 'notifications']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel('starbridge/$kind-primary'), (
            call,
          ) async {
            if (call.method == 'show') shows.add(kind);
            return call.method == 'show' && allowShow;
          });
    }
  });
  tearDown(() {
    for (final kind in ['friends', 'messages', 'notifications']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            MethodChannel('starbridge/$kind-primary'),
            null,
          );
    }
  });
  void expectHomeWorkspace(WidgetTester tester, AppComposition composition) {
    expect(
      tester
          .widget<ShellWorkspaceNavigator>(find.byType(ShellWorkspaceNavigator))
          .navigation
          .selected,
      same(composition.features.home),
    );
  }

  for (final destination in [
    'friendRequests',
    'notificationInbox',
    'roomReminders',
  ]) {
    testWidgets(
      '$destination opening failure keeps the workspace and reports it',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        allowShow = false;
        final desktop = _DirectDesktop()..destination = destination;
        final composition = _socialComposition(desktop, _Rooms());
        await tester.pumpWidget(StarBridgeApp(composition: composition));
        await tester.pumpAndSettle();
        desktop.clicks.add(DesktopReminderActivation('d' * 32, 1));
        await tester.pumpAndSettle();
        expect(shows, [
          destination == 'friendRequests' ? 'friends' : 'notifications',
        ]);
        expectHomeWorkspace(tester, composition);
        expect(find.text('窗口暂时打不开，请稍后再试'), findsOneWidget);

        expect(find.byType(NotificationInboxPage), findsNothing);
        await tester.pumpWidget(const SizedBox());
        await desktop.clicks.close();
      },
    );
  }
  testWidgets(
    'official fleet notification opens its actual fleet route without room reads',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final desktop = _DirectDesktop()..destination = 'officialFleet';
      final rooms = _Rooms();
      final composition = AppComposition.forTest(
        windowChrome: InMemoryWindowChrome(),
        desktopNotifications: desktop,
        partyRoomsPort: rooms,
      );
      await tester.pumpWidget(StarBridgeApp(composition: composition));
      await tester.pumpAndSettle();
      final reads = rooms.reads;
      desktop.clicks.add(DesktopReminderActivation('f' * 32, 1));
      await tester.pumpAndSettle();
      expect(find.byType(OfficialFleetPage), findsOneWidget);
      expect(find.byType(CommunitiesPage), findsNothing);
      expect(rooms.reads, reads);
      await tester.pumpWidget(const SizedBox());
      await desktop.clicks.close();
    },
  );
  testWidgets(
    'hangar notification opens tools without reading room reminders',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final desktop = _DirectDesktop()..destination = 'execHangar';
      final rooms = _Rooms();
      final composition = AppComposition.forTest(
        windowChrome: InMemoryWindowChrome(),
        desktopNotifications: desktop,
        partyRoomsPort: rooms,
      );
      await tester.pumpWidget(StarBridgeApp(composition: composition));
      await tester.pumpAndSettle();
      final reads = rooms.reads;
      desktop.clicks.add(DesktopReminderActivation('e' * 32, 1));
      await tester.pumpAndSettle();
      expect(find.byType(ExecHangarPage), findsOneWidget);
      expect(rooms.reads, reads);
      await tester.pumpWidget(const SizedBox());
      await desktop.clicks.close();
    },
  );
  testWidgets(
    'inbox destination opens actual room invitations without joining',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final rooms = _Rooms();
      final navigation = ValueNotifier<OpenDestinationIntent?>(null);
      addTearDown(navigation.dispose);
      final composition = AppComposition.forTest(
        windowChrome: InMemoryWindowChrome(),
        partyRoomsPort: rooms,
      );
      await tester.pumpWidget(
        StarBridgeApp(composition: composition, navigationRequests: navigation),
      );
      await tester.pumpAndSettle();
      navigation.value = const OpenDestinationIntent('/rooms/invitations');
      await tester.pumpAndSettle();
      expect(find.byType(PartyRoomsPage), findsOneWidget);
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(rooms.reads, greaterThan(0));
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'friend notification opens inbox window without room reads',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final desktop = _DirectDesktop()..destination = 'notificationInbox';
      final rooms = _Rooms();
      final composition = _socialComposition(desktop, rooms);
      await tester.pumpWidget(StarBridgeApp(composition: composition));
      await tester.pumpAndSettle();
      final reads = rooms.reads;
      desktop.clicks.add(DesktopReminderActivation('d' * 32, 1));
      await tester.pumpAndSettle();
      expect(find.byType(NotificationInboxPage), findsNothing);
      expect(shows, ['notifications']);
      expectHomeWorkspace(tester, composition);
      expect(find.byType(DirectMessagesPage), findsNothing);
      expect(rooms.reads, reads);
      await tester.pumpWidget(const SizedBox());
      await desktop.clicks.close();
    },
  );
  testWidgets(
    'friend-request notification opens friends window',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final desktop = _DirectDesktop()..destination = 'friendRequests';
      final rooms = _Rooms();
      final composition = _socialComposition(desktop, rooms);
      await tester.pumpWidget(StarBridgeApp(composition: composition));
      await tester.pumpAndSettle();
      desktop.clicks.add(DesktopReminderActivation('e' * 32, 1));
      await tester.pumpAndSettle();

      expect(shows, ['friends']);
      expectHomeWorkspace(tester, composition);
      expect(find.byType(NotificationInboxPage), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await desktop.clicks.close();
    },
  );
  testWidgets(
    'organization notification opens directory without room reads',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final desktop = _DirectDesktop()..destination = 'communities';
      final rooms = _Rooms();
      final composition = AppComposition.forTest(
        windowChrome: InMemoryWindowChrome(),
        desktopNotifications: desktop,
        partyRoomsPort: rooms,
      );
      await tester.pumpWidget(StarBridgeApp(composition: composition));
      await tester.pumpAndSettle();
      final reads = rooms.reads;
      desktop.clicks.add(DesktopReminderActivation('c' * 32, 1));
      await tester.pumpAndSettle();
      expect(find.byType(CommunitiesPage), findsOneWidget);
      expect(find.byType(RoomActivityPage), findsNothing);
      expect(rooms.reads, reads);
      await tester.pumpWidget(const SizedBox());
      await desktop.clicks.close();
    },
  );
  testWidgets(
    'private notification opens messages window without refreshing room activity',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final desktop = _DirectDesktop();
      final rooms = _Rooms();
      final composition = _socialComposition(desktop, rooms);
      await tester.pumpWidget(StarBridgeApp(composition: composition));
      await tester.pumpAndSettle();
      final reads = rooms.reads;
      desktop.clicks.add(DesktopReminderActivation('b' * 32, 1));
      await tester.pumpAndSettle();
      expect(find.byType(DirectMessagesPage), findsNothing);
      expect(shows, ['messages']);
      expectHomeWorkspace(tester, composition);
      expect(rooms.reads, reads);
      await tester.pumpWidget(const SizedBox());
      await desktop.clicks.close();
    },
  );
  test(
    'notification refresh waits for background read and then reads afresh',
    () async {
      final port = _Rooms()..pending = Completer<RoomReadResult>();
      final module = PartyRoomsModule(port);
      final background = module.refresh();
      final fresh = module.refreshForNotification();
      expect(port.reads, 1);
      final pending = port.pending!;
      port.pending = null;
      pending.complete(await port.example.read());
      await background;
      expect(await fresh, isTrue);
      expect(port.reads, 2);
      module.dispose();
    },
  );
  testWidgets(
    'native suppression reason is readable and does not resubmit',
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
    (tester) async {
      final port = _Desktop();
      await tester.pumpWidget(
        app(DesktopNotificationTestButton(port: port, enabled: true)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('notification-desktop-test')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Windows 免打扰已开启'), findsOneWidget);
      expect(port.shown, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await port.clicks.close();
    },
  );

  for (final scenario in ['valid', 'revoked', 'changedAccount']) {
    testWidgets(
      'desktop click navigation: $scenario',
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final desktop = _Desktop()..valid = scenario != 'revoked';
        final rooms = _Rooms();
        final composition = _socialComposition(desktop, rooms);
        await tester.pumpWidget(StarBridgeApp(composition: composition));
        await tester.pumpAndSettle();
        final initialReads = rooms.reads;
        if (scenario == 'changedAccount') {
          rooms.pending = Completer<RoomReadResult>();
        }
        desktop.clicks.add(DesktopReminderActivation('a' * 32, 1));
        await tester.pump();
        if (scenario == 'changedAccount') {
          desktop.generation++;
          rooms.pending!.complete(await rooms.example.read());
        }
        await tester.pumpAndSettle();
        expect(find.byType(NotificationInboxPage), findsNothing);
        expect(shows, scenario == 'valid' ? ['notifications'] : isEmpty);
        expectHomeWorkspace(tester, composition);
        if (scenario == 'valid') expect(rooms.reads, greaterThan(initialReads));
        if (scenario == 'revoked') {
          expect(find.textContaining('暂时无法打开这条提醒'), findsOneWidget);
        }
        await tester.pumpWidget(const SizedBox());
        await desktop.clicks.close();
      },
    );
  }
}
