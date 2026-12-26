import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/localization/app_strings_zh_tw.dart';
import 'package:starbridge_flutter/app/localization/profile_wallpaper_strings.dart';

import 'zh_tw_glyph_rules.dart';
import 'zh_tw_runtime_copy.dart';
import 'zh_tw_source_copy.dart';

void main() {
  test('traditional copy and both locale routes use traditional glyphs', () {
    final errors = <String>[];
    final tw = AppStrings.resolve(const Locale('zh', 'TW'));
    final hant = AppStrings.resolve(
      const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
    );
    final unused = glyphExceptions.toSet();
    void check(String key, String value) {
      final hits = glyphHits(value);
      for (final item in glyphExceptions) {
        if (item.language != tw.locale.toLanguageTag() || item.key != key) {
          continue;
        }
        if (item.value != value || hits.isEmpty || item.reason.trim().isEmpty) {
          errors.add('失效例外 $key「$value」命中 $hits，登记值「${item.value}」');
        } else {
          unused.remove(item);
        }
        return;
      }
      if (hits.isNotEmpty) errors.add('$key「$value」命中 ${hits.join('、')}');
    }

    traditionalAppStrings.forEach(check);
    for (final entry in profileWallpaperCopy.entries) {
      check(entry.key, entry.value.$2);
    }
    for (final key in {
      ...traditionalAppStrings.keys,
      ...profileWallpaperCopy.keys,
    }) {
      final expected =
          profileWallpaperCopy[key]?.$2 ?? traditionalAppStrings[key]!;
      for (final strings in [tw, hant]) {
        final value = strings.text(key);
        if (value != expected) {
          errors.add(
            '${strings.locale} $key「$value」命中 ${glyphHits(value)}，预期「$expected」',
          );
        }
      }
    }
    for (final item in unused) {
      errors.add('未命中例外 $item');
    }
    expect(errors, isEmpty, reason: errors.join('\n'));
  });

  test('standalone traditional branches and multilingual resources', () {
    final errors = <String>[];
    final tw = AppStrings.resolve(const Locale('zh', 'TW'));
    final runtime = runtimeCopy(tw).toList();
    final sources = traditionalSourceCopy(
      visit: (path, name, data) {
        runtime.addAll(lookupCopy(tw, path, name, data));
      },
    );
    for (final (location, value) in [...runtime, ...sources]) {
      final hits = glyphHits(value);
      if (hits.isNotEmpty) errors.add('$location「$value」命中 ${hits.join('、')}');
    }
    for (final key in [
      'communityChatCopy:',
      'journey-pyro-all:',
      'key_bindings_names.dart:',
      'key_bindings_caps.dart:',
      'achievement_scm_names.dart:',
      'global_quiet_strings.dart:',
      'settings_entry_catalog.dart:',
      'onboarding_copy.dart:',
    ]) {
      expect(runtime.any((row) => row.$1.contains(key)), isTrue, reason: key);
    }
    for (final file in [
      'community_chat_copy.dart',
      'achievement_checklist_data.dart',
      'key_bindings_names.dart',
      'key_bindings_caps.dart',
      'achievement_scm_names.dart',
    ]) {
      expect(sources.any((row) => row.$1.contains(file)), isTrue, reason: file);
    }
    expect(errors, isEmpty, reason: errors.join('\n'));
  });

  test('scan only traditional fields, including escaped regressions', () {
    final rows = scanCopy('sample.dart', r"""
      // zhTw: '设置'
      final a = (zhCn: '设置', zhTw: "設\u7f6e", en: 'Settings');
      final b = isHant ? r'繁體' : '简体';
      final c = {'zh-TW':
        '\u8bbe置', 'zh-CN': '简体'};
      pick(context, '组织', r"組織", 'Group');
      final d = ['时间', '時間', 'Time'];
      final e = 'zh-TW';
      final f = '简体';
      final g = '${tw ? '選擇' : '选择'}';
      final h = !tw ? '设置' : fallback;
      final i = country != 'TW' ? '时间' : fallback;
      // traditional
      final j = enabled ? '组织' : fallback;
    """);
    expect(rows.map((row) => row.$2), ['設置', '繁體', '设置', '組織', '時間', '選擇']);
  });

  test('ambiguous glyphs need context', () {
    for (final text in [
      '皇后',
      '公里',
      '風采',
      '批准',
      '平台',
      '這台',
      '里程碑',
      '后里采台干只面范系准制松余云征志',
    ]) {
      expect(glyphHits(text), isEmpty, reason: text);
    }
    for (final text in [
      '空间站',
      '服务站',
      '之后',
      '以后',
      '里面',
      '这里',
      '采用',
      '准备',
      '恢复',
      '复制',
    ]) {
      expect(glyphHits(text), isNotEmpty, reason: text);
    }
  });
}
