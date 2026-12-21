// Preview-only prototype of the 0.7.4.2 settings look ("settings v2"):
// rail with search, group headings outside the cards, one row grammar.
// Built from the real tokens and controls; not product code.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/design_system/icons/icon_semantic.dart';
import 'package:starbridge_flutter/design_system/icons/starbridge_icon.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_segmented_control.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/surfaces/starbridge_surface.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';

import '../_support/visual_output_dir.dart';

const v2Root = Key('settings-v2-root');

Future<bool> v2Noop<T>(T _) async => true;

Future<void> pumpV2(
  WidgetTester tester,
  Widget body, {
  required AppearanceMode mode,
  Size size = const Size(1280, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  const locale = Locale('zh', 'CN');
  final tokens = StyleRegistry()
      .resolve(AppPreferences.defaults.designStyleId, mode)
      .tokens;
  await tester.pumpWidget(
    RepaintBoundary(
      key: v2Root,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: locale,
        supportedLocales: AppStrings.runtimeSupportedLocales(),
        localizationsDelegates: const [
          AppStringsDelegate(),
          ...GlobalMaterialLocalizations.delegates,
        ],
        theme: buildStarBridgeTheme(tokens, locale),
        home: Scaffold(body: body),
      ),
    ),
  );
  await tester.runAsync(() async {
    for (final element in find.byType(Image).evaluate()) {
      await precacheImage((element.widget as Image).image, element);
    }
  });
  await tester.pumpAndSettle();
}

Future<void> captureV2(WidgetTester tester, String name) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(v2Root),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      final out = File('${visualOutputDir('settings-0742')}/$name');
      await out.parent.create(recursive: true);
      await out.writeAsBytes(bytes.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

/// One rail entry: icon + one-line label. Descriptions moved into the page.
typedef V2Section = (StarBridgeIconSemantic icon, String label);

const v2Sections = <V2Section>[
  (StarBridgeIconSemantic.account, '账号与识别'),
  (StarBridgeIconSemantic.generalData, '常规'),
  (StarBridgeIconSemantic.scene, '个性化'),
  (StarBridgeIconSemantic.privacy, '隐私'),
  (StarBridgeIconSemantic.reminder, '提醒'),
  (StarBridgeIconSemantic.cache, '数据与记录'),
  (StarBridgeIconSemantic.statusGame, '屏幕读取'),
  (StarBridgeIconSemantic.diagnostics, '诊断与维护'),
  (StarBridgeIconSemantic.legalNotice, '帮助与支持'),
];

class V2Shell extends StatelessWidget {
  const V2Shell({
    required this.selected,
    required this.page,
    this.query,
    this.results,
    super.key,
  });

  final String selected;
  final Widget page;

  /// A typed search shows results in place of the page.
  final String? query;
  final Widget? results;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 232,
          child: StarBridgeSurface(
            role: SurfaceRole.navigation,
            borderRadius: BorderRadius.zero,
            padding: EdgeInsets.fromLTRB(
              t.space.md,
              t.space.lg,
              t.space.md,
              t.space.md,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.only(left: t.space.xs),
                  child: Text('设置', style: theme.textTheme.titleLarge),
                ),
                SizedBox(height: t.space.md),
                _SearchField(query: query),
                SizedBox(height: t.space.md),
                for (final (icon, label) in v2Sections)
                  _RailItem(
                    icon: icon,
                    label: label,
                    selected: query == null && label == selected,
                  ),
              ],
            ),
          ),
        ),
        Expanded(child: results ?? page),
      ],
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({this.query});
  final String? query;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final theme = Theme.of(context);
    final active = query != null;
    return Container(
      height: 36,
      padding: EdgeInsets.symmetric(horizontal: t.space.sm),
      decoration: BoxDecoration(
        borderRadius: t.shape.small,
        border: Border.all(
          color: active ? t.colors.accent : theme.dividerColor,
        ),
      ),
      child: Row(
        children: [
          Icon(Icons.search, size: 18, color: t.colors.textSecondary),
          SizedBox(width: t.space.xs),
          Expanded(
            child: Text(
              query ?? '搜索设置',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: active ? t.colors.textPrimary : t.colors.textSecondary,
              ),
            ),
          ),
          if (!active)
            Text(
              'Ctrl F',
              style: theme.textTheme.labelSmall?.copyWith(
                color: t.colors.textDisabled,
              ),
            ),
        ],
      ),
    );
  }
}

