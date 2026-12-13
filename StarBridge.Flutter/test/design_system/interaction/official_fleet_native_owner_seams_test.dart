// Retry integration contracts for the shared action control.
// Native positive controls below validate the delayed-arena fixture separately.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/icons/icon_semantic.dart';
import 'package:starbridge_flutter/design_system/icons/starbridge_icon.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_activation_origin.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_support_views.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../_support/official_fleet_motion_helpers.dart'
    show loadFonts, size, scopedApp, exposedNodes;

const _nativeKey = Key('official-fleet-retry-native');
const _referenceKey = Key('3gk-seam-reference');
const _imageKey = Key('3gk-seam-image');

class _PassiveMember implements GestureArenaMember {
  _PassiveMember(this.trace);
  final List<String> trace;
  int accepted = 0, rejected = 0;
  @override
  void acceptGesture(int pointer) {
    accepted++;
    trace.add('passiveAccept');
  }

  @override
  void rejectGesture(int pointer) {
    rejected++;
    trace.add('passiveReject');
  }
}

class _TrackedPointer {
  _TrackedPointer(this.gesture, this.registry);
  final TestGesture gesture;
  final Set<_TrackedPointer> registry;
  bool ended = false;
  Future<void> moveBy(Offset offset) => gesture.moveBy(offset);
  Future<void> up() async {
    if (ended) return;
    ended = true;
    try {
      await gesture.up();
    } finally {
      registry.remove(this);
    }
  }

  Future<void> cancel() async {
    if (ended) return;
    ended = true;
    try {
      await gesture.cancel();
    } finally {
      registry.remove(this);
    }
  }
}

class _Probe extends StatefulWidget {
  const _Probe(this.suite, {required super.key, this.reference = false});
  final InteractionSuite suite;
  final bool reference;
  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  late var suite = widget.suite;
  late var reference = widget.reference;
  bool reduce = false, light = false, competeForDrag = false, holdArena = false;
  bool holdFuture = false;
  int owner = 0, panUpdates = 0, rawCancels = 0;
  int? heldPointer;
  _PassiveMember? member;
  GestureArenaEntry? passiveEntry;
  final activePointers = <_TrackedPointer>{};
  final trace = <String>[];
  final commands = <(int, InteractionSource)>[];
  final pending = Completer<void>();
  final referenceFocus = FocusNode();
  final referenceStates = WidgetStatesController();

  void change(VoidCallback action) => setState(action);
  Future<void> _first() => _record(0);
  Future<void> _second() => _record(1);
  Future<void> _record(int id) {
    trace.add('command');
    commands.add((id, captureStarBridgeActivationSource()()));
    return holdFuture ? pending.future : Future<void>.value();
  }

  void _referenceCommand() {
    trace.add('command');
    // Reference proves real native timing, not provenance from a default getter.
    commands.add((owner, InteractionSource.programmatic));
  }

  void releaseHeld() {
    final pointer = heldPointer;
    heldPointer = null;
    if (pointer != null) {
      trace.add('releaseBegin');
      GestureBinding.instance.gestureArena.release(pointer);
    }
    // Intentional release settles the arena first, preserving the timing probe.
    // Resolve any leftover passive entry as well on an exceptional path.
    passiveEntry?.resolve(GestureDisposition.rejected);
    passiveEntry = null;
  }

  Future<void> cancelActivePointers() async {
    for (final pointer in activePointers.toList()) {
      await pointer.cancel();
    }
  }

  void completePending() {
    if (!pending.isCompleted) pending.complete();
  }

