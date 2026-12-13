// Shared retry integration: activation, content, geometry and loading semantics.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/icons/icon_semantic.dart';
import 'package:starbridge_flutter/design_system/icons/starbridge_icon.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_activation_origin.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/common/social_read_activity.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_support_views.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';

import '../../_support/official_fleet_motion_helpers.dart'
    show loadFonts, size, scopedApp, frames, exposedNodes;

const _native = Key('original-outline-icon');
final _action = find.byKey(const Key('official-fleet-retry-native'));
final _target = find.byKey(const Key('official-fleet-retry-target'));

StarBridgeActionButton _button(WidgetTester t, Finder target) =>
    t.widget<StarBridgeActionButton>(
      find
          .ancestor(of: target, matching: find.byType(StarBridgeActionButton))
          .first,
    );

FocusNode _focus(WidgetTester t, Finder target) => switch (t.widget(target)) {
  ButtonStyleButton button => button.focusNode!,
  SuitePressable button => button.focusNode!,
  _ => throw StateError('Expected a shared action control'),
};

Future<void> _act(WidgetTester t, String source) async {
  expect(_target, findsOneWidget);
  expect(_action, findsOneWidget);
  if (source == 'pointer') {
    await t.tap(_action);
  } else if (source == 'keyboard') {
    final focus = _focus(t, _action);
    focus.requestFocus();
    await t.pump();
    expect(focus.hasFocus, true);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
  } else {
    final label = AppStrings.of(t.element(_action))
        .text('officialFleet.action.retry');
    final nodes = exposedNodes(t).where((node) {
      final data = node.getSemanticsData();
      return data.label == label && data.flagsCollection.isButton;
    }).toList();
    // Dispatch through the exposed owner-root node, not a cached internal
    // native node or a direct Semantics callback that bypasses merging.
    expect(nodes, hasLength(1));
    expect(
      nodes.single.getSemanticsData().hasAction(ui.SemanticsAction.tap),
      true,
    );
    t.binding.renderViews.single.owner!.semanticsOwner!.performAction(
      nodes.single.id,
      ui.SemanticsAction.tap,
    );
  }
  await t.pump();
  await frames(t);
}

class _Layout {
  const _Layout(
    this.outer,
    this.text,
    this.icon,
    this.textOffset,
    this.iconOffset,
    this.foreground,
  );
  final Size outer, text, icon;
  final Offset textOffset, iconOffset;
  final Color? foreground;
}

_Layout _layout(WidgetTester t, Finder target) {
  final text = find.descendant(of: target, matching: find.byType(Text)).first;
  final icon = find
      .descendant(of: target, matching: find.byType(StarBridgeIcon))
      .first;
  final style = DefaultTextStyle.of(t.element(text)).style
      .merge(t.widget<Text>(text).style);
  return _Layout(
    t.getSize(target),
    t.getSize(text),
    t.getSize(icon),
    t.getTopLeft(text) - t.getTopLeft(target),
    t.getTopLeft(icon) - t.getTopLeft(target),
    style.color,
  );
}

Future<_Layout> _observeLayout(
  WidgetTester t,
  Finder target,
  String state,
) async {
  final focus = _focus(t, target);
  FocusManager.instance.primaryFocus?.unfocus();
  await frames(t, 40);
  if (state == 'focus') {
    await t.sendKeyEvent(LogicalKeyboardKey.shift);
    focus.requestFocus();
    await frames(t, 40);
    expect(focus.hasFocus, true);
  }
  TestGesture? gesture;
  if (state == 'pressed') {
    gesture = await t.startGesture(t.getCenter(target));
    await frames(t, 40);
  }
  try {
    return _layout(t, target);
  } finally {
    if (gesture != null) {
      await gesture.cancel();
      await frames(t, 40);
    }
  }
}

void _sameLayout(_Layout actual, _Layout reference) {
  expect(actual.outer, reference.outer);
  expect(actual.text, reference.text);
  expect(actual.textOffset, reference.textOffset);
  expect(actual.icon, reference.icon);
  expect(actual.iconOffset, reference.iconOffset);
  expect(actual.foreground, reference.foreground);
}

Widget panel({
  String? action = 'officialFleet.action.retry',
  Future<void> Function()? onAction,
}) => OfficialFleetStatePanel(
  icon: StarBridgeIconSemantic.warning,
  titleKey: 'officialFleet.unavailable.title',
  bodyKey: 'officialFleet.error.transient',
  actionKey: action,
  onAction: onAction,
);