class _RailItem extends StatelessWidget {
  const _RailItem({
    required this.icon,
    required this.label,
    required this.selected,
  });
  final StarBridgeIconSemantic icon;
  final String label;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final color = selected ? t.colors.accent : t.colors.textSecondary;
    return Container(
      height: 38,
      margin: EdgeInsets.only(bottom: t.space.xxs),
      padding: EdgeInsets.symmetric(horizontal: t.space.sm),
      decoration: BoxDecoration(
        color: selected ? t.colors.accentSoft : null,
        borderRadius: t.shape.small,
      ),
      child: Row(
        children: [
          StarBridgeIcon(icon, size: 18, color: color),
          SizedBox(width: t.space.sm),
          Text(
            label,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: selected ? t.colors.textPrimary : t.colors.textSecondary,
              fontWeight: selected ? FontWeight.w600 : null,
            ),
          ),
        ],
      ),
    );
  }
}

/// Page: title, one line of description, then groups.
class V2Page extends StatelessWidget {
  const V2Page({
    required this.title,
    required this.description,
    required this.groups,
    super.key,
  });
  final String title;
  final String description;
  final List<Widget> groups;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final theme = Theme.of(context);
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(40, 28, 40, 40),
      child: Align(
        alignment: AlignmentDirectional.topStart,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: theme.textTheme.headlineSmall),
              SizedBox(height: t.space.xxs),
              Text(
                description,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: t.colors.textSecondary,
                ),
              ),
              for (final group in groups) ...[
                SizedBox(height: t.space.xl),
                group,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A group: a small heading outside the card, rows inside, hairlines between.
class V2Group extends StatelessWidget {
  const V2Group({
    required this.title,
    required this.rows,
    this.footnote,
    super.key,
  });
  final String title;
  final List<Widget> rows;
  final String? footnote;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.only(left: t.space.xxs, bottom: t.space.xs),
          child: Text(
            title,
            style: theme.textTheme.labelLarge?.copyWith(
              color: t.colors.textSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        StarBridgeSurface(
          role: SurfaceRole.panel,
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < rows.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    indent: t.space.md,
                    endIndent: t.space.md,
                    color: theme.dividerColor,
                  ),
                rows[i],
              ],
            ],
          ),
        ),
        if (footnote case final note?)
          Padding(
            padding: EdgeInsets.only(left: t.space.xxs, top: t.space.xs),
            child: Text(
              note,
              style: theme.textTheme.bodySmall?.copyWith(
                color: t.colors.textSecondary,
              ),
            ),
          ),
      ],
    );
  }
}

/// The one row grammar: title + optional one-line hint left, control right.
class V2Row extends StatelessWidget {
  const V2Row({
    required this.title,
    this.hint,
    this.trailing,
    this.below,
    this.indent = false,
    super.key,
  });
  final String title;
  final String? hint;
  final Widget? trailing;

  /// Wide controls (cards, previews) go under the title, full width.
  final Widget? below;
  final bool indent;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        indent ? t.space.xl : t.space.md,
        12,
        t.space.md,
        12,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 32),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: theme.textTheme.bodyLarge),
                      if (hint case final h?) ...[
                        const SizedBox(height: 2),
                        Text(
                          h,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: t.colors.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (trailing case final w?) ...[SizedBox(width: t.space.lg), w],
              ],
            ),
          ),
          if (below case final b?) ...[SizedBox(height: t.space.sm), b],
        ],
      ),
    );
  }
}

Widget v2Switch(bool value) =>
    StarBridgeSwitch(label: 'switch', value: value, onChanged: v2Noop);

Widget v2Segments(List<String> labels, int selected) =>
    StarBridgeSegmentedControl<int>(
      segments: [
        for (var i = 0; i < labels.length; i++)
          StarBridgeSegment(value: i, label: labels[i]),
      ],
      value: selected,
      onChanged: v2Noop,
    );

/// Trailing value + chevron for rows that open a sub-page or dialog.
class V2Link extends StatelessWidget {
  const V2Link({this.value, super.key});
  final String? value;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (value case final v?)
          Text(
            v,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: t.colors.textSecondary),
          ),
        SizedBox(width: t.space.xs),
        Icon(Icons.chevron_right, size: 20, color: t.colors.textSecondary),
      ],
    );
  }
}

/// Trailing read-only value (a total, a count).
class V2Value extends StatelessWidget {
  const V2Value(this.value, {super.key});
  final String value;

  @override
  Widget build(BuildContext context) => Text(
    value,
    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
      fontWeight: FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
    ),
  );
}

/// The last row of a group: secondary settings fold away under "更多".
class V2More extends StatelessWidget {
  const V2More({required this.label, required this.count, super.key});
  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: t.space.md, vertical: 10),
      child: Row(
        children: [
          Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(color: t.colors.accent),
          ),
          SizedBox(width: t.space.xs),
          Text(
            '$count 项',
            style: theme.textTheme.bodySmall?.copyWith(
              color: t.colors.textSecondary,
            ),
          ),
          const Spacer(),
          Icon(Icons.expand_more, size: 20, color: t.colors.textSecondary),
        ],
      ),
    );
  }
}
