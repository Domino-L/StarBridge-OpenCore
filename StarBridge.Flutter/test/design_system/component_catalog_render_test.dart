// Real-render catalog of the D791 shared components (avatar, search box,
// pagination bar, batch bar). Writes PNGs to STARBRIDGE_TEST_VISUAL_DIR
// (component-catalog/) for COMPONENT-CATALOG.md; asserts only geometry.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/design_system/components/starbridge_avatar.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_batch_bar.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_pagination_bar.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_search_field.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';

import '../_support/visual_output_dir.dart';
import '../features/friends/social_layout_test.dart' show loadFonts;

const _root = Key('catalog-root');

const _labels = StarBridgePaginationLabels(
  first: '首页',
  previous: '上一页',
  next: '下一页',
  page: '第 {n} 页',
  pageOf: '第 {n} / {total} 页',
  pageNumber: '页码',
  jump: '跳转',
  pageSize: '每页',
);

Widget _section(BuildContext context, String title, Widget child) => Padding(
  padding: const EdgeInsets.only(bottom: 28),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 10),
      child,
    ],
  ),
);

class _Catalog extends StatelessWidget {
  const _Catalog();

  @override
  Widget build(BuildContext context) {
    final filled = TextEditingController(text: '星海');
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _section(
            context,
            '头像 StarBridgeAvatar（圆角 6）',
            Row(
              children: [
                for (final (size, initial) in [
                  (24.0, 'L'),
                  (32.0, '星'),
                  (40.0, null),
                  (56.0, 'A'),
                ]) ...[
                  StarBridgeAvatar(
                    key: Key('avatar-$size'),
                    size: size,
                    initial: initial,
                  ),
                  const SizedBox(width: 16),
                ],
                StarBridgeAvatar(
                  key: const Key('avatar-image'),
                  size: 56,
                  image: Container(
                    width: 56,
                    height: 56,
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        colors: [Color(0xFF2B6CB0), Color(0xFF9F7AEA)],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          _section(
            context,
            '搜索框 StarBridgeSearchField（回车搜索，× / Esc 清除）',
            const Row(
              children: [
                SizedBox(
                  width: 280,
                  child: StarBridgeSearchField(
                    key: Key('search-empty'),
                    hint: '搜索成员',
                    clearLabel: '清除',
                    shortcutLabel: 'Ctrl F',
                  ),
                ),
                SizedBox(width: 16),
              ],
            ),
          ),
          SizedBox(
            width: 280,
            child: StarBridgeSearchField(
              key: const Key('search-filled'),
              hint: '搜索成员',
              clearLabel: '清除',
              controller: filled,
            ),
          ),
          const SizedBox(height: 28),
          _section(
            context,
            '分页条 StarBridgePaginationBar',
            StarBridgePaginationBar(
              key: const Key('pager'),
              namespace: 'catalog',
              labels: _labels,
              page: 3,
              totalPages: 12,
              onFirst: () {},
              onPrevious: () {},
              onNext: () {},
              onJump: (_) {},
              pageSize: 20,
              pageSizes: const [20, 50, 100],
              onPageSize: (_) {},
            ),
          ),
          _section(
            context,
            '批量操作条 StarBridgeBatchBar',
            SizedBox(
              width: 760,
              child: StarBridgeBatchBar(
                key: const Key('batch'),
                count: 3,
                countLabel: (n) => '已选 $n 项',
                actions: [
                  StarBridgeBatchAction(label: '分配角色', onActivate: (_) {}),
                  const StarBridgeBatchAction(
                    label: '移出',
                    kind: StarBridgeActionKind.danger,
                    onActivate: null,
                    disabledReason: '需要管理员权限',
                  ),
                ],
                clearLabel: '取消选择',
                onClear: (_) {},
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _capture(WidgetTester tester, String name) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_root),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      final out = File('${visualOutputDir('component-catalog')}/$name');
      await out.parent.create(recursive: true);
      await out.writeAsBytes(bytes.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

void main() {
  setUpAll(loadFonts);
  for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
    final tag = mode == AppearanceMode.dark ? 'dark' : 'light';
    testWidgets('component catalog $tag', (tester) async {
      tester.view.physicalSize = const Size(960, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      // Real shadows (flutter_test paints them as solid black otherwise);
      // restored in the body, before the binding's end-of-test check.
      debugDisableShadows = false;
      try {
        const locale = Locale('zh', 'CN');
        final tokens = StyleRegistry()
            .resolve(AppPreferences.defaults.designStyleId, mode)
            .tokens;
        await tester.pumpWidget(
          RepaintBoundary(
            key: _root,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              locale: locale,
              supportedLocales: AppStrings.runtimeSupportedLocales(),
              localizationsDelegates: const [
                AppStringsDelegate(),
                ...GlobalMaterialLocalizations.delegates,
              ],
              theme: buildStarBridgeTheme(tokens, locale),
              home: const Scaffold(body: _Catalog()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Avatars are square at every size; the batch bar stays one line (two would be ~120).
        for (final size in [24.0, 32.0, 40.0, 56.0]) {
          expect(
            tester.getSize(find.byKey(Key('avatar-$size'))),
            Size(size, size),
          );
        }
        expect(
          tester.getSize(find.byKey(const Key('search-empty'))).height,
          StarBridgeSearchField.height,
        );
        expect(find.bySemanticsLabel('清除'), findsOneWidget);
        expect(
          tester.getSize(find.byKey(const Key('batch'))).height,
          lessThan(90),
        );

        await _capture(tester, 'catalog-$tag.png');
        await tester.pumpWidget(const SizedBox());
      } finally {
        debugDisableShadows = true;
      }
    });
  }
}
