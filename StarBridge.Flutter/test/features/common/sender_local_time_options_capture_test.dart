// D967 "显示在哪里": every sender's messages carry their local offset (not
// only 天色 owners). Two placements for the board, drawn with the real chat
// bubble, the real Tooltip and the app tokens:
//   甲 — only on hover: the time of anyone's message shows "对方当地 09:38（上午）"
//        when the sender's clock differs from yours; nothing else changes.
//   乙 — 甲, plus one quiet line under the name in a private chat header:
//        "当地 09:40 · 上午" (live, only when it differs).
// 天色 just paints the same fact. PNGs only with STARBRIDGE_TEST_VISUAL_DIR.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/icons/icon_semantic.dart';
import 'package:starbridge_flutter/design_system/icons/starbridge_icon.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/common/chat_bubble_sky.dart';
import 'package:starbridge_flutter/features/direct_messages/chat_message_bubble.dart';
import 'package:starbridge_flutter/features/settings/v2/settings_layout.dart';

import '../friends/social_layout_test.dart' show app, loadFonts;

final _dir = Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'] ?? '';

const _reader = Duration(hours: 8);
const _north = Duration(hours: -6);
final _t0 = DateTime.utc(2026, 12, 13, 15, 38);

const _segName = {
  SkySegment.dawn: '清晨',
  SkySegment.morning: '上午',
  SkySegment.noon: '正午',
  SkySegment.afternoon: '午后',
  SkySegment.dusk: '黄昏',
  SkySegment.evening: '入夜',
  SkySegment.night: '深夜',
};

String _hhmm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

String _there(DateTime utc, Duration offset) {
  final c = skySenderClock(utc, offset);
  return '${_hhmm(c)}（${_segName[skySegmentAt(c)]}）';
}

Widget _bubble(
  BuildContext context,
  DateTime utc,
  Duration offset,
  bool incoming,
  String text, {
  GlobalKey<TooltipState>? tip,
  bool sky = false,
  int mark = 0,
  bool hover = true,
}) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  final muted = context.tokens.colors.textSecondary;
  final mono = TextStyle(
    fontSize: 11,
    fontFamily: context.tokens.typography.monoFamily,
    color: muted,
  );
  final clock = Text(_hhmm(skySenderClock(utc, _reader)), style: mono);
  final hours = (offset - _reader).inHours;
  // D978 marks beside the time, only when the sender's clock differs.
  final Widget? badge = !incoming || offset == _reader
      ? null
      : switch (mark) {
          1 => StarBridgeIcon(
            StarBridgeIconSemantic.localTime,
            size: 12,
            color: muted,
          ),
          2 => Icon(Icons.schedule, size: 12, color: muted),
          3 => Text('${hours > 0 ? '+' : '−'}${hours.abs()}h', style: mono),
          4 => Text(
            '${hours > 0 ? '快' : '慢'} ${hours.abs()} 小时',
            style: mono.copyWith(fontFamily: null),
          ),
          _ => null,
        };
  final time = badge == null
      ? clock
      : Row(
          mainAxisSize: MainAxisSize.min,
          children: [clock, const SizedBox(width: 4), badge],
        );
  return Padding(
    padding: const EdgeInsets.only(top: 10),
    child: ChatMessageBubble(
      incoming: incoming,
      sender: incoming ? '北境' : '我',
      time: _hhmm(skySenderClock(utc, _reader)),
      sentAt: utc,
      skin: sky
          ? skyBubbleSkin(
              dark: dark,
              sentAt: utc,
              offset: offset,
              incoming: incoming,
              timeColor: context.tokens.colors.textSecondary,
            )
          : null,
      timeLabel: hover && incoming && offset != _reader
          ? Tooltip(
              key: tip,
              message: '对方当地 ${_there(utc, offset)}',
              child: time,
            )
          : null,
      child: Text(text),
    ),
  );
}

/// 乙: the private chat header, one quiet line under the name.
Widget _header(BuildContext context, bool withLocal) {
  final t = context.tokens;
  return Container(
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: t.surfaces.panel.border)),
    ),
    child: Row(
      children: [
        Container(
          width: 32,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: t.surfaces.panel.fill,
            borderRadius: BorderRadius.circular(6),
          ),
          child: const Text('北'),
        ),
        const SizedBox(width: 10),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('北境', style: Theme.of(context).textTheme.titleSmall),
            if (withLocal)
              Text(
                '当地 ${_hhmm(skySenderClock(_t0.add(const Duration(minutes: 2)), _north))} · 上午',
                style: TextStyle(fontSize: 12, color: t.colors.textSecondary),
              ),
          ],
        ),
      ],
    ),
  );
}

