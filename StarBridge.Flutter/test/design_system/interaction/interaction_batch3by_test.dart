import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/feature_registry.dart';
import 'package:starbridge_flutter/app/presence/manual_presence.dart';
import 'package:starbridge_flutter/app/shell/chrome/shell_chrome_projection.dart';
import 'package:starbridge_flutter/app/shell/widgets/account_identity_button.dart';
import 'package:starbridge_flutter/app/shell/widgets/account_menu.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_activation_origin.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_segmented_control.dart';
import 'package:starbridge_flutter/platform/window/native_viewport_visibility.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_wallpaper_backdrop.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_wallpaper_catalog.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import 'interaction_batch3i_test.dart' show scopedApp;
import '../../app/presence/manual_presence_test.dart' show state;
import 'interaction_batch3bt_test.dart' show hit;
import 'interaction_batch3bw_test.dart' show frames;

const menuProjection = ShellChromeProjection(
  overlay: OverlaySceneProjection(
    options: [],
    preferredSceneId: null,
    actualSceneId: null,
    canChange: false,
  ),
  accountLabel: '测试舰长',
  presenceKey: 'presence.online',
  syncKey: 'sync.idle',
  friendAttentionCount: 0,
  notificationCount: 0,
  accountSignedIn: true,
);

class MenuFixture {
  final source = ValueNotifier(state(PresenceVisibility.online));
  late final controller = ManualPresenceController(
    source: source,
    write: (mode, scope) async {
      writes.add((mode, scope));
      await pending?.future;
      if (fail) throw StateError('Synthetic failure');
      if (confirm && source.value.scope == scope) {
        source.value = state(mode, scope: scope);
      }
    },
  );
  Completer<void>? pending;
  bool fail = false, confirm = true;
  ShellChromeProjection projection = menuProjection;
  bool destination = true;
  ValueNotifier<String>? wallpaper;
  final writes = <(PresenceVisibility, Object)>[];
  final actions = <(String, InteractionSource)>[];
  static const descriptor = FeatureDescriptor(
    id: 'sample',
    route: '/sample',
    labelKey: 'top.account',
    descriptionKey: 'top.account',
    icon: StarBridgeIconSemantic.account,
    navigationRegion: NavigationRegion.accountMenu,
    order: 1,
    availability: FeatureAvailability.comingSoon,
  );
  Widget get home => AccountMenu(
    destinations: destination ? [descriptor] : [],
    projection: projection,
    expanded: true,
    manualPresence: controller,
    wallpaperId: wallpaper,
    wallpaperBuilder: wallpaper == null
        ? null
        : (id) => PersonalProfileWallpaperBackdrop(
            wallpaperId: PersonalProfileWallpaperCatalog.cardWallpaperId(id),
            quietFailure: true,
          ),
    onSelect: (d) => actions.add((d.id, currentStarBridgeActivationSource)),
    onLogin: () => actions.add(('login', currentStarBridgeActivationSource)),
    onLogout: () => actions.add(('logout', currentStarBridgeActivationSource)),
    onIssueAction: () =>
        actions.add(('issue', currentStarBridgeActivationSource)),
  );
  Future<void> clean(WidgetTester t) async {
    if (pending case final p? when !p.isCompleted) p.complete();
    await t.pumpWidget(const SizedBox());
    await t.pump();
    controller.dispose();
    source.dispose();
    wallpaper?.dispose();
  }
}

Future<void> openMenu(
  WidgetTester t,
  MenuFixture h,
  InteractionSuite suite, [
  String input = 'pointer',
]) async {
  await t.pumpWidget(scopedApp(h.home, suite));
  await t.pumpAndSettle();
  final key = h.projection.accountSignedIn
      ? 'account-identity-command'
      : 'account-command';
  if (input == 'keyboard') {
    await press(t, LogicalKeyboardKey.tab);
    await press(t, LogicalKeyboardKey.arrowDown);
  } else {
    await hit(t, input, key);
  }
  await frames(t);
  expect(nativeViewportMenus.value, 1);
}

final presenceSwitch = find.byKey(const Key('account-presence-switch'));
final onlineSegment = find.descendant(
  of: presenceSwitch,
  matching: find.text('在线'),
);
final invisibleSegment = find.descendant(
  of: presenceSwitch,
  matching: find.text('隐身'),
);
const invisibleNote = '好友列表里你显示为离线，仍可收发私信。';
const onlineNote = '游戏中会自动显示，不用手动切换。';

