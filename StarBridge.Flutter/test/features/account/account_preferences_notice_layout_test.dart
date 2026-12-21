import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/brand/scm_success_motion.dart';
import 'package:starbridge_flutter/design_system/surfaces/starbridge_surface.dart';
import 'package:starbridge_flutter/features/account/account_models.dart';
import 'package:starbridge_flutter/features/account/account_module.dart';
import 'package:starbridge_flutter/features/account/account_page.dart';
import 'package:starbridge_flutter/features/account/account_port.dart';
import 'package:starbridge_flutter/features/account/account_profile_preferences_card.dart';
import 'package:starbridge_flutter/features/account/account_view_components.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';

import '../friends/social_layout_test.dart' show loadFonts;
import '../gameplay_time/gameplay_time_test.dart' show app;

class _FailingPreferences implements AccountPort {
  final delegate = InMemoryAccountAdapter.forReview(
    AccountReviewState.signedIn,
  );

  @override
  Stream<AccountInvalidation> get invalidations => delegate.invalidations;
  @override
  Future<AccountPortResult> read() => delegate.read();
  @override
  Future<AccountPortResult> execute(AccountPortCommand command) async =>
      const AccountPortResult.failed(
        AccountFailure(
          code: 'refused',
          messageKey: 'account.preferences.readOnly',
          retryable: true,
        ),
      );

  @override
  Future<void> close() => delegate.close();
}

// 0.7.4.3: a failed preference save shows its message box inside the
// preferences card on the row inset, not edge to edge on the card border.
void main() {
  setUpAll(() async {
    await loadFonts();
    await ScmSuccessMotion.verifyArtwork();
  });

  testWidgets('preference failure box sits on the row inset', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 1500);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final module = createAccountModule(_FailingPreferences());
    addTearDown(module.dispose);
    await module.initialize();
    final shot = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: shot,
        child: app(SizedBox(height: 1400, child: AccountPage(module: module))),
      ),
    );
    await tester.pumpAndSettle();
    final control = find.byKey(const Key('account-time-zone-control'));
    await tester.ensureVisible(control);
    await tester.tap(control);
    await tester.pumpAndSettle();
    final item = find.byKey(
      const ValueKey<Object>(('account-time-zone', 'America/Regina')),
    );
    await tester.ensureVisible(item);
    await tester.tap(item);
    await tester.pumpAndSettle();

    final card = find.byType(AccountProfilePreferencesCard);
    final box = find.descendant(
      of: card,
      matching: find.byType(AccountMessagePanel),
    );
    expect(box, findsOneWidget);
    await tester.ensureVisible(box);
    await tester.pumpAndSettle();

    final dir = Platform.environment['STARBRIDGE_AUDIO_NOTICE_SHOTS'];
    if (dir != null && dir.isNotEmpty) {
      debugDisableShadows = false;
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        final boundary =
            shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final area = tester
            .getRect(card)
            .inflate(16)
            .intersect(Offset.zero & boundary.size);
        final image = await (boundary.debugLayer! as OffsetLayer).toImage(area);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('$dir/account-preferences-failed.png')
            .writeAsBytes(data!.buffer.asUint8List());
        image.dispose();
      });
      debugDisableShadows = true;
    }

    final surface = tester.getRect(
      find.ancestor(of: box, matching: find.byType(StarBridgeSurface)).first,
    );
    final panel = tester.getRect(box);
    expect(panel.left - surface.left, greaterThanOrEqualTo(12));
    expect(surface.right - panel.right, greaterThanOrEqualTo(12));
    expect(tester.takeException(), isNull);
  });
}