  @override
  Widget build(BuildContext context) => scopedApp(
    Builder(
      builder: (context) {
        final label = AppStrings.of(context).text('officialFleet.action.retry');
        Widget child = reference
            ? OutlinedButton.icon(
                key: _referenceKey,
                focusNode: referenceFocus,
                statesController: referenceStates,
                onPressed: _referenceCommand,
                icon: const StarBridgeIcon(StarBridgeIconSemantic.refresh),
                label: Text(label),
              )
            : OfficialFleetStatePanel(
                icon: StarBridgeIconSemantic.warning,
                titleKey: 'officialFleet.unavailable.title',
                bodyKey: 'officialFleet.error.transient',
                actionKey: 'officialFleet.action.retry',
                onAction: owner == 0 ? _first : _second,
              );
        if (competeForDrag) {
          child = GestureDetector(
            onPanUpdate: (_) {
              panUpdates++;
            },
            child: child,
          );
        }
        return Listener(
          onPointerDown: (event) {
            if (!holdArena) return;
            heldPointer = event.pointer;
            member = _PassiveMember(trace);
            // The child tap recognizer registers first. This second passive
            // member prevents close()'s single-member default win before up.
            passiveEntry = GestureBinding.instance.gestureArena.add(
              event.pointer,
              member!,
            );
            GestureBinding.instance.gestureArena.hold(event.pointer);
            trace.add('hold');
          },
          onPointerUp: (_) {
            trace.add('rawUp');
            scheduleMicrotask(() => trace.add('rawUpMicrotask'));
          },
          onPointerCancel: (_) {
            rawCancels++;
          },
          child: RepaintBoundary(key: _imageKey, child: child),
        );
      },
    ),
    suite,
    reduce: reduce,
    light: light,
  );

  @override
  void dispose() {
    releaseHeld();
    completePending();
    referenceFocus.dispose();
    referenceStates.dispose();
    super.dispose();
  }
}

Finder _native(_ProbeState p) =>
    find.byKey(p.reference ? _referenceKey : _nativeKey);
OutlinedButton _button(WidgetTester t, _ProbeState p) =>
    t.widget<OutlinedButton>(_native(p));

Future<void> _frames(WidgetTester t, [int count = 2]) async {
  for (var i = 0; i < count; i++) {
    await t.pump(const Duration(milliseconds: 16));
  }
}

SemanticsNode _exposedButton(WidgetTester t, _ProbeState p) {
  final label = AppStrings.of(t.element(_native(p)))
      .text('officialFleet.action.retry');
  final nodes = exposedNodes(t).where((node) {
    final data = node.getSemanticsData();
    return data.label == label && data.flagsCollection.isButton;
  }).toList();
  expect(nodes, hasLength(1));
  expect(
    nodes.single.getSemanticsData().hasAction(ui.SemanticsAction.tap),
    true,
  );
  return nodes.single;
}

Future<void> _reader(WidgetTester t, _ProbeState p) async {
  final node = _exposedButton(t, p);
  t.binding.renderViews.single.owner!.semanticsOwner!.performAction(
    node.id,
    ui.SemanticsAction.tap,
  );
  await _frames(t);
}

Future<_TrackedPointer> _down(WidgetTester t, _ProbeState p) async {
  final gesture = _TrackedPointer(
    await t.startGesture(
      t.getCenter(_native(p)),
      kind: ui.PointerDeviceKind.mouse,
    ),
    p.activePointers,
  );
  p.activePointers.add(
    gesture,
  ); // Register before the first assertion can fail.
  await t.pump(const Duration(milliseconds: 150));
  if (p.reference) {
    expect(
      _button(t, p).statesController!.value,
      contains(WidgetState.pressed),
    );
  }
  return gesture;
}

FocusNode _focus(WidgetTester t, _ProbeState p) =>
    switch (t.widget(_native(p))) {
      ButtonStyleButton button => button.focusNode!,
      SuitePressable button => button.focusNode!,
      _ => throw StateError('Expected a shared action control'),
    };

StarBridgeActionButton _shared(WidgetTester t, _ProbeState p) =>
    t.widget<StarBridgeActionButton>(
      find
          .ancestor(
            of: _native(p),
            matching: find.byType(StarBridgeActionButton),
          )
          .first,
    );

void _case(
  String id,
  InteractionSuite suite,
  Future<void> Function(WidgetTester, _ProbeState) body, {
  bool reference = false,
}) {
  testWidgets('3gk native seam $id ${suite.name}', (t) async {
    final handle = t.ensureSemantics();
    final key = GlobalKey<_ProbeState>();
    size(t, const Size(1100, 1000));
    _ProbeState? mounted;
    try {
      await t.pumpWidget(_Probe(suite, key: key, reference: reference));
      await _frames(t, 4);
      final p = key.currentState!;
      mounted = p;
      await body(t, p);
      expect(t.takeException(), isNull);
    } finally {
      await mounted?.cancelActivePointers();
      mounted?.releaseHeld();
      mounted?.completePending();
      await t.pumpWidget(const SizedBox());
      await t.pump();
      handle.dispose();
    }
  });
}