StarBridgeSegmentedControl<PresenceVisibility> presenceControl(
  WidgetTester t,
) => t.widget(
  find.ancestor(
    of: presenceSwitch,
    matching: find.byType(StarBridgeSegmentedControl<PresenceVisibility>),
  ),
);

Future<void> press(WidgetTester t, LogicalKeyboardKey key) async {
  await t.sendKeyEvent(key);
  await t.pump();
}

FocusNode accountFocus(WidgetTester t) => t
    .widget<AccountIdentityButton>(find.byType(AccountIdentityButton))
    .focusNode!;

FocusNode destinationFocus(WidgetTester t) => Focus.of(
  t.element(
    find.descendant(
      of: find.byKey(const Key('account-menu-sample')),
      matching: find.byType(Text),
    ),
  ),
);

Future<void> focusPresenceHeader(WidgetTester t) async {
  await press(t, LogicalKeyboardKey.home);
  expect(Focus.of(t.element(onlineSegment)).hasPrimaryFocus, isTrue);
}

Future<void> selectInvisible(WidgetTester t, String input) async {
  switch (input) {
    case 'pointer':
      await t.ensureVisible(invisibleSegment);
      await t.tap(invisibleSegment);
    case 'keyboard':
      await focusPresenceHeader(t);
      await press(t, LogicalKeyboardKey.arrowRight);
      if (t.widget(presenceSwitch) is SegmentedButton<PresenceVisibility>) {
        expect(Focus.of(t.element(invisibleSegment)).hasPrimaryFocus, isTrue);
        await press(t, LogicalKeyboardKey.enter);
      }
    case 'reader':
      await t.ensureVisible(invisibleSegment);
      final node = t.getSemantics(find.bySemanticsLabel('隐身'));
      expect(node.getSemanticsData().hasAction(ui.SemanticsAction.tap), isTrue);
      t.binding.performSemanticsAction(
        ui.SemanticsActionEvent(
          type: ui.SemanticsAction.tap,
          viewId: t.view.viewId,
          nodeId: node.id,
        ),
      );
  }
}

// The visual test still imports this helper. D589: online and invisible
// moved into the header, so the already-open menu contains both segments.
Future<void> submenu(WidgetTester _) async {
  expect(invisibleSegment.hitTestable(), findsOneWidget);
}

