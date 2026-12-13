import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/feature_registry.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/shell_layout_mode.dart';
import 'package:starbridge_flutter/app/shell/widgets/attention_badge.dart';
import 'package:starbridge_flutter/app/shell/widgets/top_bar_actions.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_native_icon_action.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

void main() {
  const reasons = {
    'socialWindow.unavailable': [
      '窗口暂时打不开，请稍后再试',
      '視窗暫時打不開，請稍後再試',
      'The window could not open. Try again shortly.',
    ],
    'socialWindow.signInRequired': [
      '登录后可用，其他工具不受影响',
      '登入後可用，其他工具不受影響',
      'Available after sign-in. Other tools still work.',
    ],
    'socialWindow.windowsOnly': [
      '仅 Windows 版提供独立窗口',
      '僅 Windows 版提供獨立視窗',
      'Separate windows are only on Windows.',
    ],
  };
  test('window status copy covers all three languages', () {
    for (final entry in reasons.entries) {
      for (var i = 0; i < AppStrings.supportedLocales.length; i++) {
        expect(
          AppStrings.resolve(AppStrings.supportedLocales[i]).text(entry.key),
          entry.value[i],
        );
      }
    }
  });

  for (final platform in [TargetPlatform.windows, TargetPlatform.linux]) {
    for (final signedIn in [false, true]) {
      testWidgets(
        'social top actions on $platform signedIn=$signedIn',
        variant: TargetPlatformVariant.only(platform),
        (tester) async {
          final activated = <String>[],
              prepared = <String>[],
              prefetched = <String>[];
          final count = ValueNotifier(7);
          addTearDown(count.dispose);
          final descriptors = [
            for (final kind in ['messages', 'friends', 'notifications'])
              FeatureDescriptor(
                id: kind,
                route: '/$kind',
                labelKey: 'navigation.$kind',
                descriptionKey: '',
                icon: StarBridgeIconSemantic.friends,
                navigationRegion: NavigationRegion.topBar,
                order: 0,
                attentionCount: count,
                prefetch: () async => prefetched.add(kind),
                buildDestination: (_) => const SizedBox.shrink(),
              ),
          ];
          final enabled = platform == TargetPlatform.windows && signedIn;
          final reason = platform != TargetPlatform.windows
              ? reasons['socialWindow.windowsOnly']!.first
              : reasons['socialWindow.signInRequired']!.first;
          await tester.pumpWidget(
            scopedApp(
              Scaffold(
                body: Center(
                  child: TopBarActions(
                    descriptors: descriptors,
                    accountMenuDestinations: const [],
                    projection: InMemoryShellChrome.connectedProjection
                        .copyWith(accountSignedIn: signedIn),
                    mode: ShellLayoutMode.wide,
                    onSelect: (descriptor) => activated.add(descriptor.id),
                    onPrepareWindow: (descriptor) async =>
                        prepared.add(descriptor.id),
                    onAccountLogin: () {},
                    onAccountLogout: () {},
                    onAccountIssueAction: () {},
                  ),
                ),
              ),
              InteractionSuite.standard,
            ),
          );
          await tester.pumpAndSettle();
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          await mouse.addPointer(location: const Offset(1, 1));
          for (final descriptor in descriptors) {
            final finder = find.byKey(ValueKey('top-action-${descriptor.id}'));
            final button = tester.widget<IconButton>(finder);
            final action = tester.widget<StarBridgeNativeIconAction>(
              find.ancestor(
                of: finder,
                matching: find.byType(StarBridgeNativeIconAction),
              ),
            );
            expect(button.onPressed != null, enabled);
            expect(action.onActivate != null, enabled);
            expect(
              tester
                  .widget<AttentionBadge>(
                    find.byKey(ValueKey('activity-${descriptor.id}')),
                  )
                  .count,
              7,
            );
            if (!enabled) {
              expect(action.label, contains(descriptor.id == 'messages' && platform == TargetPlatform.windows && !signedIn ? '登录后可以聊天' : reason));
              expect(
                button.style!.foregroundColor!.resolve({WidgetState.disabled}),
                tester.element(finder).tokens.colors.textDisabled,
              );
            }
            await mouse.moveTo(tester.getCenter(finder));
            await tester.pump(const Duration(milliseconds: 600));
            if (!enabled) expect(find.text(action.label), findsOneWidget);
            await tester.tap(finder);
            await tester.pumpAndSettle();
            await mouse.moveTo(const Offset(1, 1));
            await tester.pump(const Duration(seconds: 2));
            // Request the wrapper's keyboard focus in the disabled case.
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            final focus =
                button.focusNode ??
                tester
                    .widget<Focus>(
                      find
                          .ancestor(of: finder, matching: find.byType(Focus))
                          .first,
                    )
                    .focusNode;
            focus!.requestFocus();
            await tester.pump(const Duration(milliseconds: 600));
            if (!enabled) expect(find.text(action.label), findsOneWidget);
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
            await tester.pumpAndSettle();
          }
          expect(
            activated,
            enabled
                ? [
                    'messages',
                    'messages',
                    'friends',
                    'friends',
                    'notifications',
                    'notifications',
                  ]
                : isEmpty,
          );
          expect(
            prepared.toSet(),
            enabled ? {'messages', 'friends', 'notifications'} : isEmpty,
          );
          expect(
            prefetched.toSet(),
            enabled ? {'messages', 'friends', 'notifications'} : isEmpty,
          );
          await mouse.removePointer();
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }
}
