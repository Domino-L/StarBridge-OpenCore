import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/shell/chrome/in_memory_shell_chrome.dart';
import 'package:starbridge_flutter/app/shell/shell_layout_mode.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance_capsule.dart';
import 'package:starbridge_flutter/app/shell/widgets/top_bar_actions.dart';
import 'package:starbridge_flutter/features/notifications/notifications_feature.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance.dart';
import 'package:starbridge_flutter/features/points_shop/points_intro_store.dart';
import 'package:starbridge_flutter/shared/guide/guide_state.dart';
import 'package:starbridge_flutter/shared/guide/guide_state_adapters.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../features/friends/social_layout_test.dart' show loadFonts;

final class _Source implements PointsBalanceSource {
  _Source(PointsBalanceState initial) : notifier = ValueNotifier(initial);
  final ValueNotifier<PointsBalanceState> notifier;
  @override
  ValueListenable<PointsBalanceState> get state => notifier;
  set value(PointsBalanceState next) => notifier.value = next;
}

final class _DelayedIntroStore implements PointsIntroStore {
  final reply = Completer<bool>();

  @override
  Future<bool> seen() => reply.future;

  @override
  Future<void> markSeen() async {}
}

Finder get _capsule => find.byKey(const Key('top-points-capsule'));
Finder get _gain => find.byKey(const Key('top-points-gain'));
Finder get _intro => find.byKey(const Key('top-points-intro'));

Future<_Source> _mount(
  WidgetTester t,
  PointsBalanceState initial, {
  bool iconOnly = false,
  bool reduce = false,
  PointsIntroStore? intro,
  VoidCallback? onOpen,
  VoidCallback? onSignIn,
}) async {
  final source = _Source(initial);
  addTearDown(source.notifier.dispose);
  await t.pumpWidget(
    scopedApp(
      Scaffold(
        body: Align(
          alignment: Alignment.topCenter,
          child: PointsBalanceCapsule(
            source: source,
            iconOnly: iconOnly,
            intro: intro ?? InMemoryPointsIntroStore(isSeen: true),
            onOpen: onOpen,
            onSignIn: onSignIn,
          ),
        ),
      ),
      InteractionSuite.standard,
      reduce: reduce,
    ),
  );
  await t.pumpAndSettle();
  return source;
}

Color? _numberColor(WidgetTester t) =>
    t.widget<Text>(find.byKey(const Key('top-points-balance'))).style?.color;

