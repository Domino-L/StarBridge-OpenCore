import 'dart:convert';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/composition/social_window_actions.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_app.dart';
import 'package:starbridge_flutter/app/social_windows/social_window_binding.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_controller.dart';
import 'package:starbridge_flutter/features/notifications/notification_inbox_row.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance.dart';
import 'package:starbridge_flutter/features/points_shop/points_scope.dart';
import 'package:starbridge_flutter/features/points_shop/points_shop_presentation.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

import '../../features/friends/social_layout_test.dart' show loadFonts, size;
import 'social_window_test.dart' show Port, native;

const _pointsReference = '00000000000000000000000000000001';

class _Balance implements PointsBalanceSource {
  @override
  final ValueNotifier<PointsBalanceState> state = ValueNotifier(
    const PointsBalanceKnown(800),
  );
}

class _Inbox extends NotificationInboxController {
  _Inbox() : super(null) {
    ready = true;
    items = [
      InboxItem(
        _pointsReference,
        'system',
        'normal',
        'Points received',
        'Updated',
        DateTime(2026),
        true,
        'points_shop',
        '',
        true,
      ),
    ];
  }

  @override
  Future<bool> refresh({bool quiet = false, bool reuseFresh = false}) async =>
      true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadFonts);

  testWidgets(
    'popup follows primary availability and routes points shop clicks',
    (t) async {
      size(t, const Size(600, 850));
      const primary = MethodChannel('starbridge/notifications-primary');
      const surface = MethodChannel('starbridge/notifications-surface');
      final messenger = t.binding.defaultBinaryMessenger;
      final balance = _Balance(), focus = PointsShopFocus(), inbox = _Inbox();
      final opened = <String>[];
      final navigations = <String>[];
      late BuildContext primaryContext;
      await t.pumpWidget(
        PointsScope(
          balance: balance,
          focus: focus,
          child: Actions(
            actions: {
              OpenDestinationIntent: CallbackAction<OpenDestinationIntent>(
                onInvoke: (intent) => opened.add(intent.route),
              ),
            },
            child: Builder(
              builder: (context) {
                primaryContext = context;
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      // Keep the primary context mounted beside the separate window engine.
      final primaryTree = t.widget<PointsScope>(find.byType(PointsScope));
      final binding = SocialWindowBinding(
        kind: 'notifications',
        messages: Port(),
        inbox: inbox,
        pointsShopAvailable: () => pointsShopAvailable(primaryContext),
        pointsShopChanges: balance.state,
        navigate: (route) async {
          navigations.add(route);
          if (route == pointsShopRoute) openPointsShop(primaryContext);
        },
      );
      var popupMounted = false;
      messenger.setMockMethodCallHandler(primary, (call) async {
        if (call.method == 'show') return true;
        if (call.method == 'snapshot' && popupMounted) {
          await native(surface.name, 'snapshot', call.arguments);
        }
        return null;
      });
      messenger.setMockMethodCallHandler(surface, (call) async {
        if (call.method == 'ready') return binding.snapshot;
        if (call.method == 'rpc') {
          return native(primary.name, 'rpc', call.arguments);
        }
        return true;
      });
      addTearDown(() {
        binding.dispose();
        inbox.dispose();
        balance.state.dispose();
        focus.dispose();
        messenger.setMockMethodCallHandler(primary, null);
        messenger.setMockMethodCallHandler(surface, null);
      });
      await binding.open();
      expect(
        (jsonDecode(binding.snapshot['view'] as String)
            as Map)['pointsShopAvailable'],
        isTrue,
      );
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Stack(
            children: [
              primaryTree,
              const SocialWindowApp(kind: 'notifications'),
            ],
          ),
        ),
      );
      popupMounted = true;
      await t.pumpAndSettle();
      await native(surface.name, 'viewportActive', true);
      await t.pumpAndSettle();
      final button = find.byWidgetPredicate(
        (w) =>
            w is StarBridgeActionButton &&
            w.controlKey ==
                const ValueKey(('notification-destination', _pointsReference)),
      );
      expect(
        t.element(button).getInheritedWidgetOfExactType<PointsScope>(),
        isNull,
        reason: 'the detached engine cannot inherit the primary points scope',
      );
      expect(
        t
            .element(button)
            .getInheritedWidgetOfExactType<PointsShopAvailabilityScope>()
            ?.available,
        isTrue,
        reason: 'the popup must receive the primary availability projection',
      );
      expect(t.widget<StarBridgeActionButton>(button).onActivate, isNotNull);
      await t.tap(button);
      await t.pumpAndSettle();
      expect(navigations, [
        pointsShopRoute,
      ], reason: 'binding allows /points-shop');
      expect(opened, [pointsShopRoute]);

      // A stale popup callback still goes through the primary check.
      balance.state.value = const PointsBalanceHidden();
      await native(primary.name, 'rpc', {
        'opening': binding.snapshot['opening'],
        'scope': binding.scope,
        'op': 'navigate',
        'route': pointsShopRoute,
      });
      expect(opened, [pointsShopRoute]);
      await t.pumpAndSettle();
      expect(t.widget<StarBridgeActionButton>(button).onActivate, isNull);
      final reason = shopText(t.element(button), 'notLive');
      expect(find.textContaining(reason), findsWidgets);
      final row = find.byType(NotificationInboxRow);
      final mouse = await t.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      final menuPosition = t.getTopRight(row) + const Offset(-6, 6);
      await mouse.addPointer(location: menuPosition);
      await mouse.down(menuPosition);
      await mouse.up();
      await mouse.removePointer();
      await t.pumpAndSettle();
      final menu = find.byKey(const Key('notification-menu-destination'));
      // The popup's suite renders menu entries as SuitePressable.
      final entry = t.widget(menu);
      expect(
        entry is MenuItemButton
            ? entry.onPressed
            : (entry as SuitePressable).onPressed ?? entry.onActivate,
        isNull,
      );
      expect(find.text(reason), findsOneWidget);
      await t.tapAt(const Offset(5, 5));
      balance.state.value = const PointsBalanceKnown(800);
      await t.pumpAndSettle();
      expect(
        t.element(button).getInheritedWidgetOfExactType<PointsScope>(),
        isNull,
        reason: 'the detached engine cannot inherit the primary points scope',
      );
      expect(
        t
            .element(button)
            .getInheritedWidgetOfExactType<PointsShopAvailabilityScope>()
            ?.available,
        isTrue,
        reason: 'the popup must receive the primary availability projection',
      );
      expect(t.widget<StarBridgeActionButton>(button).onActivate, isNotNull);
      expect(t.takeException(), isNull);
      popupMounted = false;
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'primary composition rechecks availability before shop navigation',
    (t) async {
      const primary = MethodChannel('starbridge/notifications-primary');
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        primary,
        (call) async => call.method == 'show' ? true : null,
      );
      final composition = AppComposition.forTest(
        windowChrome: InMemoryWindowChrome(),
      );
      final balance = _Balance();
      final focus = PointsShopFocus();
      final opened = <String>[];
      final bypassed = <String>[];
      late BuildContext primaryContext;
      await t.pumpWidget(
        PointsScope(
          balance: balance,
          focus: focus,
          // Like StarBridgeShell: the binding's context sits above the
          // shell's Actions, so an intent from it reaches no handler.
          child: Builder(
            builder: (context) {
              primaryContext = context;
              return Actions(
                actions: {
                  OpenDestinationIntent: CallbackAction<OpenDestinationIntent>(
                    onInvoke: (intent) => opened.add(intent.route),
                  ),
                },
                child: const SizedBox(),
              );
            },
          ),
        ),
      );
      final binding = composeSocialWindow(
        kind: 'notifications',
        composition: composition,
        context: primaryContext,
        navigate: (route) async => bypassed.add(route),
        openProfile: (_) async {},
      );
      addTearDown(() {
        binding.dispose();
        composition.dispose();
        balance.state.dispose();
        focus.dispose();
        messenger.setMockMethodCallHandler(primary, null);
      });
      await binding.open();
      Future<Object?> request() => native(primary.name, 'rpc', {
        'opening': binding.snapshot['opening'],
        'scope': binding.scope,
        'op': 'navigate',
        'route': pointsShopRoute,
      });
      await request();
      expect(bypassed, [pointsShopRoute]);
      balance.state.value = const PointsBalanceHidden();
      await request();
      expect(bypassed, [pointsShopRoute]);
      expect(opened, isEmpty);
      expect(
        (jsonDecode(binding.snapshot['view'] as String)
            as Map)['pointsShopAvailable'],
        isFalse,
      );
      await t.pumpWidget(const SizedBox());
    },
  );
}