void main() {
  setUpAll(loadFonts);
  for (final suite in InteractionSuite.values) {
    for (final source in ['pointer', 'keyboard', 'reader']) {
      testWidgets('3gk candidate $suite $source original async callback once', (
        t,
      ) async {
        final semantics = t.ensureSemantics();
        final pending = Completer<void>();
        final calls = <InteractionSource>[];
        try {
          size(t, const Size(1000, 900));
          await t.pumpWidget(
            scopedApp(
              panel(
                onAction: () {
                  calls.add(captureStarBridgeActivationSource()());
                  return pending.future;
                },
              ),
              suite,
            ),
          );
          await frames(t);
          await _act(t, source);
          expect(calls, [
            source == 'pointer'
                ? InteractionSource.pointer
                : InteractionSource.keyboard,
          ]);
          // No new local busy gate: the original owner still decides whether
          // its callback is admitted. Presentation must not swallow a second input.
          await _act(t, source);
          expect(
            calls,
            List.filled(
              2,
              source == 'pointer'
                  ? InteractionSource.pointer
                  : InteractionSource.keyboard,
            ),
          );
          expect(_button(t, _action).onActivate, isNotNull);
          expect(_button(t, _action).kind, StarBridgeActionKind.secondary);
          final label = AppStrings.of(t.element(_action))
              .text('officialFleet.action.retry');
          expect(
            find.descendant(of: _action, matching: find.text(label)),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: _action,
              matching: find.byWidgetPredicate(
                (w) =>
                    w is StarBridgeIcon &&
                    w.semantic == StarBridgeIconSemantic.refresh,
              ),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: _target,
              matching: find.byType(StarBridgeActionButton),
            ),
            findsOneWidget,
          );
          pending.complete();
          await frames(t);
          expect(calls, hasLength(2));
          expect(t.takeException(), isNull);
        } finally {
          if (!pending.isCompleted) pending.complete();
          await t.pumpWidget(const SizedBox());
          semantics.dispose();
        }
      });
    }
    for (final missing in ['callback', 'key']) {
      testWidgets('3gk candidate $suite missing $missing exposes no action', (
        t,
      ) async {
        size(t, const Size(1000, 900));
        await t.pumpWidget(
          scopedApp(
            panel(
              action: missing == 'key' ? null : 'officialFleet.action.retry',
              onAction: missing == 'callback' ? null : () async {},
            ),
            suite,
          ),
        );
        await frames(t);
        expect(_action, findsNothing);
        expect(_target, findsNothing);
        expect(
          find.byWidgetPredicate((w) => w is ButtonStyleButton),
          findsNothing,
        );
        expect(find.byType(SuitePressable), findsNothing);
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      });
    }
    for (final light in [false, true]) {
      for (final scale in [1.0, 1.5]) {
        testWidgets(
          '3gk candidate $suite shared secondary geometry light=$light scale=$scale',
          (t) async {
            size(t, Size(scale == 1 ? 1280 : 900, 1000));
            final nativeFocus = FocusNode();
            addTearDown(() async {
              await t.pumpWidget(const SizedBox());
              nativeFocus.dispose();
            });
            await t.pumpWidget(
              scopedApp(
                Builder(
                  builder: (context) => MediaQuery(
                    data: MediaQuery.of(context)
                        .copyWith(textScaler: TextScaler.linear(scale)),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        panel(onAction: () async {}),
                        Align(
                          widthFactor: 1,
                          heightFactor: 1,
                          child: Builder(
                            builder: (context) => StarBridgeActionButton(
                              controlKey: _native,
                              focusNode: nativeFocus,
                              kind: StarBridgeActionKind.secondary,
                              onActivate: (_) {},
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  StarBridgeIcon(
                                    StarBridgeIconSemantic.refresh,
                                    size: context.tokens.icons.small,
                                  ),
                                  SizedBox(width: context.tokens.space.xs),
                                  Text(
                                    AppStrings.of(context)
                                        .text('officialFleet.action.retry'),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                suite,
                light: light,
              ),
            );
            await frames(t, 40);
            expect(_target, findsOneWidget);
            final oldTarget = find.byKey(_native);
            for (final state in ['idle', 'focus', 'pressed']) {
              final reference = await _observeLayout(t, oldTarget, state);
              final actual = await _observeLayout(t, _action, state);
              _sameLayout(actual, reference);
            }
            expect(
              find.descendant(
                of: _action,
                matching: find.byWidgetPredicate(
                  (w) =>
                      w is StarBridgeIcon &&
                      w.semantic == StarBridgeIconSemantic.refresh,
                ),
              ),
              findsOneWidget,
            );
            expect(t.takeException(), isNull);
            await t.pumpWidget(const SizedBox());
          },
        );
      }
      testWidgets(
        '3gk candidate $suite loading static unique semantics light=$light',
        (t) async {
          final semantics = t.ensureSemantics();
          try {
            size(t, const Size(1000, 900));
            await t.pumpWidget(
              scopedApp(const OfficialFleetLoadingView(), suite, light: light),
            );
            await frames(t, 40);
            final context = t.element(find.byType(OfficialFleetLoadingView));
            final label = AppStrings.of(context).text('officialFleet.loading');
            final activity = t.widget<SocialReadActivity>(
              find.byType(SocialReadActivity),
            );
            expect(activity.source, InteractionSource.programmatic);
            expect(activity.opening, false);
            final labels = <String>[];
            for (final node in exposedNodes(t)) {
              final data = node.getSemanticsData();
              if (data.label.contains(label)) labels.add(data.label);
              expect(data.value.contains('%'), false);
            }
            expect(labels, [label]);
            if (suite == InteractionSuite.standard) {
              final spinner = find.byType(CircularProgressIndicator);
              expect(t.widget<CircularProgressIndicator>(spinner).value, .5);
              expect(
                t.getSize(spinner),
                Size.square(context.tokens.icons.medium),
              );
            } else {
              expect(
                t
                    .widget<LinearProgressIndicator>(
                      find.byType(LinearProgressIndicator),
                    )
                    .value,
                .5,
              );
            }
            expect(t.binding.hasScheduledFrame, false);
            await frames(t, 40);
            expect(t.binding.hasScheduledFrame, false);
            expect(t.takeException(), isNull);
          } finally {
            await t.pumpWidget(const SizedBox());
            semantics.dispose();
          }
        },
      );
    }
  }
}