Future<void> _heldTap(
  WidgetTester t,
  _ProbeState p, {
  required bool candidate,
}) async {
  p.change(() => p.holdArena = true);
  await _frames(t);
  final gesture = await _down(t, p);
  expect(p.commands, isEmpty);
  expect(p.member!.accepted, 0);
  expect(p.member!.rejected, 0);
  if (candidate && p.suite == InteractionSuite.standard) {
    p.change(() {
      p.suite = InteractionSuite
          .values[(p.suite.index + 1) % InteractionSuite.values.length];
    });
    await _frames(t);
  }
  await gesture.up();
  await t.pump(); // Flush the raw-up microtask before releasing the arena.
  expect(p.trace, contains('rawUpMicrotask'));
  expect(
    p.commands,
    isEmpty,
    reason: 'Fixture must actually delay native onPressed.',
  );
  if (t.widget(_native(p)) is ButtonStyleButton) {
    expect(
      _button(t, p).statesController!.value,
      contains(WidgetState.pressed),
    );
  }
  p.releaseHeld();
  await _frames(t);
  expect(p.commands, hasLength(1));
  if (t.widget(_native(p)) is ButtonStyleButton) {
    expect(
      _button(t, p).statesController!.value,
      isNot(contains(WidgetState.pressed)),
    );
  }
  expect(p.member!.accepted, 0);
  expect(p.member!.rejected, 1);
  expect(
    p.trace.indexOf('command'),
    greaterThan(p.trace.indexOf('releaseBegin')),
  );
  if (candidate) expect(p.commands.single.$2, InteractionSource.pointer);
  await _frames(t);
  expect(p.commands, hasLength(1));
}