Future<void> _shoot(WidgetTester tester, GlobalKey key, String name) async {
  expect(tester.takeException(), isNull, reason: name);
  if (_dir.isEmpty) return;
  await tester.runAsync(() async {
    final image =
        await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary)
            .toImage(pixelRatio: 2);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('$_dir/$name');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(data!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

Future<void> _page(
  WidgetTester tester,
  String name,
  AppearanceMode mode,
  String title,
  bool header,
  bool sky, {
  int mark = 0,
  bool hover = true,
}) async {
  await loadFonts();
  debugDisableShadows = false;
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(720, 470);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final key = GlobalKey();
  final tip = GlobalKey<TooltipState>();
  // The hover tooltip draws in the app overlay, so capture the whole app.
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: app(
        Builder(
          builder: (context) => ColoredBox(
            color: Theme.of(context).scaffoldBackgroundColor,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 14, 18, 6),
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ),
                _header(context, header),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _bubble(
                        context,
                        _t0,
                        _north,
                        true,
                        '早！刚起来，今天下午有空一起跑货吗？',
                        tip: tip,
                        sky: sky,
                        mark: mark,
                        hover: hover,
                      ),
                      _bubble(
                        context,
                        _t0.add(const Duration(minutes: 1)),
                        _reader,
                        false,
                        '我这边快半夜了，明晚可以。',
                        sky: sky,
                        mark: mark,
                        hover: hover,
                      ),
                      _bubble(
                        context,
                        _t0.add(const Duration(minutes: 2)),
                        _north,
                        true,
                        '好，那我先把船修好。',
                        sky: sky,
                        mark: mark,
                        hover: hover,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        mode,
      ),
    ),
  );
  await tester.pumpAndSettle();
  tip.currentState?.ensureTooltipVisible();
  await tester.pumpAndSettle();
  await _shoot(tester, key, name);
  debugDisableShadows = true;
}

/// The proposed privacy switch in its place: Settings → 隐私 → 联系与发现, last row.
Widget _privacy(BuildContext context) {
  final t = AppStrings.of(context);
  String v(String key) => t.text('settings.v2.$key');
  SettingsRow row(String title, String hint, bool on, {bool enabled = true}) =>
      SettingsRow(
        title: title,
        hint: hint,
        enabled: enabled,
        trailing: StarBridgeSwitch(
          label: title,
          value: on,
          onChanged: enabled ? (_) {} : null,
        ),
      );
  return SettingsGroup(
    title: v('privacy.contact'),
    rows: [
      row(
        v('privacy-friend-requests.title'),
        v('privacy-friend-requests.hint'),
        true,
      ),
      row(
        v('privacy-direct-messages.title'),
        v('privacy-direct-messages.hint'),
        true,
      ),
      row(
        v('privacy-recently-played.title'),
        v('privacy-recently-played.hint'),
        true,
      ),
      row(
        v('privacy.leaderboard'),
        v('privacy.leaderboardUnavailable'),
        false,
        enabled: false,
      ),
      row(
        t.text('profile.collab.autoZone'),
        t.text('profile.collab.autoZoneHint'),
        true,
      ),
    ],
  );
}

Future<void> _settings(WidgetTester tester, AppearanceMode mode) async {
  await loadFonts();
  debugDisableShadows = false;
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(720, 460);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final key = GlobalKey();
  await tester.pumpWidget(
    app(
      RepaintBoundary(
        key: key,
        child: Builder(
          builder: (context) => ColoredBox(
            color: Theme.of(context).scaffoldBackgroundColor,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '设置 · 隐私（新增最后一行）',
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                  const SizedBox(height: 10),
                  _privacy(context),
                ],
              ),
            ),
          ),
        ),
      ),
      mode,
    ),
  );
  await tester.pumpAndSettle();
  await _shoot(tester, key, 'where-privacy-${mode.name}.png');
  debugDisableShadows = true;
}

void main() {
  for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
    final m = mode.name;
    final zh = mode == AppearanceMode.dark ? '深色' : '浅色';
    testWidgets(
      '甲 $m',
      (tester) => _page(
        tester,
        'where-a-$m.png',
        mode,
        '甲 · 只在悬停时间时显示对方当地时间（所有气泡）· $zh',
        false,
        false,
      ),
    );
    testWidgets(
      '乙 $m',
      (tester) => _page(
        tester,
        'where-b-$m.png',
        mode,
        '乙 · 甲 + 私聊标题下一行"当地时间" · $zh',
        true,
        false,
      ),
    );
    testWidgets(
      '天色 $m',
      (tester) => _page(
        tester,
        'where-sky-$m.png',
        mode,
        '装备天色时：同一件事画成天色（提示同甲）· $zh',
        false,
        true,
      ),
    );
    testWidgets('隐私开关 $m', (tester) => _settings(tester, mode));
    testWidgets(
      '改动前 $m',
      (tester) => _page(
        tester,
        'before-$m.png',
        mode,
        '改动前 · 普通气泡没有标记、没有悬停提示 · $zh',
        false,
        false,
        hover: false,
      ),
    );
    testWidgets(
      '改动后 $m',
      (tester) => _page(
        tester,
        'after-$m.png',
        mode,
        '改动后 · 对方时区不同：时间旁小地球，悬停看对方当地时间 · $zh',
        false,
        false,
        mark: 1,
      ),
    );
    for (final (i, label) in const [
      (1, '地球'),
      (2, '时钟'),
      (3, '时差'),
      (4, '时差中文'),
    ]) {
      testWidgets(
        '标记$i $m',
        (tester) => _page(
          tester,
          'mark-$i-$m.png',
          mode,
          'D978 甲 · 时间旁标记：$label（悬停看对方当地时间）· $zh',
          false,
          false,
          mark: i,
        ),
      );
    }
  }
}