void main() {
  setUpAll(loadFonts);

  testWidgets('signed out hides an already visible intro', (t) async {
    final source = await _mount(
      t,
      const PointsBalanceKnown(800),
      intro: InMemoryPointsIntroStore(),
    );
    expect(_intro, findsOne);
    source.value = const PointsBalanceSignedOut();
    await t.pumpAndSettle();
    expect(_capsule, findsOne);
    expect(_intro, findsNothing);
  });

  testWidgets('signed out prevents a delayed intro from appearing', (t) async {
    final store = _DelayedIntroStore();
    final source = await _mount(t, const PointsBalanceKnown(800), intro: store);
    expect(_intro, findsNothing);
    source.value = const PointsBalanceSignedOut();
    await t.pumpAndSettle();
    store.reply.complete(false);
    await t.pumpAndSettle();
    expect(_capsule, findsOne);
    expect(_intro, findsNothing);
  });

  for (final signedOut in [true, false]) {
    testWidgets(
      '${signedOut ? 'signed out' : 'known'}: semantics tap activates the capsule',
      (t) async {
        final semantics = t.ensureSemantics();
        try {
          var signedIn = 0;
          var opened = 0;
          await _mount(
            t,
            signedOut
                ? const PointsBalanceSignedOut()
                : const PointsBalanceKnown(800),
            onSignIn: () => signedIn++,
            onOpen: () => opened++,
          );
          final node = t.getSemantics(_capsule);
          expect(
            node.getSemanticsData().hasAction(SemanticsAction.tap),
            isTrue,
          );
          t.semantics.performAction(
            find.semantics.byLabel(node.label),
            SemanticsAction.tap,
          );
          await t.pump();
          expect(signedIn, signedOut ? 1 : 0);
          expect(opened, signedOut ? 0 : 1);
        } finally {
          semantics.dispose();
        }
      },
    );
  }

  testWidgets('404 / service not live: nothing in the title bar', (t) async {
    await _mount(t, const PointsBalanceHidden());
    expect(_capsule, findsNothing);
  });

  testWidgets('signed out: visible sign-in text is dimmed', (t) async {
    await _mount(t, const PointsBalanceSignedOut());
    expect(_capsule, findsOne);
    expect(find.text('登录后兑换'), findsOne);
    expect(_numberColor(t), t.element(_capsule).tokens.colors.textSecondary);
  });

  testWidgets('signed out: hovering shows the sign-in tooltip', (t) async {
    await _mount(t, const PointsBalanceSignedOut());
    expect(find.text('登录后可兑换'), findsNothing);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(_capsule));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(find.text('登录后可兑换'), findsOne);
  });

  testWidgets('signed out: clicking signs in without opening the shop', (
    t,
  ) async {
    var signedIn = 0;
    var opened = 0;
    await _mount(
      t,
      const PointsBalanceSignedOut(),
      onSignIn: () => signedIn++,
      onOpen: () => opened++,
    );
    await t.tap(_capsule);
    await t.pump();
    expect(signedIn, 1);
    expect(opened, 0);
  });

  testWidgets('signed out: focused Enter signs in without opening the shop', (
    t,
  ) async {
    var signedIn = 0;
    var opened = 0;
    await _mount(
      t,
      const PointsBalanceSignedOut(),
      onSignIn: () => signedIn++,
      onOpen: () => opened++,
    );
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(Focus.of(t.element(_capsule)).hasFocus, isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    expect(signedIn, 1);
    expect(opened, 0);
  });

  testWidgets('signed out: semantics announces the sign-in button', (t) async {
    final semantics = t.ensureSemantics();
    await _mount(t, const PointsBalanceSignedOut(), onSignIn: () {});
    final button = find.bySemanticsLabel('兑换商店，登录后可兑换，点击前往登录');
    expect(button, findsOne);
    final node = t.getSemantics(button);
    expect(node.label, '兑换商店，登录后可兑换，点击前往登录');
    expect(node.flagsCollection.isButton, isTrue);
    // The end-of-test check runs before tear-downs.
    semantics.dispose();
  });

  testWidgets('signed out: icon-only capsule stays visible without text', (
    t,
  ) async {
    await _mount(t, const PointsBalanceSignedOut(), iconOnly: true);
    expect(_capsule, findsOne);
    expect(find.text('登录后兑换'), findsNothing);
    expect(
      find.descendant(of: _capsule, matching: find.byType(Text)),
      findsNothing,
    );
  });

  testWidgets(
    'signed out to known: balance appears and clicking opens the shop',
    (t) async {
      var signedIn = 0;
      var opened = 0;
      final source = await _mount(
        t,
        const PointsBalanceSignedOut(),
        onSignIn: () => signedIn++,
        onOpen: () => opened++,
      );
      await t.tap(_capsule);
      await t.pump();
      expect(signedIn, 1);
      expect(opened, 0);
      source.value = const PointsBalanceKnown(1280);
      await t.pumpAndSettle();
      expect(_capsule, findsOne);
      expect(find.text('登录后兑换'), findsNothing);
      expect(find.text('1,280'), findsOne);
      await t.tap(_capsule);
      await t.pump();
      expect(signedIn, 1);
      expect(opened, 1);
    },
  );

  testWidgets('balance shows grouped, with tooltip and screen reader text', (
    t,
  ) async {
    await _mount(t, const PointsBalanceKnown(12340));
    expect(find.text('12,340'), findsOne);
    expect(find.byTooltip('公民点数 12,340 · 打开兑换商店'), findsOne);
    expect(find.bySemanticsLabel('公民点数 12,340，打开兑换商店'), findsOne);
  });

  testWidgets('offline after a read keeps the number, dimmed', (t) async {
    final source = await _mount(t, const PointsBalanceKnown(12340));
    final context = t.element(_capsule);
    final bright = _numberColor(t);
    source.value = const PointsBalanceKnown(12340, stale: true);
    await t.pumpAndSettle();
    expect(find.text('12,340'), findsOne);
    expect(_numberColor(t), context.tokens.colors.textSecondary);
    expect(_numberColor(t), isNot(bright));
    expect(find.byTooltip('公民点数 12,340 · 余额暂时没刷新'), findsOne);
  });

  testWidgets('offline before any read shows a dim placeholder', (t) async {
    await _mount(t, const PointsBalanceUnreadable());
    expect(_capsule, findsOne);
    expect(find.text('—'), findsOne);
    expect(find.byTooltip('公民点数暂时读不到，稍后自动刷新'), findsOne);
  });

  testWidgets('narrow window: coin only', (t) async {
    await _mount(t, const PointsBalanceKnown(12340), iconOnly: true);
    expect(_capsule, findsOne);
    expect(find.text('12,340'), findsNothing);
    expect(find.byTooltip('公民点数 12,340 · 打开兑换商店'), findsOne);
  });

  testWidgets('a gain rolls the number and hangs +N under the capsule', (
    t,
  ) async {
    final source = await _mount(t, const PointsBalanceKnown(12090));
    source.value = const PointsBalanceKnown(12340);
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));
    expect(find.text('+250'), findsOne);
    expect(find.text('12,340'), findsNothing, reason: 'still rolling');
    final tag = t.getRect(_gain);
    expect(tag.top, greaterThanOrEqualTo(t.getRect(_capsule).bottom));
    await t.pumpAndSettle();
    expect(_gain, findsNothing);
    expect(find.text('12,340'), findsOne);
  });

  testWidgets('spending, recovery and reduced motion never animate', (t) async {
    final source = await _mount(t, const PointsBalanceKnown(12340));
    source.value = const PointsBalanceKnown(5340);
    await t.pump();
    expect(_gain, findsNothing);
    expect(find.text('5,340'), findsOne);

    source.value = const PointsBalanceKnown(5340, stale: true);
    await t.pump();
    source.value = const PointsBalanceKnown(5590);
    await t.pump();
    expect(_gain, findsNothing, reason: 'unknown change while offline');
    expect(find.text('5,590'), findsOne);
  });

  testWidgets('reduced motion swaps the number at once', (t) async {
    final source = await _mount(
      t,
      const PointsBalanceKnown(12090),
      reduce: true,
    );
    source.value = const PointsBalanceKnown(12340);
    await t.pump();
    expect(_gain, findsNothing);
    expect(find.text('12,340'), findsOne);
  });

  testWidgets('the one-time tip shows once and stays dismissed', (t) async {
    final store = InMemoryPointsIntroStore();
    await _mount(t, const PointsBalanceKnown(12340), intro: store);
    expect(_intro, findsOne);
    expect(find.text('这是你的公民点数，点开可以兑换外观'), findsOne);
    await t.tap(find.byKey(const ValueKey('top-points-intro-dismiss')));
    await t.pumpAndSettle();
    expect(_intro, findsNothing);
    expect((store.isSeen, store.marks), (true, 1));

    await t.pumpWidget(const SizedBox());
    await _mount(t, const PointsBalanceKnown(12340), intro: store);
    expect(_intro, findsNothing);
  });

  testWidgets('the tip waits for a real balance and opening dismisses it', (
    t,
  ) async {
    final store = InMemoryPointsIntroStore();
    var opened = 0;
    final source = await _mount(
      t,
      const PointsBalanceUnreadable(),
      intro: store,
      onOpen: () => opened++,
    );
    expect(_intro, findsNothing, reason: 'no balance yet');
    source.value = const PointsBalanceKnown(800);
    await t.pumpAndSettle();
    expect(_intro, findsOne);
    await t.tap(_capsule);
    await t.pumpAndSettle();
    expect(opened, 1);
    expect(_intro, findsNothing);
    expect(store.isSeen, isTrue);
  });

  test('the tip flag lives in guide memory as points.intro', () async {
    final guide = InMemoryGuideState();
    final store = GuidePointsIntroStore(guide);
    expect(await store.seen(), isFalse);
    await store.markSeen();
    expect(await store.seen(), isTrue);
    expect((await guide.read()).seen, contains('points.intro'));

    final off = GuidePointsIntroStore(
      InMemoryGuideState(GuideState.unavailable),
    );
    expect(await off.seen(), isTrue, reason: 'no guide memory: skip the tip');
  });

  test('balances group by thousands', () {
    expect(formatPointsBalance(0), '0');
    expect(formatPointsBalance(999), '999');
    expect(formatPointsBalance(12340), '12,340');
    expect(formatPointsBalance(1234567), '1,234,567');
  });

  testWidgets('the capsule sits left of the title bar icons', (t) async {
    final source = _Source(const PointsBalanceKnown(12340));
    addTearDown(source.notifier.dispose);
    final notifications = createNotificationsFeature();
    await t.pumpWidget(
      scopedApp(
        Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: TopBarActions(
              descriptors: [notifications],
              accountMenuDestinations: const [],
              projection: InMemoryShellChrome.connectedProjection,
              mode: ShellLayoutMode.wide,
              onSelect: (_) {},
              onAccountLogin: () {},
              onAccountLogout: () {},
              onAccountIssueAction: () {},
              pointsIndicator: PointsBalanceCapsule(
                source: source,
                intro: InMemoryPointsIntroStore(isSeen: true),
              ),
            ),
          ),
        ),
        InteractionSuite.standard,
      ),
    );
    await t.pumpAndSettle();
    final bell = find.byKey(ValueKey('top-action-${notifications.id}'));
    expect(t.getRect(_capsule).right, lessThan(t.getRect(bell).left));
  });

  testWidgets('a spend during a roll swaps at once, no +N (review P2-1)', (
    t,
  ) async {
    final source = await _mount(t, const PointsBalanceKnown(100));
    source.value = const PointsBalanceKnown(200);
    await t.pump();
    await t.pump(const Duration(milliseconds: 120));
    expect(_gain, findsOne);
    source.value = const PointsBalanceKnown(180);
    await t.pump();
    expect(_gain, findsNothing);
    expect(find.text('180'), findsOne);
  });

  testWidgets('a gain during a roll continues from the shown number (P2-4)', (
    t,
  ) async {
    final source = await _mount(t, const PointsBalanceKnown(1000));
    source.value = const PointsBalanceKnown(2000);
    await t.pump();
    await t.pump(const Duration(milliseconds: 150));
    final shown = int.parse(
      t
          .widget<Text>(find.byKey(const Key('top-points-balance')))
          .data!
          .replaceAll(',', ''),
    );
    expect(shown, inExclusiveRange(1000, 2000));
    source.value = const PointsBalanceKnown(2500);
    await t.pump();
    expect(find.text('+${formatPointsBalance(2500 - shown)}'), findsOne);
    await t.pumpAndSettle();
    expect(find.text('2,500'), findsOne);
  });

  testWidgets('the capsule takes focus and opens with the keyboard (P2-2)', (
    t,
  ) async {
    var opened = 0;
    await _mount(t, const PointsBalanceKnown(12340), onOpen: () => opened++);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    expect(opened, 1);
  });
}
