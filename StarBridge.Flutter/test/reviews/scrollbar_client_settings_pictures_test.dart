// Review pictures only (not part of the gate): the client and settings scroll
// areas with the mouse over their end edge. Run with STARBRIDGE_CAPTURE_SOCIAL=1
// and STARBRIDGE_TEST_VISUAL_DIR=<dir>; without them nothing is written.
import 'dart:io' show Platform;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/legal/third_party_license_details.dart';
import 'package:starbridge_flutter/app/legal/third_party_license_index.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/features/settings/client_license.dart';
import 'package:starbridge_flutter/app/runtime/usage_terms_page.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';
import 'package:starbridge_flutter/design_system/scrolling/starbridge_scroll_behavior.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/settings/application_update_dialog.dart';
import 'package:starbridge_flutter/features/settings/application_update_status.dart';

import '../features/friends/social_layout_test.dart'
    show size, loadFonts, capture;

final _windows = TargetPlatformVariant.only(TargetPlatform.windows);

final _longNotes = [
  for (var i = 0; i < 40; i++) '- 第 $i 条更新说明，右边写到头看看滚动条会不会压住这一行的字',
].join('\n');

const _posterNotes =
    '# 主舰队上线（测试版）\n'
    '交易大厅接入 SCM 市场，社区组织换上新的两屏页面。\n'
    '- 【主舰队】成员、聊天、舰船、管理和召集都接进了客户端\n'
    '- 【交易大厅】接入 SCM 市场，挂单、关注和交易私信都在这里\n'
    '- 【社区组织】已加入的组织换成和主舰队同样的两屏页面\n'
    '- 【城市成就】到达四座城市，游戏日志确认地点后解锁\n';

Widget _app(Widget home) => MaterialApp(
  debugShowCheckedModeBanner: false,
  locale: const Locale('zh', 'CN'),
  supportedLocales: AppStrings.supportedLocales,
  localizationsDelegates: const [
    AppStringsDelegate(),
    ...GlobalMaterialLocalizations.delegates,
  ],
  scrollBehavior: const StarBridgeScrollBehavior(),
  theme: buildStarBridgeTheme(
    FutureRestraintStyle.resolve(AppearanceMode.dark),
    const Locale('zh', 'CN'),
  ),
  home: Scaffold(body: home),
);

Widget _update(String version, String notes) => ApplicationUpdateDialog(
  startupAnnouncement: true,
  initialStatus: ApplicationUpdateStatus.parse({
    'schemaVersion': 1,
    'state': 'available',
    'currentVersion': '0.7.1',
    'availableVersion': version,
    'notes': notes,
  }),
  prepare: (_) async => throw StateError('Never installs'),
);

Future<void> _shoot(
  WidgetTester tester,
  Widget home,
  Size area,
  String name, {
  Finder? scrollable,
}) async {
  size(tester, area);
  final boundary = GlobalKey();
  await tester.pumpWidget(RepaintBoundary(key: boundary, child: _app(home)));
  await tester.pumpAndSettle();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 100)),
  );
  await tester.pumpAndSettle();
  if ((Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'] ?? '').isNotEmpty) {
    await capture(tester, boundary, '$name-idle');
  }
  // Hover the end edge of the scroll area so the hover-only bar shows.
  final rect = tester.getRect((scrollable ?? find.byType(Scrollable)).first);
  final at = Offset(rect.right - 5, rect.top + 24);
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: at - const Offset(0, 8));
  await tester.pump();
  await mouse.moveTo(at);
  await tester.pumpAndSettle();
  if ((Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'] ?? '').isNotEmpty) {
    await capture(tester, boundary, name);
  }
  await mouse.removePointer();
  await tester.pumpWidget(const SizedBox());
}

void main() {
  setUpAll(loadFonts);

  testWidgets('1 update panel', (tester) async {
    await _shoot(
      tester,
      _update('0.7.2.1', '# 小更新\n$_longNotes'),
      const Size(900, 640),
      'scroll-client-1-update-panel',
    );
  }, variant: _windows);

  testWidgets('2 update poster', (tester) async {
    await _shoot(
      tester,
      _update('0.7.2', _posterNotes),
      const Size(960, 600),
      'scroll-client-2-update-poster',
    );
  }, variant: _windows);

  testWidgets('3 usage terms', (tester) async {
    await _shoot(
      tester,
      UsageTermsPage(
        saving: false,
        failed: false,
        savingSource: InteractionSource.pointer,
        readLicense: () async => ClientLicenseDocument(
          ClientLicenseState.ready,
          [for (var i = 0; i < 80; i++) '第 $i 行许可文本，一直写到右边看滚动条会不会压住字。']
              .join('\n'),
        ),
        onAccept: () {},
        onExit: (_) {},
      ),
      const Size(900, 640),
      'scroll-client-3-usage-terms',
      scrollable: find.descendant(
        of: find.byKey(const Key('usage-terms-scroll')),
        matching: find.byType(Scrollable),
      ),
    );
  }, variant: _windows);

  testWidgets('4 third-party license details', (tester) async {
    final package = ThirdPartyLicenseIndex([
      LicenseEntryWithLineBreaks(
        const ['demo_package'],
        [for (var i = 0; i < 60; i++) '第 $i 段许可条款，写满一整行，看右边的滚动条会不会压住这一段的字。']
            .join('\n\n'),
      ),
    ]).packages.single;
    await _shoot(
      tester,
      ThirdPartyLicenseDetails(
        package: package,
        source: InteractionSource.pointer,
      ),
      const Size(900, 640),
      'scroll-client-4-license-details',
    );
  }, variant: _windows);
}
