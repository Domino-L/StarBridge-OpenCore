// Opt in with --dart-define=LOGIN_FIRSTUSE_CAPTURE_DIR=<dir>.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/brand/scm_success_motion.dart';
import 'package:starbridge_flutter/features/account/account_view_components.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_copy.dart';

import '../friends/social_layout_test.dart' show loadFonts;
import 'login_firstuse_harness.dart';

const _dir = String.fromEnvironment('LOGIN_FIRSTUSE_CAPTURE_DIR');
const _code = 'firstUse.evidence_required';

Future<void> _capture(WidgetTester tester, String name) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(captureBoundary),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(_dir).create(recursive: true);
      await File('$_dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

void main() {
  testWidgets('capture failed sign-in and account panel', (tester) async {
    if (_dir.isEmpty) return;
    debugDisableShadows = false;
    try {
      await tester.runAsync(loadFonts);
      await tester.runAsync(ScmSuccessMotion.verifyArtwork);
      for (final (label, locale) in const [
        ('zh-CN', Locale('zh', 'CN')),
        ('zh-TW', Locale('zh', 'TW')),
        ('en', Locale('en', 'US')),
      ]) {
        await openFailedLogin(tester, locale, _code);
        final message = find.text(OnboardingCopy(locale).failure(_code));
        expect(
          find.descendant(of: find.byKey(loginDialog), matching: message),
          findsOneWidget,
        );
        await _capture(tester, 'dialog-$label');
        await closeFailedLogin(tester);
        tester.view.physicalSize = const Size(960, 420);
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(AccountMessagePanel),
            matching: message,
          ),
          findsOneWidget,
        );
        await _capture(tester, 'account-$label');
        await tester.pumpWidget(const SizedBox.shrink());
      }
    } finally {
      debugDisableShadows = true;
    }
  });
}
