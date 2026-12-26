import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/icons/standard_icon.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/communities/community_workspace_image.dart';

void main() {
  late ui.Image source;
  final a = Uint8List.fromList([1]),
      b = Uint8List.fromList([2]),
      c = Uint8List.fromList([3]);
  final images = find.byType(RawImage);
  // One theme for every pump: a new one each time makes MaterialApp animate
  // between them for 200 ms, longer than the fade under test.
  final theme = buildStarBridgeTheme(
    FutureRestraintStyle.resolve(AppearanceMode.dark),
    const Locale('en'),
  );

  Widget view(
    Uint8List? bytes, {
    bool fade = true,
    bool still = false,
    bool peek = false,
  }) => MaterialApp(
    theme: theme,
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: still),
      child: Center(
        child: SizedBox(
          width: 48,
          height: 48,
          child: CommunityWorkspaceImage(
            bytes: bytes,
            icon: StandardIconSemantic.person,
            fadeOnChange: fade,
            peek: peek ? (_, _) => source.clone() : null,
            decoder: (_, _) async => source.clone(),
          ),
        ),
      ),
    ),
  );

  Future<void> open(WidgetTester tester) async {
    source = (await tester.runAsync(
      () => createTestImage(width: 4, height: 4, cache: false),
    ))!;
  }

  /// The widgets are gone: only the fixture may still hold the pixels.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    expect(source.debugGetOpenHandleStackTraces(), hasLength(1));
    source.dispose();
  }

  testWidgets('a different picture fades in over the shown one', (
    tester,
  ) async {
    await open(tester);
    await tester.pumpWidget(view(a));
    await tester.pump();
    expect(images, findsOneWidget, reason: 'the first picture just appears');
    // The spinner that it replaced had already asked for one more frame.
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
    final place = tester.getRect(find.byType(CommunityWorkspaceImage));

    await tester.pumpWidget(view(b));
    await tester.pump();
    expect(images, findsNWidgets(2));
    expect(tester.getRect(images.last), place);
    await tester.pump(const Duration(milliseconds: 90));
    final incoming = tester.widget<RawImage>(images.last);
    expect(incoming.opacity!.value, closeTo(.5, .1));
    expect(tester.widget<RawImage>(images.first).opacity, isNull);
    expect(tester.getRect(images.last), place);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(images, findsOneWidget);
    expect(tester.getRect(images), place);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await close(tester);
  });

  testWidgets('equal bytes, a removal and stillness never show two layers', (
    tester,
  ) async {
    await open(tester);
    await tester.pumpWidget(view(a, peek: true));
    expect(images, findsOneWidget, reason: 'a cached first frame');
    await tester.pumpWidget(view(Uint8List.fromList([1]), peek: true));
    await tester.pump();
    expect(images, findsOneWidget);
    await tester.pumpWidget(view(b, still: true));
    await tester.pump();
    expect(images, findsOneWidget);
    await tester.pumpWidget(view(c, fade: false));
    await tester.pump();
    expect(images, findsOneWidget, reason: 'other users keep the plain swap');
    await tester.pumpWidget(view(a));
    await tester.pump();
    expect(images, findsNWidgets(2));
    await tester.pumpWidget(view(null));
    expect(images, findsNothing);
    await close(tester);
  });

  testWidgets('a second change and an unmount release the old layer', (
    tester,
  ) async {
    await open(tester);
    await tester.pumpWidget(view(a));
    await tester.pump();
    await tester.pumpWidget(view(b));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pumpWidget(view(c));
    await tester.pump();
    expect(images, findsNWidgets(2));
    await tester.pump(const Duration(milliseconds: 60));
    await close(tester);
  });
}
