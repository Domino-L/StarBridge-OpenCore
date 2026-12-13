import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/app/runtime/example_scene_control.dart';
import 'package:starbridge_flutter/app/shell/starbridge_shell.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_dialog.dart';
import 'package:starbridge_flutter/features/common/user_interaction.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../../features/friends/social_layout_test.dart' show size;

/// Opening a user page from an avatar menu inside a popup first closes that
/// popup. The popup is closed on the navigator it lives on: when it is not
/// the root (a nested or panel navigator), the root has nothing to pop.
void main() {
  testWidgets('top bar title follows the overlay stack', (tester) async {
    size(tester, const Size(1600, 1000));
    final composition = AppComposition.forTest(
      windowChrome: InMemoryWindowChrome(),
    );
    addTearDown(composition.dispose);
    final navigation = UserPageNavigation();
    await tester.pumpWidget(
      scopedApp(
        StarBridgeShell(
          composition: composition,
          exampleSceneControl: const ExampleSceneControl.hidden(),
          userNavigation: navigation,
        ),
        InteractionSuite.standard,
      ),
    );
    await tester.pumpAndSettle();
    final title = find.descendant(
      of: find.byKey(const ValueKey('shell-title-switcher')),
      matching: find.byType(Text),
    );
    final underlyingTitle = tester.widget<Text>(title).data;
    final underlyingKey = tester.widget<Text>(title).key;

    unawaited(
      navigation.open!(
        tester.element(find.byType(StarBridgeShell)),
        (_) => const Text('Message body'),
        'direct.title',
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(title).data, '私信');
    final messageKey = tester.widget<Text>(title).key;
    expect(messageKey, isNot(underlyingKey));

    unawaited(
      navigation.open!(
        tester.element(find.text('Message body')),
        (_) => const Text('Profile body'),
        'navigation.profile',
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(title).data, '个人页面');
    expect(tester.widget<Text>(title).key, isNot(messageKey));

    Navigator.of(tester.element(find.text('Profile body'))).pop();
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(title).data, '私信');
    expect(tester.widget<Text>(title).key, messageKey);
    Navigator.of(tester.element(find.text('Message body'))).pop();
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(title).data, underlyingTitle);
    expect(tester.widget<Text>(title).key, underlyingKey);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a popup on a nested navigator closes before the user page '
      'opens', (tester) async {
    size(tester, const Size(1600, 1000));
    final composition = AppComposition.forTest(
      windowChrome: InMemoryWindowChrome(),
    );
    addTearDown(composition.dispose);
    final navigation = UserPageNavigation();
    final nested = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      scopedApp(
        Navigator(
          key: nested,
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (_) => StarBridgeShell(
              composition: composition,
              exampleSceneControl: const ExampleSceneControl.hidden(),
              userNavigation: navigation,
            ),
          ),
        ),
        InteractionSuite.standard,
      ),
    );
    await tester.pumpAndSettle();
    expect(navigation.open, isNotNull);

    late BuildContext popupContext;
    unawaited(
      showStarBridgeDialog<void>(
        tester.element(find.byType(StarBridgeShell)),
        useRootNavigator: false,
        builder: (context) {
          popupContext = context;
          return const AlertDialog(title: Text('Avatar popup'));
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Avatar popup'), findsOneWidget);
    expect(
      Navigator.of(popupContext),
      same(nested.currentState),
      reason: 'the popup lives on the nested navigator, not the root',
    );

    unawaited(
      navigation.open!(
        popupContext,
        (_) => const Text('User page body'),
        'navigation.profile',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Avatar popup'), findsNothing);
    expect(find.text('User page body'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