void main() {
  testWidgets('account header follows own wallpaper and defaults unset IDs', (
    t,
  ) async {
    final h = MenuFixture()..wallpaper = ValueNotifier('formation-flight');
    try {
      await openMenu(t, h, InteractionSuite.values.first);
      String bannerId() => t
          .widget<PersonalProfileWallpaperBackdrop>(
            find.byType(PersonalProfileWallpaperBackdrop),
          )
          .wallpaperId;
      expect(bannerId(), 'formation-flight');
      for (final id in ['none', '', 'unknown-wallpaper']) {
        h.wallpaper!.value = id;
        await t.pump();
        expect(bannerId(), PersonalProfileWallpaperCatalog.pageDefaultId);
      }
    } finally {
      await h.clean(t);
    }
  });

  testWidgets('signed-out account header uses the page default wallpaper', (
    t,
  ) async {
    final h = MenuFixture()
      ..wallpaper = ValueNotifier('formation-flight')
      ..projection = menuProjection.copyWith(accountSignedIn: false);
    try {
      await openMenu(t, h, InteractionSuite.values.first);
      expect(
        t
            .widget<PersonalProfileWallpaperBackdrop>(
              find.byType(PersonalProfileWallpaperBackdrop),
            )
            .wallpaperId,
        PersonalProfileWallpaperCatalog.pageDefaultId,
      );
    } finally {
      await h.clean(t);
    }
  });

  for (final suite in InteractionSuite.values) {
    for (final signedIn in [true, false]) {
      testWidgets('$suite signedIn=$signedIn 200 percent bounded topbar', (
        t,
      ) async {
        final h = MenuFixture();
        if (!signedIn) {
          h.projection = menuProjection.copyWith(accountSignedIn: false);
        }
        try {
          await t.pumpWidget(
            scopedApp(
              Builder(
                builder: (context) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: TextScaler.linear(2)),
                  child: Align(
                    alignment: Alignment.topRight,
                    child: SizedBox(
                      height: 64,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [h.home],
                      ),
                    ),
                  ),
                ),
              ),
              suite,
            ),
          );
          await t.pumpAndSettle();
          expect(t.takeException(), isNull);
          final key = signedIn ? 'account-identity-command' : 'account-command';
          expect(t.getSize(find.byKey(Key(key))).height, lessThanOrEqualTo(64));
          await press(t, LogicalKeyboardKey.tab);
          await press(t, LogicalKeyboardKey.enter);
          await frames(t);
          expect(nativeViewportMenus.value, 1);
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await frames(t);
          expect(nativeViewportMenus.value, 0);
          expect(t.takeException(), isNull);
        } finally {
          await h.clean(t);
        }
      });
    }
    testWidgets('$suite pending disabled switch keeps the menu open', (
      t,
    ) async {
      final h = MenuFixture()..pending = Completer<void>();
      try {
        await openMenu(t, h, suite, 'keyboard');
        await selectInvisible(t, 'keyboard');
        await frames(t);
        expect(h.controller.busy, isTrue);
        expect(presenceControl(t).onChanged, isNull);
        expect(destinationFocus(t).hasPrimaryFocus, isTrue);
        await t.tap(invisibleSegment, warnIfMissed: false);
        await frames(t);
        expect(presenceSwitch, findsOneWidget);
        expect(nativeViewportMenus.value, 1);
        expect(h.writes, hasLength(1));
        expect(h.controller.busy, isTrue);
        expect(destinationFocus(t).hasPrimaryFocus, isTrue);
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await frames(t);
        expect(nativeViewportMenus.value, 0);
        expect(accountFocus(t).hasPrimaryFocus, isTrue);
        expect(t.takeException(), isNull);
      } finally {
        await h.clean(t);
      }
    });
    for (final input in ['pointer', 'keyboard', 'reader']) {
      testWidgets(
        '$suite $input header switch confirms status and keeps the menu open',
        (t) async {
          final h = MenuFixture(), semantics = t.ensureSemantics();
          try {
            await openMenu(t, h, suite, input);
            await selectInvisible(t, input);
            await frames(t);
            expect(h.writes, [(PresenceVisibility.invisible, 1)]);
            expect(
              h.controller.snapshot.confirmedMode,
              PresenceVisibility.invisible,
            );
            expect(invisibleSegment.hitTestable(), findsOneWidget);
            expect(find.text(invisibleNote), findsOneWidget);
            expect(
              presenceControl(t).segments.map((segment) => segment.value),
              [PresenceVisibility.online, PresenceVisibility.invisible],
            );
            expect(nativeViewportMenus.value, 1);
            if (input == 'keyboard') {
              await press(t, LogicalKeyboardKey.escape);
            } else {
              await hit(t, 'pointer', 'account-identity-command');
            }
            await frames(t);
            expect(presenceSwitch, findsNothing);
            expect(nativeViewportMenus.value, 0);
            expect(t.takeException(), isNull);
          } finally {
            await h.clean(t);
            semantics.dispose();
          }
        },
      );
      testWidgets(
        '$suite $input destination source survives and leaf closes root',
        (t) async {
          final h = MenuFixture(), semantics = t.ensureSemantics();
          try {
            await openMenu(t, h, suite, input);
            if (input == 'keyboard') {
              await press(t, LogicalKeyboardKey.arrowDown);
              await press(t, LogicalKeyboardKey.enter);
            } else {
              await hit(t, input, 'account-menu-sample');
            }
            await frames(t);
            expect(h.actions, [
              (
                'sample',
                input == 'pointer'
                    ? InteractionSource.pointer
                    : InteractionSource.keyboard,
              ),
            ]);
            expect(nativeViewportMenus.value, 0);
            expect(h.writes, isEmpty);
            expect(t.takeException(), isNull);
          } finally {
            await h.clean(t);
            semantics.dispose();
          }
        },
      );
      testWidgets('$suite $input logout retains action source and busy gate', (
        t,
      ) async {
        final h = MenuFixture(), semantics = t.ensureSemantics();
        try {
          await openMenu(t, h, suite, input);
          if (input == 'keyboard') {
            await press(t, LogicalKeyboardKey.end);
            await press(t, LogicalKeyboardKey.enter);
          } else {
            await hit(t, input, 'account-menu-logout');
          }
          await frames(t);
          expect(h.actions, [
            (
              'logout',
              input == 'pointer'
                  ? InteractionSource.pointer
                  : InteractionSource.keyboard,
            ),
          ]);
          expect(h.writes, isEmpty);
          expect(nativeViewportMenus.value, 0);
        } finally {
          await h.clean(t);
          semantics.dispose();
        }
      });
    }
    for (final outcome in ['confirmed', 'rejected', 'unconfirmed']) {
      testWidgets(
        '$suite pending $outcome never optimistically checks visibility',
        (t) async {
          final h = MenuFixture()
            ..pending = Completer<void>()
            ..fail = outcome == 'rejected'
            ..confirm = outcome == 'confirmed';
          final semantics = t.ensureSemantics();
          try {
            await openMenu(t, h, suite);
            await selectInvisible(t, 'pointer');
            await frames(t);
            expect(h.controller.busy, isTrue);
            expect(
              h.controller.snapshot.confirmedMode,
              PresenceVisibility.online,
            );
            expect(presenceControl(t).value, PresenceVisibility.online);
            // The pending switch says so under the header switch.
            expect(find.text('正在切换…'), findsOneWidget);
            final node = t.getSemantics(find.bySemanticsLabel('隐身'));
            expect(
              node.getSemanticsData().hasAction(ui.SemanticsAction.tap),
              isFalse,
            );
            h.pending!.complete();
            h.pending = null;
            await frames(t);
            expect(h.controller.failed, outcome != 'confirmed');
            expect(
              h.controller.snapshot.confirmedMode,
              outcome == 'confirmed'
                  ? PresenceVisibility.invisible
                  : PresenceVisibility.online,
            );
            expect(
              presenceControl(t).value,
              h.controller.snapshot.confirmedMode,
            );
            // Confirmed: the invisible note; otherwise the failure feedback.
            expect(
              outcome == 'confirmed'
                  ? find.text(invisibleNote)
                  : find.byKey(const Key('manual-presence-feedback')),
              findsOneWidget,
            );
            expect(h.writes.length, 1);
            expect(nativeViewportMenus.value, 1);
            expect(t.takeException(), isNull);
          } finally {
            await h.clean(t);
            semantics.dispose();
          }
        },
      );
    }
    testWidgets(
      '$suite arrows reach the header and Escape restores account focus',
      (t) async {
        final h = MenuFixture();
        try {
          await openMenu(t, h, suite, 'keyboard');
          final online = Focus.of(t.element(onlineSegment));
          expect(online.hasPrimaryFocus, isTrue);
          await press(t, LogicalKeyboardKey.arrowDown);
          expect(destinationFocus(t).hasPrimaryFocus, isTrue);
          await press(t, LogicalKeyboardKey.arrowUp);
          expect(online.hasPrimaryFocus, isTrue);
          if (suite == InteractionSuite.standard) {
            await press(t, LogicalKeyboardKey.arrowRight);
            expect(
              Focus.of(t.element(invisibleSegment)).hasPrimaryFocus,
              isTrue,
            );
            await press(t, LogicalKeyboardKey.arrowLeft);
            expect(online.hasPrimaryFocus, isTrue);
            await press(t, LogicalKeyboardKey.arrowLeft);
            expect(online.hasPrimaryFocus, isTrue);
            expect(nativeViewportMenus.value, 1);
          }
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await t.pump();
          await t.pump();
          expect(presenceSwitch, findsNothing);
          expect(nativeViewportMenus.value, 0);
          expect(accountFocus(t).hasPrimaryFocus, isTrue);
          expect(h.writes, isEmpty);
          expect(t.takeException(), isNull);
        } finally {
          await h.clean(t);
        }
      },
    );
    testWidgets(
      '$suite reduce and theme follow the open account menu without a write',
      (t) async {
        final h = MenuFixture();
        try {
          await openMenu(t, h, suite, 'keyboard');
          await t.pumpWidget(
            scopedApp(h.home, suite, reduce: true, light: true),
          );
          await t.pump();
          await t.pump();
          for (final transition in t.widgetList<SuiteSurfaceTransition>(
            find.byType(SuiteSurfaceTransition),
          )) {
            expect(transition.animation.value, 1);
          }
          expect(
            Theme.of(t.element(invisibleSegment)).brightness,
            Brightness.light,
          );
          expect(h.writes, isEmpty);
          await focusPresenceHeader(t);
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await t.pump();
          await t.pump();
          expect(nativeViewportMenus.value, 0);
          expect(t.takeException(), isNull);
        } finally {
          await h.clean(t);
        }
      },
    );
    testWidgets(
      '$suite identity invalidation closes the menu and rejects old pending write',
      (t) async {
        final h = MenuFixture()..pending = Completer<void>();
        try {
          await openMenu(t, h, suite);
          await selectInvisible(t, 'pointer');
          await frames(t);
          h.source.value = state(PresenceVisibility.online, scope: 2);
          await frames(t);
          expect(presenceSwitch, findsNothing);
          expect(nativeViewportMenus.value, 0);
          h.pending!.complete();
          h.pending = null;
          await frames(t);
          expect(h.controller.snapshot.scope, 2);
          expect(
            h.controller.snapshot.confirmedMode,
            PresenceVisibility.online,
          );
          expect(h.controller.failed, isFalse);
          expect(t.takeException(), isNull);
        } finally {
          await h.clean(t);
        }
      },
    );
    testWidgets(
      '$suite pointer exit retains content and hides native view until done',
      (t) async {
        final h = MenuFixture();
        try {
          await openMenu(t, h, suite);
          await t.tapAt(const Offset(1, 1));
          await t.pump(const Duration(milliseconds: 16));
          expect(nativeViewportMenus.value, 1);
          await frames(t);
          expect(nativeViewportMenus.value, 0);
          expect(h.actions, isEmpty);
          expect(t.takeException(), isNull);
        } finally {
          await h.clean(t);
        }
      },
    );
    testWidgets(
      '$suite reopen interrupts exit without stale hide or duplicate rows',
      (t) async {
        final h = MenuFixture();
        try {
          await openMenu(t, h, suite);
          await t.tapAt(const Offset(1, 1));
          await t.pump(const Duration(milliseconds: 16));
          await hit(t, 'pointer', 'account-identity-command');
          await frames(t);
          expect(presenceSwitch, findsOneWidget);
          expect(nativeViewportMenus.value, 1);
          expect(invisibleSegment.hitTestable(), findsOneWidget);
          expect(find.byKey(const Key('account-menu-sample')), findsOneWidget);
          expect(h.writes, isEmpty);
          expect(t.takeException(), isNull);
        } finally {
          await h.clean(t);
        }
      },
    );
    // D589: the header switch is available as soon as the account menu opens.
    testWidgets('$suite main menu opens with a keyboard-operable switch', (
      t,
    ) async {
      final source = ValueNotifier(state(PresenceVisibility.online));
      final control = ManualPresenceController(
        source: source,
        write: (mode, _) async {
          source.value = state(mode);
        },
      );
      try {
        await t.pumpWidget(
          scopedApp(
            AccountMenu(
              destinations: const [],
              projection: menuProjection,
              expanded: true,
              manualPresence: control,
              onSelect: (_) {},
              onLogin: () {},
              onLogout: () {},
              onIssueAction: () {},
            ),
            suite,
          ),
        );
        await t.pumpAndSettle();
        expect(presenceSwitch, findsNothing);
        await press(t, LogicalKeyboardKey.tab);
        await press(t, LogicalKeyboardKey.enter);
        await t.pumpAndSettle();
        expect(nativeViewportMenus.value, 1);
        expect(invisibleSegment.hitTestable(), findsOneWidget);
        await selectInvisible(t, 'keyboard');
        await frames(t);
        expect(control.snapshot.confirmedMode, PresenceVisibility.invisible);
        expect(find.text(invisibleNote), findsOneWidget);
        expect(t.takeException(), isNull);
      } finally {
        await t.pumpWidget(const SizedBox());
        await t.pump();
        control.dispose();
        source.dispose();
      }
    });
  }
}
