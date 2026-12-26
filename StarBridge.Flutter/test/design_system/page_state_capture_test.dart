// Real Flutter renders of today's page states next to StarBridgePageState,
// for the board (D511: previews are real renders). Runs only with
// --dart-define=PAGE_STATE_CAPTURE_DIR=<dir>; otherwise it returns at once.
// "Before" cells mount the pages' own state widgets, or repeat a page's plain
// Text exactly as the page writes it. Test-only copy, never product data.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/components/starbridge_page_state.dart';
import 'package:starbridge_flutter/design_system/icons/icon_semantic.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_states.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_support_views.dart';
import 'package:starbridge_flutter/features/personal_profile/personal_profile_read_status.dart';

import '../features/friends/social_layout_test.dart' show loadFonts;

const _dir = String.fromEnvironment('PAGE_STATE_CAPTURE_DIR');
const _locale = String.fromEnvironment(
  'PAGE_STATE_CAPTURE_LOCALE',
  defaultValue: 'zh_CN',
);

typedef _Cell = (String page, Widget Function(BuildContext) build);

Locale get _loc => switch (_locale) {
  'en' => const Locale('en'),
  'zh_TW' => const Locale('zh', 'TW'),
  _ => const Locale('zh', 'CN'),
};

Widget _plain(BuildContext context, String text, {bool warning = false}) {
  final tokens = context.tokens;
  return Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: warning ? TextStyle(color: tokens.colors.warning) : null,
      ),
    ),
  );
}

String _s(BuildContext c, String key) => AppStrings.of(c).text(key);
void _noop(Object? _) {}
Future<void> _retry() async {}

final _before = <_Cell>[
  ('主舰队 · 未登录', (c) => const OfficialFleetSignedOutView()),
  ('个人页 · 未登录', (c) => const PersonalProfileSignedOutView()),
  ('房间 · 未登录', (c) => _plain(c, _s(c, 'rooms.signedOutBody'))),
  (
    '主舰队 · 读取失败',
    (c) => const OfficialFleetUnavailableView(
      failureKey: 'officialFleet.error.transient',
      onRetry: _retry,
    ),
  ),
  ('交易大厅 · 读取失败', (c) => MarketNotice('暂时无法读取市场数据。', retry: () {})),
  ('通知 · 读取失败', (c) => _plain(c, '暂时无法读取通知，请稍后刷新。', warning: true)),
  ('私信 · 账号恢复中', (c) => _plain(c, '账号恢复后会自动同步。')),
  ('交易消息 · 同一状态', (c) => _plain(c, '读取失败，点此重试')),
  ('主舰队 · 加载中', (c) => const OfficialFleetLoadingView()),
  ('房间 · 空', (c) => _plain(c, _s(c, 'rooms.empty'))),
];

final _after = <_Cell>[
  (
    '主舰队 · 未登录',
    (c) => StarBridgePageState.signedOut(
      body: _s(c, 'officialFleet.signedOut.body'),
      onAction: _noop,
    ),
  ),
  (
    '个人页 · 未登录',
    (c) => const StarBridgePageState.signedOut(
      body: '登录后查看和编辑你的个人主页。',
      onAction: _noop,
    ),
  ),
  (
    '房间 · 未登录',
    (c) => const StarBridgePageState.signedOut(
      body: '登录后可以浏览、创建和加入房间。',
      onAction: _noop,
    ),
  ),
  (
    '主舰队 · 读取失败',
    (c) => StarBridgePageState.failed(
      body: _s(c, 'officialFleet.error.transient'),
      onAction: _noop,
    ),
  ),
  (
    '交易大厅 · 读取失败',
    (c) =>
        const StarBridgePageState.failed(body: '市场服务暂时没有响应。', onAction: _noop),
  ),
  (
    '通知 · 读取失败（面板内）',
    (c) => const StarBridgePageState.failed(
      body: '通知服务暂时没有响应。',
      onAction: _noop,
      size: StarBridgePageStateSize.inline,
    ),
  ),
  (
    '私信 · 账号恢复中',
    (c) => const StarBridgePageState.failed(
      body: '账号连接正在恢复，恢复后会自动重试。',
      onAction: _noop,
    ),
  ),
  (
    '交易消息 · 同一状态',
    (c) => const StarBridgePageState.failed(
      body: '账号连接正在恢复，恢复后会自动重试。',
      onAction: _noop,
    ),
  ),
  ('主舰队 · 加载中', (c) => const StarBridgePageState.loading()),
  (
    '房间 · 空',
    (c) => StarBridgePageState.empty(
      icon: StarBridgeIconSemantic.room,
      title: '当前没有可见房间',
      body: '可以创建一个房间，或稍后刷新。',
      actionLabel: '创建房间',
      onAction: _noop,
      secondaryLabel: '刷新',
      onSecondary: _noop,
    ),
  ),
];

Widget _sheet(
  List<_Cell> cells,
  AppearanceMode mode,
  String heading,
) => RepaintBoundary(
  key: const Key('page-state-capture'),
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: _loc,
    supportedLocales: AppStrings.supportedLocales,
    localizationsDelegates: const [
      AppStringsDelegate(),
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: buildStarBridgeTheme(FutureRestraintStyle.resolve(mode), _loc),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: true),
      child: child!,
    ),
    home: Scaffold(
      body: Builder(
        builder: (context) {
          final tokens = context.tokens;
          return Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(heading, style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 12),
                Expanded(
                  child: GridView.count(
                    crossAxisCount: 2,
                    mainAxisSpacing: 12,
                    crossAxisSpacing: 12,
                    childAspectRatio: 1.9,
                    physics: const NeverScrollableScrollPhysics(),
                    children: [
                      for (final (page, build) in cells)
                        DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: tokens.colors.textSecondary.withValues(
                                alpha: 0.25,
                              ),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              ColoredBox(
                                color: tokens.colors.textPrimary.withValues(
                                  alpha: 0.06,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  child: Text(
                                    page,
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelMedium,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: ClipRect(child: Builder(builder: build)),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    ),
  ),
);

Future<void> _shot(WidgetTester tester, String name) =>
    tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(const Key('page-state-capture')),
      );
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(_dir).create(recursive: true);
      await File('$_dir/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });

void main() {
  testWidgets('capture page states before and after', (tester) async {
    if (_dir.isEmpty) return;
    await tester.runAsync(loadFonts);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1400, 2000);
    for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
      for (final (name, cells, heading) in [
        ('before', _before, '现在：各页自己写的状态'),
        ('after', _after, '统一后：StarBridgePageState'),
      ]) {
        await tester.pumpWidget(_sheet(cells, mode, heading));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        await _shot(tester, '$name-${mode.name}-$_locale');
      }
    }
  });
}