void main() {
  setUpAll(loadFonts);
  // Positive controls first: fixture validity is distinct from candidate source.
  for (final suite in InteractionSuite.values) {
    _case(
      'N09-native-positive',
      suite,
      (t, p) => _heldTap(t, p, candidate: false),
      reference: true,
    );
  }
  for (final suite in InteractionSuite.values) {
    _case('N01-pointer-then-reader-each-activates-once', suite, (t, p) async {
      final gesture = await _down(t, p);
      expect(p.commands, isEmpty);
      await gesture.up();
      await _frames(t);
      expect(p.commands, [(0, InteractionSource.pointer)]);
      await _reader(t, p);
      expect(p.commands, [
        (0, InteractionSource.pointer),
        (0, InteractionSource.keyboard),
      ]);
    });
    _case('N02-drag-cancel-does-not-poison-reader-or-next-tap', suite, (
      t,
      p,
    ) async {
      p.change(() => p.competeForDrag = true);
      await _frames(t);
      final gesture = await _down(t, p);
      await gesture.moveBy(const Offset(0, 70));
      await _frames(t);
      await gesture.moveBy(const Offset(0, 12));
      await _frames(t);
      expect(p.panUpdates, greaterThan(0));
      expect(p.rawCancels, 0);
      await gesture.up();
      await _frames(t);
      expect(p.commands, isEmpty);
      await _reader(t, p);
      expect(p.commands, [(0, InteractionSource.keyboard)]);
      await t.tap(_native(p));
      await _frames(t);
      expect(p.commands, [
        (0, InteractionSource.keyboard),
        (0, InteractionSource.pointer),
      ]);
    });
    _case('N03-rapid-active-commands-never-coalesce-or-queue', suite, (
      t,
      p,
    ) async {
      p.holdFuture = true;
      for (var i = 0; i < 3; i++) {
        await t.tap(_native(p));
        await _frames(t);
        expect(p.commands, List.filled(i + 1, (0, InteractionSource.pointer)));
        expect(p.pending.isCompleted, false);
        expect(_shared(t, p).onActivate, isNotNull);
      }
      p.completePending();
      await _frames(t, 50);
      expect(p.commands, hasLength(3));
      expect(t.binding.hasScheduledFrame, false);
    });
    for (final source in ['reader', 'keyboard']) {
      _case('N04-$source-during-held-pointer', suite, (t, p) async {
        final gesture = await _down(t, p);
        expect(p.commands, isEmpty);
        if (source == 'reader') {
          await _reader(t, p);
        } else {
          _focus(t, p).requestFocus();
          await _frames(t);
          await t.sendKeyEvent(LogicalKeyboardKey.enter);
          await _frames(t);
        }
        expect(p.commands, [(0, InteractionSource.keyboard)]);
        await gesture.up();
        await _frames(t);
        expect(p.commands, [
          (0, InteractionSource.keyboard),
          (0, InteractionSource.pointer),
        ], reason: '$source activation must not erase the held mouse source');
        await t.tap(_native(p));
        await _frames(t);
        expect(p.commands, [
          (0, InteractionSource.keyboard),
          (0, InteractionSource.pointer),
          (0, InteractionSource.pointer),
        ]);
      });
    }
    _case('N05-live-reduce-keeps-action-and-does-not-replay', suite, (
      t,
      p,
    ) async {
      final gesture = await _down(t, p);
      p.change(() => p.reduce = true);
      await _frames(t);
      expect(p.commands, isEmpty);
      await gesture.up();
      await _frames(t);
      expect(p.commands, [(0, InteractionSource.pointer)]);
      await _reader(t, p);
      expect(p.commands, [
        (0, InteractionSource.pointer),
        (0, InteractionSource.keyboard),
      ]);
      p.change(() => p.reduce = false);
      await _frames(t, 50);
      expect(p.commands, hasLength(2));
      await t.tap(_native(p));
      await _frames(t);
      expect(p.commands.last, (0, InteractionSource.pointer));
      expect(p.commands, hasLength(3));
    });
    _case('N06-real-focus-and-three-keyboard-keys', suite, (t, p) async {
      _focus(t, p).requestFocus();
      await _frames(t);
      expect(_focus(t, p).hasFocus, true);
      expect(p.commands, isEmpty);
      for (final key in [
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.space,
        LogicalKeyboardKey.numpadEnter,
      ]) {
        await t.sendKeyEvent(key);
        await _frames(t);
        expect(p.commands.last, (0, InteractionSource.keyboard));
      }
      expect(p.commands, List.filled(3, (0, InteractionSource.keyboard)));
    });
    _case('N07-shared-secondary-label-icon-and-semantics', suite, (t, p) async {
      expect(_shared(t, p).kind, StarBridgeActionKind.secondary);
      expect(_shared(t, p).controlKey, _nativeKey);
      final label = AppStrings.of(t.element(_native(p)))
          .text('officialFleet.action.retry');
      expect(
        find.descendant(of: _native(p), matching: find.text(label)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _native(p),
          matching: find.byWidgetPredicate(
            (w) =>
                w is StarBridgeIcon &&
                w.semantic == StarBridgeIconSemantic.refresh,
          ),
        ),
        findsOneWidget,
      );
      expect(_exposedButton(t, p).getSemanticsData().label, label);
      for (final phase in ['idle', 'focus', 'pressed', 'cancelled']) {
        FocusManager.instance.primaryFocus?.unfocus();
        await _frames(t);
        if (phase == 'focus') {
          _focus(t, p).requestFocus();
          await _frames(t);
        }
        _TrackedPointer? gesture;
        if (phase == 'pressed' || phase == 'cancelled') {
          gesture = await _down(t, p);
        }
        if (phase == 'cancelled') {
          await gesture!.cancel();
          gesture = null;
          await _frames(t, 12);
        }
        final data = _exposedButton(t, p).getSemanticsData();
        expect(data.label, label);
        expect(data.flagsCollection.isButton, isTrue);
        expect(data.flagsCollection.isEnabled, isNot(ui.Tristate.none));
        expect(data.flagsCollection.isEnabled, ui.Tristate.isTrue);
        expect(data.flagsCollection.isFocused, isNot(ui.Tristate.none));
        expect(
          data.flagsCollection.isFocused,
          _focus(t, p).hasFocus ? ui.Tristate.isTrue : ui.Tristate.isFalse,
        );
        expect(data.hasAction(ui.SemanticsAction.tap), isTrue);
        expect(_shared(t, p).onActivate, isNotNull);
        if (t.widget(_native(p)) case ButtonStyleButton button) {
          expect(
            button.statesController!.value.contains(WidgetState.pressed),
            phase == 'pressed',
          );
        }
        final rect = t.getRect(_native(p));
        final render = t.renderObject<RenderBox>(_native(p));
        final hits =
            [
                  rect.center,
                  Offset(rect.left + 1, rect.center.dy),
                  Offset(rect.right - 1, rect.center.dy),
                  Offset(rect.center.dx, rect.top + 1),
                  Offset(rect.center.dx, rect.bottom - 1),
                  rect.bottomRight + const Offset(4, 4),
                ]
                .map(
                  (point) => t
                      .hitTestOnBinding(point)
                      .path
                      .any((entry) => identical(entry.target, render)),
                )
                .toList();
        expect(hits, [true, true, true, true, true, false], reason: phase);
        if (gesture != null) {
          await gesture.cancel();
          await _frames(t, 12);
        }
      }
      expect(p.commands, isEmpty);
    });
    _case('N08-owner-theme-suite-and-unmount-preserve-command-owner', suite, (
      t,
      p,
    ) async {
      p.holdFuture = true;
      final gesture = await _down(t, p);
      p.change(() {
        p.light = !p.light;
        p.owner = 1;
        p.suite = InteractionSuite
            .values[(suite.index + 1) % InteractionSuite.values.length];
      });
      await _frames(t);
      expect(
        p.commands,
        isEmpty,
        reason: 'Suite switch while held must not activate',
      );
      await gesture.up();
      await _frames(t);
      expect(p.commands, [(1, InteractionSource.pointer)]);
      await t.tap(_native(p));
      await _frames(t);
      expect(p.commands, List.filled(2, (1, InteractionSource.pointer)));
      final cancelled = await _down(t, p);
      await t.pumpWidget(const SizedBox());
      await cancelled.cancel();
      p.completePending();
      await t.sendKeyEvent(LogicalKeyboardKey.space);
      await _frames(t, 50);
      expect(p.commands, List.filled(2, (1, InteractionSource.pointer)));
      expect(t.binding.hasScheduledFrame, false);
    });
    _case(
      'N09-held-arena-retains-pointer-after-raw-up-microtask',
      suite,
      (t, p) => _heldTap(t, p, candidate: true),
    );
    _case('N09-cancelled-pointer-does-not-become-a-reader-input', suite, (
      t,
      p,
    ) async {
      final gesture = await _down(t, p);
      await gesture.cancel();
      await _frames(t);
      expect(p.commands, isEmpty);
      await _reader(t, p);
      expect(p.commands, [(0, InteractionSource.keyboard)]);
      await _frames(t, 50);
      expect(p.commands, hasLength(1));
    });
    if (suite == InteractionSuite.standard) {
      _case('N10-second-finger-cancel-keeps-first-pointer-source', suite, (
        t,
        p,
      ) async {
        final first = _TrackedPointer(
          await t.startGesture(t.getCenter(_native(p)), pointer: 41),
          p.activePointers,
        );
        p.activePointers.add(first);
        final second = _TrackedPointer(
          await t.startGesture(t.getCenter(_native(p)), pointer: 42),
          p.activePointers,
        );
        p.activePointers.add(second);
        try {
          await t.pump(const Duration(milliseconds: 150));
          await second.cancel();
          await _frames(t);
          expect(p.commands, isEmpty);
          await first.up();
          await _frames(t);
          expect(p.commands, [(0, InteractionSource.pointer)]);
          await _reader(t, p);
          expect(p.commands, [
            (0, InteractionSource.pointer),
            (0, InteractionSource.keyboard),
          ]);
        } finally {
          await first.cancel();
          await second.cancel();
        }
      });
    }
    _case('N11-plain-release-keeps-the-control-widget', suite, (t, p) async {
      final gesture = await _down(t, p);
      final before = t.widget(_native(p));
      await gesture.up();
      await _frames(t);
      expect(p.commands, [(0, InteractionSource.pointer)]);
      expect(identical(t.widget(_native(p)), before), isTrue);
    });
  }
}
