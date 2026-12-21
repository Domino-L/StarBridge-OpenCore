import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/icons/icon_semantic.dart';
import 'package:starbridge_flutter/design_system/icons/starbridge_icon.dart';
import 'package:starbridge_flutter/features/direct_messages/chat_avatar.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';

const photo =
    'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
Widget scene(String? source, {double size = 36, String label = 'Fixture'}) =>
    MaterialApp(
      localizationsDelegates: const [AppStringsDelegate()],
      theme: buildStarBridgeTheme(
        FutureRestraintStyle.resolve(AppearanceMode.dark),
        const Locale('en'),
      ),
      home: ChatAvatar(label: label, source: source, size: size),
    );

void main() {
  testWidgets('avatar switches between initial, account icon and inline PNG', (
    tester,
  ) async {
    final account = find.byWidgetPredicate(
      (w) =>
          w is StarBridgeIcon && w.semantic == StarBridgeIconSemantic.account,
    );
    await tester.pumpWidget(scene(null, label: '  星桥'));
    await tester.pumpAndSettle();
    expect(find.text('星'), findsOneWidget);
    expect(account, findsNothing);
    expect(find.byType(Image), findsNothing);
    await tester.pumpWidget(scene(null, label: ''));
    await tester.pumpAndSettle();
    expect(account, findsOneWidget);
    expect(find.text('星'), findsNothing);
    await tester.pumpWidget(scene(photo, label: '星桥'));
    await tester.pumpAndSettle();
    // The decoder runs outside the test clock. Wait for a painted frame,
    // not just an Image that might still fall back on a decode error.
    final pixels = find.byType(RawImage);
    for (var i = 0; i < 100; i++) {
      if (tester.widget<RawImage>(pixels).image != null) break;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(tester.widget<RawImage>(pixels).image, isNotNull);
    expect(account, findsNothing);
    expect(find.text('星'), findsNothing);
  });

  testWidgets(
    'chat accepts account-sized inline photo while keeping bounded decode',
    (tester) async {
      final data = Uint8List(300000);
      final png = base64Decode(photo.split(',').last);
      data.setRange(0, png.length, png);
      await tester.pumpWidget(
        scene('data:image/png;base64,${base64Encode(data)}'),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      final provider =
          tester.widget<Image>(find.byType(Image)).image as ResizeImage;
      expect(provider.width, 96);
      await tester.pumpWidget(scene('https://untrusted.invalid/avatar.png'));
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNothing);
    },
  );
  testWidgets(
    'chat avatar reuses decoded bytes through repeated parent updates',
    (tester) async {
      await tester.pumpWidget(scene(photo));
      await tester.pumpAndSettle();
      final first =
          tester.widget<Image>(find.byType(Image)).image as ResizeImage;
      for (var index = 0; index < 10; index++) {
        await tester.pumpWidget(scene(photo, size: 36 + index.toDouble()));
        final current =
            tester.widget<Image>(find.byType(Image)).image as ResizeImage;
        expect(
          (current.imageProvider as MemoryImage).bytes,
          same((first.imageProvider as MemoryImage).bytes),
        );
      }
      await tester.pumpWidget(scene(null));
      expect(find.byType(Image), findsNothing);
      await tester.pumpWidget(scene('data:image/png;base64,%%%'));
      expect(find.byType(Image), findsNothing);
      await tester.pumpWidget(scene('https://example.invalid/avatar.png'));
      expect(
        find.byType(Image),
        findsNothing,
        reason: 'Peer avatars cannot opt into remote URLs',
      );
      await tester.pumpWidget(const SizedBox());
    },
  );
}
