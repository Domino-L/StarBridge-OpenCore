import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/local_notification_listener.dart';
import 'package:starbridge_flutter/features/settings/notification_settings_channels.dart';

import 'local_notification_test.dart' show Fixture;
import 'desktop_notification_test.dart' show DesktopFake;
import '../friends/social_layout_test.dart' show app, size, loadFonts;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);

  test('overlay capability and saved preference round trip; old Host remains unavailable', () async {
    final f = Fixture();
    await f.start();
    addTearDown(f.close);
    expect(
      f.module.projection.value.settings!.overlayDeliveryAvailable,
      isFalse,
    );
    await f.module.save(f.module.projection.value.settings!);
    expect(f.requests.last.payload.containsKey('overlayEnabled'), isFalse);
    f.value['overlayEnabled'] = true;
    await f.module.refresh();
    final value = f.module.projection.value.settings!;
    expect(value.overlayDeliveryAvailable, isTrue);
    expect(value.channels.overlayEnabled, isTrue);
    expect(
      await f.module.save(
        value.copyWith(
          channels: value.channels.copyWith(overlayEnabled: false),
        ),
      ),
      isTrue,
    );
    expect(f.requests.last.payload['overlayEnabled'], false);
    expect(
      f.module.projection.value.settings!.channels.overlayEnabled,
      isFalse,
    );
    f.value['overlayEnabled'] = 'true';
    expect((await f.adapter.read()).settings, isNull);
  });

  testWidgets(
    // D580: no card repeats what the overlay showed in game.
    'room invite the overlay already showed is not shown again (D580)',
    (tester) async {
      size(tester, const Size(1200, 850));
      final f = Fixture();
      f.value.addAll({'overlayEnabled': true, 'windowsEnabled': true});
      await f.start();
      addTearDown(f.close);
      final desktop = DesktopFake();
      await tester.pumpWidget(
        app(
          LocalNotificationListener(
            events: f.adapter.reminders,
            settings: f.module,
            desktop: desktop,
            child: const SizedBox(),
          ),
        ),
      );
      for (final state in [
        AppLifecycleState.resumed,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
        f.adapter.onRoomReminder({
          'schemaVersion': 1,
          'revision': 0,
          'invitations': 1,
          'applications': 0,
          'desktopEligible': true,
          'overlayHandled': true,
        });
        await tester.pumpAndSettle();
        expect(desktop.shown, isEmpty);
      }
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    },
  );
  testWidgets(
    // In 0.7.4, an unknown overlay result uses the client fallback.
    'unknown overlay result shows an in-app toast or a desktop card',
    (tester) async {
      size(tester, const Size(1200, 850));
      final f = Fixture();
      f.value.addAll({'overlayEnabled': true, 'windowsEnabled': true});
      await f.start();
      addTearDown(f.close);
      final desktop = DesktopFake();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(
        app(
          LocalNotificationListener(
            events: f.adapter.reminders,
            settings: f.module,
            desktop: desktop,
            child: const SizedBox(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      void emit(int invitations) => f.adapter.onRoomReminder({
        'schemaVersion': 1,
        'revision': f.value['revision'],
        'invitations': invitations,
        'applications': 0,
        'desktopEligible': true,
        'overlayOutcome': 'unknown',
      });
      final toast = find.byKey(const Key('starbridge-notification-toast'));

      emit(1);
      await tester.pumpAndSettle();
      expect(toast, findsOneWidget);
      expect(desktop.shown, isEmpty);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      emit(2);
      // Paused apps do not schedule a frame for the overlay removal.
      tester.binding.scheduleForcedFrame();
      await tester.pumpAndSettle();
      expect(toast, findsNothing);
      expect(desktop.shown, hasLength(1));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'repeated unknown room reminder submits one desktop card',
    (tester) async {
      size(tester, const Size(1200, 850));
      final f = Fixture();
      f.value.addAll({'overlayEnabled': true, 'windowsEnabled': true});
      await f.start();
      addTearDown(f.close);
      final desktop = DesktopFake();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(
        app(
          LocalNotificationListener(
            events: f.adapter.reminders,
            settings: f.module,
            desktop: desktop,
            child: const SizedBox(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      final reminder = {
        'schemaVersion': 1,
        'revision': f.value['revision'],
        'invitations': 1,
        'applications': 0,
        'desktopEligible': true,
        'overlayOutcome': 'unknown',
        'reminderId': 'a' * 32,
      };

      f.adapter.onRoomReminder(reminder);
      await tester.pumpAndSettle();
      expect(desktop.shown, hasLength(1));
      final clearsAfterFirstDelivery = desktop.clears;

      f.adapter.onRoomReminder(reminder);
      await tester.pumpAndSettle();
      expect(desktop.shown, hasLength(1));
      expect(desktop.clears, clearsAfterFirstDelivery);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox());
    },
  );
  for (final resend in [false, true]) {
    testWidgets(
      resend
          ? 'the same room reminder ID keeps the original in-app toast'
          : 'distinct room reminder IDs each show an in-app toast',
      (tester) async {
        size(tester, const Size(1200, 850));
        final f = Fixture();
        f.value.addAll({'windowsEnabled': false, 'inAppEnabled': true});
        await f.start();
        addTearDown(f.close);
        final desktop = DesktopFake();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpWidget(
          app(
            LocalNotificationListener(
              events: f.adapter.reminders,
              settings: f.module,
              desktop: desktop,
              child: const SizedBox(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final reminder = {
          'schemaVersion': 1,
          'revision': f.value['revision'],
          'invitations': 1,
          'applications': 0,
          'overlayOutcome': 'unknown',
          'reminderId': 'a' * 32,
        };
        final toast = find.byKey(const Key('starbridge-notification-toast'));

        f.adapter.onRoomReminder(reminder);
        await tester.pumpAndSettle();
        expect(toast, findsOneWidget);
        final firstToast = tester.element(toast);

        f.adapter.onRoomReminder(
          resend ? reminder : {...reminder, 'reminderId': 'b' * 32},
        );
        await tester.pumpAndSettle();
        expect(toast, findsOneWidget);
        expect(
          tester.element(toast),
          resend ? same(firstToast) : isNot(same(firstToast)),
        );
        expect(desktop.shown, isEmpty);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
  testWidgets(
    // Re-review #11: a confirmed not-shown reminder still reaches the user.
    'room invite the overlay confirmed it did not show becomes a card (re-review #11)',
    (tester) async {
      size(tester, const Size(1200, 850));
      final f = Fixture();
      f.value.addAll({'overlayEnabled': true, 'windowsEnabled': true});
      await f.start();
      addTearDown(f.close);
      final desktop = DesktopFake();
      await tester.pumpWidget(
        app(
          LocalNotificationListener(
            events: f.adapter.reminders,
            settings: f.module,
            desktop: desktop,
            child: const SizedBox(),
          ),
        ),
      );
      for (final state in [
        AppLifecycleState.resumed,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
        f.adapter.onRoomReminder({
          'schemaVersion': 1,
          'revision': 0,
          'invitations': 1,
          'applications': 0,
          'desktopEligible': true,
          'overlayOutcome': 'notShown',
        });
        await tester.pumpAndSettle();
        expect(
          desktop.shown,
          hasLength(state == AppLifecycleState.paused ? 1 : 0),
        );
      }
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    },
  );

  testWidgets(
    'ordinary mode reuses the existing overlay toggle only with real capability',
    (tester) async {
      size(tester, const Size(1200, 850));
      final f = Fixture();
      await f.start();
      addTearDown(f.close);
      Future<void> show() async {
        await tester.pumpWidget(
          app(
            SingleChildScrollView(
              child: NotificationChannelPanel(
                settings: f.module.projection.value.settings!,
                enabled: true,
                showSound: false,
                onSave: f.module.save,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await show();
      expect(
        find.byKey(const Key('notification-channel-overlay')),
        findsNothing,
      );
      f.value['overlayEnabled'] = true;
      await f.module.refresh();
      await show();
      expect(
        find.byKey(const Key('notification-channel-overlay')),
        findsOneWidget,
      );
      expect(find.textContaining('不会自动打开浮层'), findsOneWidget);
      expect(tester.takeException(), isNull);
      size(tester, const Size(390, 850));
      await show();
      expect(tester.takeException(), isNull);
    },
  );
}
