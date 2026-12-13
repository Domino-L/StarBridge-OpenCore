import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_copy.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_models.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_progress.dart';

void main() {
  const copy = OnboardingCopy(Locale('zh', 'CN'));
  final cases =
      <String, (OnboardingView, List<OnboardingStep>, OnboardingStep?)>{
        'legacy mode': (
          const OnboardingView(step: OnboardingStep.mode),
          OnboardingStep.values,
          OnboardingStep.local,
        ),
        'legacy mode without local': (
          const OnboardingView(step: OnboardingStep.mode),
          [OnboardingStep.log, OnboardingStep.mode, OnboardingStep.verify],
          OnboardingStep.verify,
        ),
        'missing local': (
          const OnboardingView(step: OnboardingStep.local),
          [OnboardingStep.log, OnboardingStep.online, OnboardingStep.verify],
          OnboardingStep.online,
        ),
        'missing final step': (
          const OnboardingView(step: OnboardingStep.summary),
          [OnboardingStep.log, OnboardingStep.verify],
          null,
        ),
        'empty stages': (const OnboardingView(), [], null),
        'only hidden stage': (
          const OnboardingView(step: OnboardingStep.mode),
          [OnboardingStep.mode],
          null,
        ),
        'completed': (
          const OnboardingView(completed: true),
          [OnboardingStep.log, OnboardingStep.verify],
          null,
        ),
      };
  for (final kind in OnboardingProgressKind.values) {
    for (final entry in cases.entries) {
      testWidgets('${kind.name} maps ${entry.key} to a visible stage', (
        tester,
      ) async {
        final (view, steps, current) = entry.value;
        final visible = steps.where((step) => step != OnboardingStep.mode);
        await tester.pumpWidget(
          MaterialApp(
            theme: buildStarBridgeTheme(
              FutureRestraintStyle.resolve(AppearanceMode.dark),
              copy.locale,
            ),
            home: Scaffold(
              body: OnboardingProgress(
                kind: kind,
                view: view,
                copy: copy,
                steps: steps,
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey('onboarding-stage-mode')),
          findsNothing,
        );
        if (kind == OnboardingProgressKind.bar) {
          final label = current == null
              ? copy
                    .text('progress.allDone')
                    .replaceAll('{total}', '${visible.length}')
              : copy
                    .text('progress.where')
                    .replaceAll(
                      '{n}',
                      '${visible.toList().indexOf(current) + 1}',
                    )
                    .replaceAll('{total}', '${visible.length}')
                    .replaceAll('{name}', copy.step(current));
          expect(find.text(label), findsOneWidget);
        } else {
          expect(
            find.text(copy.text('progress.current')),
            current == null ? findsNothing : findsOneWidget,
          );
          if (current != null) {
            final node = find.byKey(
              ValueKey('onboarding-stage-${current.name}'),
            );
            expect(
              find.ancestor(
                of: node,
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is Semantics && widget.properties.selected == true,
                ),
              ),
              findsOneWidget,
            );
          }
        }
      });
    }
  }
}
