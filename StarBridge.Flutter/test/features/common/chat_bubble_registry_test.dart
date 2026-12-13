import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skin.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_skins.dart';

import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;

import 'package:starbridge_interaction/starbridge_interaction.dart';

void main() {
  testWidgets('all five skins resolve in both themes', (tester) async {
    const ids = {
      'bubble.nightshade': true,
      'bubble.verdict': true,
      'bubble.nightfall-signal': true,
      // D417: 星图 and 座舱 were retired; still skins on sale take their place.
      'bubble.contour': false,
      'bubble.carbon': false,
    };
    final colors = <String, Color>{};
    for (final brightness in Brightness.values) {
      await tester.pumpWidget(
        scopedApp(
          Builder(
            builder: (context) => Theme(
              data: Theme.of(context).copyWith(brightness: brightness),
              child: Builder(
                builder: (context) {
                  for (final entry in ids.entries) {
                    final ChatBubbleSkin skin = resolveChatBubbleSkin(
                      entry.key,
                      context,
                    )!;
                    expect(skin.motion != null, entry.value);
                    if (entry.value) {
                      expect(
                        skin.motion!.entranceDuration,
                        greaterThan(Duration.zero),
                      );
                      expect(skin.motion!.flowColor, isNotNull);
                    }
                    expect(skin.paintAccent, isNotNull);
                    final previous = colors[entry.key];
                    if (previous != null) expect(skin.ownFill, isNot(previous));
                    colors[entry.key] = skin.ownFill;
                  }
                  expect(
                    resolveChatBubbleSkin('bubble.unknown', context),
                    isNull,
                  );
                  for (final retired in [
                    'bubble.starchart',
                    'bubble.cockpit',
                  ]) {
                    expect(
                      resolveChatBubbleSkin(retired, context),
                      isNull,
                      reason: 'D417: $retired was retired',
                    );
                  }
                  expect(
                    resolveChatBubbleSkin('bubble.verdict', context)!.cornerCut,
                    10,
                  );
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
          InteractionSuite.standard,
        ),
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('body and time contrast reach 4.5 for every skin and direction', (
    tester,
  ) async {
    for (final brightness in Brightness.values) {
      await tester.pumpWidget(
        scopedApp(
          Builder(
            builder: (context) {
              for (final id in [
                'bubble.nightshade',
                'bubble.verdict',
                'bubble.nightfall-signal',
                'bubble.contour',
                'bubble.carbon',
              ]) {
                final skin = resolveChatBubbleSkin(id, context)!;
                for (final mine in [true, false]) {
                  final plate = skin.decoration(mine: mine, first: true);
                  final gradient = plate.gradient;
                  final stops = gradient is LinearGradient
                      ? gradient.colors
                      : [plate.color!];
                  for (final (role, foreground) in [
                    ('body', context.tokens.colors.textPrimary),
                    ('time', skin.timeColor),
                  ]) {
                    for (final background in stops) {
                      expect(
                        _contrast(foreground, background),
                        greaterThanOrEqualTo(4.5),
                        reason: '$id / $brightness / mine=$mine / $role',
                      );
                    }
                  }
                }
              }
              return const SizedBox.shrink();
            },
          ),
          InteractionSuite.standard,
          light: brightness == Brightness.light,
        ),
      );
      expect(tester.takeException(), isNull);
    }
  });
}

double _contrast(Color foreground, Color background) {
  final text = Color.alphaBlend(foreground, background).computeLuminance();
  final fill = background.computeLuminance();
  return text > fill
      ? (text + .05) / (fill + .05)
      : (fill + .05) / (text + .05);
}
