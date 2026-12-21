import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/localization/app_strings_en.dart';
import 'package:starbridge_flutter/app/localization/app_strings_zh_cn.dart';
import 'package:starbridge_flutter/app/localization/app_strings_zh_tw.dart';

void main() {
  test('login handoff failures resolve in every supported language', () {
    for (final catalog in [
      simplifiedAppStrings,
      traditionalAppStrings,
      englishAppStrings,
    ]) {
      for (final key in [
        'account.error.onlineSetupFailed',
        'account.error.loginContextChanged',
      ]) {
        expect(catalog[key], isNotNull, reason: key);
        expect(catalog[key], isNotEmpty, reason: key);
      }
    }
  });
  test('identity-link conflict and new-challenge retry are localized in every supported language', () {
    for (final locale in AppStrings.supportedLocales) {
      final strings = AppStrings.resolve(locale);
      for (final key in [
        'account.error.compatibilityConflict',
        'account.error.compatibilityProofRejected',
      ]) {
        expect(strings.text(key), isNot(key));
        expect(strings.text(key), isNotEmpty);
      }
    }
    expect(
      AppStrings.resolve(const Locale('zh', 'CN'))
          .text('account.error.compatibilityConflict'),
      contains('请使用原已关联账号登录'),
    );
    expect(
      AppStrings.resolve(const Locale('en', 'US'))
          .text('account.error.compatibilityConflict'),
      contains('originally linked account'),
    );
    expect(
      AppStrings.resolve(const Locale('zh', 'TW'))
          .text('account.error.compatibilityProofRejected'),
      contains('重新發起'),
    );
  });

  for (final scenario in [
    (const Locale('zh', 'CN'), simplifiedAppStrings),
    (const Locale('zh', 'TW'), traditionalAppStrings),
    (
      const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
      traditionalAppStrings,
    ),
    (const Locale('en', 'US'), englishAppStrings),
    (const Locale('en', 'GB'), englishAppStrings),
    (const Locale('fr', 'FR'), simplifiedAppStrings),
  ]) {
    test('complete catalog resolution for ${scenario.$1}', () {
      final strings = AppStrings.resolve(scenario.$1);
      expect(strings.locale, scenario.$1);
      for (final entry in scenario.$2.entries) {
        expect(strings.text(entry.key), entry.value, reason: entry.key);
      }
      expect(strings.text('missing.test.key'), 'missing.test.key');
    });
  }
  // 12-05：繁体漏了 D623 的两个新键，界面直接显示键名。三种语言的键必须一致。
  test('every catalog has the same keys', () {
    final cn = simplifiedAppStrings.keys.toSet();
    final tw = traditionalAppStrings.keys.toSet();
    // 只有英文需要的语法形式（"X and one other"），代码只在英文下读取。
    const englishOnly = {'contractCollaboration.namedPair'};
    final en = englishAppStrings.keys.toSet().difference(englishOnly);
    expect(cn.difference(tw), isEmpty, reason: '简体有、繁体没有');
    expect(tw.difference(cn), isEmpty, reason: '繁体有、简体没有');
    expect(cn.difference(en), isEmpty, reason: '简体有、英文没有');
    expect(en.difference(cn), isEmpty, reason: '英文有、简体没有');
  });
  for (final locale in AppStrings.probeLocales) {
    test('pseudo locale $locale transforms every English entry', () {
      final strings = AppStrings.resolve(locale);
      for (final entry in englishAppStrings.entries) {
        expect(strings.text(entry.key), '⟦ ${entry.value} · ${entry.value} ⟧');
      }
    });
  }
  test('production language list remains the accepted three locales', () {
    expect(AppStrings.supportedLocales, const [
      Locale('zh', 'CN'),
      Locale('zh', 'TW'),
      Locale('en', 'US'),
    ]);
    expect(
      AppStrings.resolve(const Locale('zh', 'CN')).text('app.name'),
      'SCM 星海舰桥',
    );
  });
}
