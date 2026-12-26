import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:starbridge_flutter/app/legal/starbridge_third_party_licenses.dart';
import 'package:starbridge_flutter/app/legal/third_party_license_browser.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/localization/help_support_strings.dart';
import 'package:starbridge_flutter/app/preferences/app_preferences.dart';
import 'package:starbridge_flutter/design_system/brand/scm_brand_mark.dart';
import 'package:starbridge_flutter/features/settings/help_support_feedback_content.dart';
import 'package:starbridge_flutter/features/settings/v2/settings_layout.dart';
import 'package:starbridge_flutter/features/settings/settings_entry_dialog.dart';
import 'package:starbridge_flutter/design_system/style_registry.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/settings/help_support_settings_page.dart';
import 'package:starbridge_flutter/features/settings/settings_models.dart';
import 'package:starbridge_flutter/features/settings/settings_page.dart';
import 'package:starbridge_flutter/features/settings/help_support_port.dart';
import 'package:starbridge_flutter/features/settings/spiritual_support_button.dart';

import 'daily_support_test.dart' show FakeSupport;
import 'silent_update_ui_test.dart' show FakeUpdates;

import 'package:starbridge_flutter/features/settings/help_support_live_content.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

void _size(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _tap(WidgetTester tester, String key) async {
  final target = find.byKey(Key(key));
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  // User 11-10: "不展示这个按钮". The help page no longer shows daily support;
  // the button itself is still tested directly below.
  testWidgets('help page does not show the daily support button', (
    tester,
  ) async {
    final support = FakeSupport();
    addTearDown(support.changed.close);
    await tester.pumpWidget(
      _app(
        HelpSupportSettingsPage(port: _SupportFake(), dailySupport: support),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('help-spiritual-support')), findsNothing);
    expect(find.byKey(const Key('help-scm-team')), findsOneWidget);
    // Without the button nothing reads, claims or listens to daily support.
    expect((support.claims, support.reads), (0, 0));
    expect(support.changed.hasListener, isFalse);
  });
  testWidgets(
    'spiritual support never opens payment or claims an unissued trial',
    (tester) async {
      await tester.pumpWidget(_app(const SpiritualSupportButton()));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('help-spiritual-support')));
      await tester.pumpAndSettle();
      expect(find.text('我们已经收到你的精神赞助，谢谢你！'), findsOneWidget);
      expect(find.textContaining('当前尚未发放体验'), findsNothing);
      expect(find.text('无需付款，也不会打开支付页面。'), findsOneWidget);
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  for (final locale in [
    const Locale('zh', 'CN'),
    const Locale('zh', 'TW'),
    const Locale('en'),
  ]) {
    testWidgets('spiritual support opens and dismisses locally in $locale', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(const SpiritualSupportButton(), locale: locale),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('help-spiritual-support')));
      await tester.pumpAndSettle();
      final text = locale.languageCode == 'en'
          ? 'Your moral support means a lot. Thank you!'
          : locale.countryCode == 'TW'
          ? '我們已經收到你的精神贊助，謝謝你！'
          : '我们已经收到你的精神赞助，谢谢你！';
      expect(find.text(text), findsOneWidget);
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.takeException(), isNull);
    });
    testWidgets('full product release history remains readable in $locale', (
      tester,
    ) async {
      final catalog = jsonDecode(
        File('../release-notes/catalog.json').readAsStringSync(),
      ) as Map;
      final entry = (catalog['entries'] as List).firstWhere(
        (e) => e['version'] == '0.7.0',
      ) as Map;
      final port = _SupportFake()..historyEntries = [entry];
      await tester.pumpWidget(
        _app(
          SingleChildScrollView(
            child: HelpSupportReadCard(name: 'helpSupport.history', port: port),
          ),
          locale: locale,
        ),
      );
      await tester.pumpAndSettle();
      final title = locale.languageCode == 'en'
          ? 'Release history'
          : locale.countryCode == 'TW'
          ? '版本記錄'
          : '版本记录';
      expect(find.text(title), findsOneWidget);
      await tester.tap(find.text('v0.7.0 · ${entry['title']}'));
      await tester.pumpAndSettle();
      expect(find.text(entry['summary'] as String), findsOneWidget);
      final last = '• ${(entry['highlights'] as List).last}';
      await tester.ensureVisible(find.text(last));
      await tester.pumpAndSettle();
      expect(find.text(last), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  // TODO 51: a release with a catalog summary shows its 3-4 key points first;
  // releases without one (0.7.3 and earlier) look exactly as before.
  testWidgets(
    'release history shows the summary key points before the full list',
    (tester) async {
      final port = _SupportFake()
        ..historyEntries = [
          {
            'version': '0.7.4',
            'publishedOn': '2026-12-01',
            'title': '新版标题（测试版）',
            'summary': '一句话概述。',
            'highlights': ['完整第一条', '完整第二条'],
            'poster': {
              'headline': '新版标题（测试版）',
              'subline': '一句话概述。',
              'cards': [
                {'label': '个人页', 'text': '要点一'},
                {'label': '成就', 'text': '要点二'},
                {'label': '工具', 'text': '要点三'},
              ],
            },
          },
          {
            'version': '0.7.3',
            'publishedOn': '2026-11-21',
            'title': '旧版标题（测试版）',
            'summary': '旧版概述。',
            'highlights': ['旧版第一条'],
          },
        ];
      await tester.pumpWidget(
        _app(
          SingleChildScrollView(
            child: HelpSupportReadCard(name: 'helpSupport.history', port: port),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('v0.7.4 · 新版标题（测试版）'));
      await tester.pumpAndSettle();
      for (final line in ['【个人页】要点一', '【成就】要点二', '【工具】要点三']) {
        expect(find.text(line), findsOneWidget);
      }
      expect(
        tester.getTopLeft(find.text('【工具】要点三')).dy,
        lessThan(tester.getTopLeft(find.text('一句话概述。')).dy),
      );
      expect(find.text('• 完整第二条'), findsOneWidget);
      await tester.tap(find.text('v0.7.3 · 旧版标题（测试版）'));
      await tester.pumpAndSettle();
      expect(find.text('旧版概述。'), findsOneWidget);
      expect(find.textContaining('【'), findsNWidgets(3));
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('SCM affiliation opens website only on click', (tester) async {
    final port = _SupportFake();
    await tester.pumpWidget(_app(HelpSupportSettingsPage(port: port)));
    await tester.pumpAndSettle();
    expect(find.textContaining('旗下应用'), findsNothing);
    final logoAssets = tester
        .widgetList<Image>(
          find.descendant(
            of: find.byKey(const Key('help-scm-team')),
            matching: find.byType(Image),
          ),
        )
        .map((image) => (image.image as AssetImage).assetName);
    expect(
      logoAssets,
      containsAll([
        'assets/brand/scm_mark.png',
        'assets/brand/scm_wordmark.png',
      ]),
    );
    expect(port.names, isEmpty);
    await tester.tap(find.byKey(const Key('help-scm-team')));
    await tester.pumpAndSettle();
    expect(port.names, ['helpSupport.openScm']);
    expect(tester.takeException(), isNull);
  });
  for (final count in <Object?>[null, 0, 42, -1, 'invalid']) {
    testWidgets('registered accounts distinguish unknown and zero: $count', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          SingleChildScrollView(
            child: HelpSupportReadCard(
              name: 'helpSupport.stats',
              port: _SupportFake()..accountCount = count,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('星桥注册账号数'), findsOneWidget);
      expect(find.text('社区组织数量'), findsOneWidget);
      expect(find.text('仅统计星桥注册账号，暂不包含 SCM 账号。'), findsOneWidget);
      if (count is int && count >= 0) {
        expect(find.text('$count'), findsOneWidget);
        expect(find.text('暂不可用'), findsNothing);
      } else {
        expect(find.text('暂不可用'), findsOneWidget);
        expect(find.text('0'), findsNothing);
      }
      expect(tester.takeException(), isNull);
    });
  }
  // User 11-07: "现在星桥注册账户数改成用户数，统计有多少SCM登录账号". The
  // label changes only with a real SCM user count, so it never names a
  // number the service did not send.
  for (final users in <Object?>[7, 0, null, -1, 'invalid']) {
    testWidgets('SCM user count replaces registered accounts: $users', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          SingleChildScrollView(
            child: HelpSupportReadCard(
              name: 'helpSupport.stats',
              port: _SupportFake()
                ..accountCount = 42
                ..scmUserCount = users,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final shown = users is int && users >= 0;
      expect(find.text('用户数'), shown ? findsOneWidget : findsNothing);
      expect(find.text('星桥注册账号数'), shown ? findsNothing : findsOneWidget);
      expect(
        find.text('统计用 SCM 账号登录过星桥的用户。'),
        shown ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('仅统计星桥注册账号，暂不包含 SCM 账号。'),
        shown ? findsNothing : findsOneWidget,
      );
      expect(find.text(shown ? '$users' : '42'), findsOneWidget);
      expect(find.text(shown ? '42' : '7'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
  for (final (locale, label) in [
    (const Locale('zh', 'TW'), '使用者數'),
    (const Locale('en', 'US'), 'Users'),
  ]) {
    testWidgets('SCM user count fits a narrow window in $locale', (
      tester,
    ) async {
      _size(tester, const Size(390, 760));
      await tester.pumpWidget(
        _app(
          SingleChildScrollView(
            child: HelpSupportReadCard(
              name: 'helpSupport.stats',
              port: _SupportFake()..scmUserCount = 7,
            ),
          ),
          locale: locale,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(label), findsOneWidget);
      expect(find.text('7'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  for (final locale in [
    const Locale('zh', 'CN'),
    const Locale('zh', 'TW'),
    const Locale('en', 'US'),
  ]) {
    for (final mode in [AppearanceMode.light, AppearanceMode.dark]) {
      testWidgets('support live cards fit narrow layout $locale $mode', (
        tester,
      ) async {
        _size(tester, const Size(390, 760));
        await tester.pumpWidget(
          _app(
            HelpSupportSettingsPage(port: _SupportFake()),
            locale: locale,
            mode: mode,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('0.1.0+1'), findsOneWidget);
        await _tap(tester, 'help-history');
        final recoveryAdvice = switch (locale.countryCode) {
          'CN' => '更新安装中途中断时，请直接用完整安装包安装最新版，不要装回旧版本。',
          'TW' => '更新安裝中途中斷時，請直接用完整安裝包安裝最新版，不要裝回舊版本。',
          _ => 'If an update installation is interrupted, use the full installer to install the latest version. Do not reinstall an older version.',
        };
        expect(find.textContaining(recoveryAdvice), findsOneWidget);
        final retirementAdvice = switch (locale.countryCode) {
          'CN' => '并保留其中的文件，让后续更新可以继续准备。',
          'TW' => '並保留其中的檔案，讓後續更新可以繼續準備。',
          _ => 'keeping their files so the next update can proceed.',
        };
        expect(find.textContaining(retirementAdvice), findsOneWidget);
        await _tap(tester, 'help-dialog-close');
        await _tap(tester, 'help-write-feedback');
        final expectedScope = switch (locale.countryCode) {
          'CN' => '提出建议或功能需求时',
          'TW' => '提出建議或功能需求時',
          _ => 'suggestion or feature request',
        };
        expect(find.textContaining(expectedScope), findsOneWidget);
        final identity = switch (locale.countryCode) {
          'CN' => '未登录也可发送反馈。登录后发送时会附带 SCM 身份，便于处理；不附带日志。',
          'TW' => '未登入也可傳送意見。登入後傳送時會附帶 SCM 身分，便於處理；不附帶日誌。',
          _ => 'You can send feedback without signing in. When signed in, your SCM identity is included to help handle your feedback. Logs are not attached.',
        };
        expect(find.textContaining(identity), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }
  testWidgets(
    'reads real states and product history without showing invented stats',
    (tester) async {
      final port = _SupportFake();
      await tester.pumpWidget(
        _app(
          SingleChildScrollView(
            child: Column(
              children: [
                HelpSupportReadCard(
                  name: 'applicationUpdates.check',
                  port: port,
                ),
                HelpSupportReadCard(name: 'helpSupport.history', port: port),
                HelpSupportReadCard(name: 'helpSupport.stats', port: port),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('在线更新来源'), findsOneWidget);
      expect(find.text('版本记录'), findsOneWidget);
      expect(find.textContaining('旧版客户端'), findsNothing);
      expect(find.textContaining('WPF'), findsNothing);
      expect(find.textContaining('v0.6.6'), findsOneWidget);
      expect(find.text('社区组织数量'), findsOneWidget);
      expect(find.text('舰队数量'), findsNothing);
      expect(find.text('3'), findsOneWidget);
      expect(find.text('累计游戏时长'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'feedback is explicit, single flight, and retains text after an uncertain send',
    (tester) async {
      final port = _SupportFake();
      final contact = TextEditingController(),
          message = TextEditingController();
      addTearDown(contact.dispose);
      addTearDown(message.dispose);
      await tester.pumpWidget(
        _app(
          SingleChildScrollView(
            child: HelpSupportFeedbackForm(
              port: port,
              contact: contact,
              message: message,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(port.sends, 0);
      await tester.enterText(
        find.byKey(const Key('help-feedback-message')),
        'Synthetic feedback',
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('help-feedback-send')));
      await tester.tap(find.byKey(const Key('help-feedback-send')));
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('help-feedback-send')))
            .onPressed,
        isNull,
      );
      expect(port.sends, 1);
      port.pending.completeError(StateError('synthetic failure'));
      await tester.pumpAndSettle();
      expect(message.text, 'Synthetic feedback');
      expect(find.textContaining('内容已保留'), findsOneWidget);
      expect(find.text('反馈已发送，谢谢。'), findsNothing);
      await tester.pump(const Duration(seconds: 30));
      expect(message.text, 'Synthetic feedback');
      expect(port.sends, 1);
    },
  );
  for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
    testWidgets(
      'Windows help groups align and feedback fits the first screen $mode',
      (tester) async {
        _size(tester, const Size(1280, 800));
        final updates = FakeUpdates();
        await tester.pumpWidget(
          _app(HelpSupportSettingsPage(automaticUpdates: updates), mode: mode),
        );
        await tester.pumpAndSettle();
        final groups = find.byType(SettingsGroup);
        expect(tester.widgetList<SettingsGroup>(groups).map((g) => g.title), [
          '反馈与建议',
          '更新与版本',
          '游戏日志识别',
          '说明与声明',
        ]);
        final first = tester.getRect(groups.first);
        expect(first.top, greaterThan(0));
        expect(first.bottom, lessThanOrEqualTo(800));
        expect(first.width, settingsContentMaxWidth);
        for (var i = 1; i < 4; i++) {
          final rect = tester.getRect(groups.at(i));
          expect(rect.left, first.left);
          expect(
            rect.top,
            greaterThan(tester.getRect(groups.at(i - 1)).bottom),
          );
        }
        expect(
          tester.widget<ScmBrandMark>(find.byType(ScmBrandMark)).framed,
          isFalse,
        );
        await _tap(tester, 'automatic-update-setting');
        expect(updates.enabled, isFalse);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }

  testWidgets('a working update service shows no warning or unavailable hint', (
    tester,
  ) async {
    final updates = FakeUpdates();
    var checks = 0;
    await tester.pumpWidget(
      _app(
        SettingsEntryOverrides(
          openers: {'application-updates': (_) async => checks++},
          child: HelpSupportSettingsPage(
            port: _SupportFake(),
            automaticUpdates: updates,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final strings = helpSupportZhCn;
    expect(find.text('无法读取或保存自动更新设置，请重试。'), findsNothing);
    expect(find.text(strings['help.version.checkUnavailable']!), findsNothing);
    expect(find.text('重试'), findsNothing);
    await _tap(tester, 'help-check-updates');
    expect(checks, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the log dialog expands all ten categories', (tester) async {
    await tester.pumpWidget(_app(const HelpSupportSettingsPage()));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('help-log-category-0')), findsNothing);
    await _tap(tester, 'help-log-catalog');
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.byKey(const Key('help-log-category-10')), findsNothing);
    const topics = [
      'session',
      'identity',
      'server',
      'ship',
      'location',
      'health',
      'contracts',
      'achievements',
      'records',
      'confidence',
    ];
    for (var index = 0; index < topics.length; index++) {
      final body = helpSupportZhCn['help.log.${topics[index]}.body']!;
      expect(find.text(body), findsNothing);
      await _tap(tester, 'help-log-category-$index');
      expect(find.text(body), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('notices open independently and keep the license opener', (
    tester,
  ) async {
    var opens = 0;
    await tester.pumpWidget(
      _app(
        SettingsEntryOverrides(
          openers: {
            'client-license': (_) async {
              opens++;
            },
          },
          child: const HelpSupportSettingsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _tap(tester, 'help-privacy');
    for (var index = 0; index < 5; index++) {
      expect(find.byKey(Key('help-legal-section-$index')), findsOneWidget);
    }
    expect(find.text('非官方说明'), findsOneWidget);
    await _tap(tester, 'help-dialog-close');
    await _tap(tester, 'help-open-fankit');
    expect(find.byKey(const Key('help-cig-fankit-notice')), findsOneWidget);
    await _tap(tester, 'help-dialog-close');
    await _tap(tester, 'help-distribution');
    expect(find.textContaining('THIRD-PARTY-NOTICES.md'), findsOneWidget);
    await _tap(tester, 'client-license-open');
    expect(opens, 1);
  });

  testWidgets('history and stats read only on demand and can reload', (
    tester,
  ) async {
    final port = _SupportFake();
    await tester.pumpWidget(_app(HelpSupportSettingsPage(port: port)));
    await tester.pumpAndSettle();
    expect(port.reads, ['applicationUpdates.check']);
    for (final (entry, name, text) in [
      ('help-history', 'helpSupport.history', 'v0.6.6 · Synthetic release'),
      ('help-stats', 'helpSupport.stats', '社区组织数量'),
    ]) {
      await _tap(tester, entry);
      expect(find.text(text), findsOneWidget);
      await _tap(tester, 'help-read-reload-$name');
      expect(port.reads.where((r) => r == name), hasLength(2));
      await _tap(tester, 'help-dialog-close');
    }
  });

  testWidgets('says how the in-game menu takes focus', (tester) async {
    _size(tester, const Size(1280, 900));

    await tester.pumpWidget(_app(const HelpSupportSettingsPage()));
    await tester.pumpAndSettle();
    await _tap(tester, 'help-privacy');
    final section = find.text('游戏安全与信息准确性');
    await tester.ensureVisible(section);
    await tester.tap(section);
    await tester.pumpAndSettle();

    expect(find.textContaining('是否符合 RSI 条款由 CIG 判断'), findsOneWidget);
    for (final strings in [helpSupportZhCn, helpSupportZhTw, helpSupportEnUs]) {
      final body = strings['help.legal.safety.body']!;
      expect(body, contains('Alt+M'));
      expect(body, contains('AttachThreadInput'));
    }
    expect(helpSupportZhCn['help.legal.safety.body'], contains('程序路径'));
    expect(helpSupportZhTw['help.legal.safety.body'], contains('程式路徑'));
    expect(helpSupportEnUs['help.legal.safety.body'], contains('program path'));
  });

  testWidgets(
    'opens bundled dependency and font licenses without a network action',
    (tester) async {
      // This isolated page bypasses bootstrap; mirror its license registration.
      LicenseRegistry.reset();
      StarBridgeThirdPartyLicenses.registerAtStartup();
      addTearDown(LicenseRegistry.reset);
      _size(tester, const Size(1280, 900));

      await tester.pumpWidget(_app(const HelpSupportSettingsPage()));
      await tester.pumpAndSettle();
      await _tap(tester, 'help-open-third-party-licenses');

      expect(find.byType(ThirdPartyLicenseBrowser), findsOneWidget);
      expect(find.text('Source Sans 3'), findsWidgets);
    },
  );

  testWidgets('does not present an unconnected update action as working', (
    tester,
  ) async {
    _size(tester, const Size(1280, 900));

    await tester.pumpWidget(_app(const HelpSupportSettingsPage()));
    await tester.pumpAndSettle();

    final button = tester.widget<OutlinedButton>(
      find.byKey(const Key('help-check-updates')),
    );
    expect(button.onPressed, isNull);
    expect(
      find.text(helpSupportZhCn['help.version.checkUnavailable']!),
      findsOneWidget,
    );
  });

  // User 11-22: one QQ group only (the SCM team group) plus email; the old
  // StarBridge group must stay hidden.
  testWidgets(
    'feedback lists the SCM team QQ group and the email, each copyable',
    (tester) async {
      final copied = <String?>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copied.add(
                (call.arguments as Map<Object?, Object?>)['text'] as String?,
              );
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

      await tester.pumpWidget(_app(const HelpSupportSettingsPage()));
      await tester.pumpAndSettle();
      expect(find.text('SCM 星海舰桥反馈群'), findsNothing);
      expect(find.byKey(const Key('help-copy-feedback-group')), findsNothing);
      expect(find.text('SCM 团队 QQ 反馈群'), findsOneWidget);
      expect(find.textContaining('也可以加群反馈'), findsOneWidget);
      expect(find.text('scstarbridge.app@gmail.com'), findsOneWidget);
      for (final (key, value, notice) in [
        (
          'help-copy-feedback-team-group',
          HelpSupportFeedbackContent.contacts.first.value,
          'SCM 团队群号已复制。',
        ),
        ('help-copy-feedback-email', 'scstarbridge.app@gmail.com', '邮箱地址已复制。'),
      ]) {
        expect(find.text(value), findsOneWidget);
        final button = find.byKey(Key(key));
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pump();
        expect(copied.last, value);
        expect(find.text(notice), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    },
  );

  // User 11-16: StarBridge icon opens our website, GitHub icon our repository.
  testWidgets('StarBridge and GitHub icons open their pages only on click', (
    tester,
  ) async {
    final port = _SupportFake();
    await tester.pumpWidget(_app(HelpSupportSettingsPage(port: port)));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('GitHub'), findsOneWidget);
    expect(port.names, isEmpty);
    await tester.tap(find.byKey(const Key('help-starbridge-website')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('help-github')));
    await tester.pumpAndSettle();
    expect(port.names, ['helpSupport.openWebsite', 'helpSupport.openGitHub']);
    expect(find.textContaining('未能打开浏览器'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final (key, host) in [
    ('help-starbridge-website', 'scstarbridge.com'),
    ('help-github', 'github.com/Domino-L/StarBridge-OpenCore'),
  ]) {
    testWidgets('$key tells where to go when the browser does not open', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(HelpSupportSettingsPage(port: _SupportFake()..fail = true)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(Key(key)));
      await tester.pump();
      expect(find.text('未能打开浏览器，可手动访问 $host。'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('uses compact settings rows without overflowing', (tester) async {
    _size(tester, const Size(720, 760));

    await tester.pumpWidget(_app(const HelpSupportSettingsPage()));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('help-write-feedback')), findsOneWidget);
  });

  testWidgets('opens from the production settings navigation', (tester) async {
    _size(tester, const Size(1280, 900));

    await tester.pumpWidget(
      _app(
        SettingsPage(
          initialSection: SettingsSection.generalData,
          accountAndIdentityBuilder: (_) => const Text('account'),
          generalDataBuilder: (_) => const Text('general'),
          syncPrivacyBuilder: (_) => const Text('privacy'),
          notificationsBuilder: (_) => const Text('notifications'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('settings-section-aboutLegal')));
    await tester.pumpAndSettle();

    expect(find.text('帮助与支持'), findsWidgets);
    expect(find.byKey(const Key('settings-help-support-page')), findsOneWidget);
  });

  test('help copy exists in every supported locale', () {
    for (final copy in [helpSupportZhTw, helpSupportEnUs]) {
      expect(copy.keys.toSet(), helpSupportZhCn.keys.toSet());
    }
    for (final copy in [helpSupportZhTw, helpSupportZhCn]) {
      expect(copy.values.join(), isNot(matches(RegExp('飞船|飛船|星桥使用概况|星橋使用概況'))));
    }
    expect(helpSupportZhCn['help.log.ship.title'], '舰船识别与状态保留');
    expect(helpSupportZhCn['help.log.confidence.title'], '识别结果有多可靠');
    expect(helpSupportZhTw['help.log.confidence.title'], '辨識結果有多可靠');
    expect(
      helpSupportEnUs['help.log.confidence.title'],
      'How reliable recognition is',
    );
    expect(helpSupportZhCn['help.version.stats'], '星海舰桥使用概况');
    expect(helpSupportZhTw['help.version.stats'], '星海艦橋使用概況');
    expect(helpSupportEnUs['help.version.stats'], 'StarBridge usage overview');
    for (final locale in AppStrings.supportedLocales) {
      final strings = AppStrings.resolve(locale);
      for (final key in helpSupportZhCn.keys) {
        expect(
          strings.text(key),
          isNot(key),
          reason: '$locale is missing $key',
        );
      }
    }
  });
}

class _SupportFake implements HelpSupportPort {
  final names = <String>[];
  bool fail = false;
  final reads = <String>[];
  List<dynamic>? historyEntries;
  Object? accountCount;
  Object? scmUserCount;
  int sends = 0;
  final pending = Completer<void>();
  @override
  Future<void> send(String contact, String message) {
    sends++;
    return pending.future;
  }

  @override
  Future<Map<String, dynamic>> read(String name) async {
    if (name.startsWith('helpSupport.open')) {
      names.add(name);
      if (fail) throw StateError('Support unavailable');
      return {'schemaVersion': 1, 'opened': true};
    }
    reads.add(name);
    return switch (name) {
      'applicationUpdates.check' => {
        'schemaVersion': 1,
        'state': 'channel-unconfigured',
        'currentVersion': '0.1.0+1',
        'availableVersion': null,
        'notes': null,
      },
      'helpSupport.history' => {
        'schemaVersion': 1,
        'edition': 'starbridge',
        'entries':
            historyEntries ??
            [
              {
                'version': '0.6.6',
                'publishedOn': '2026-08-18',
                'title': 'Synthetic release',
                'summary': 'Summary',
                'highlights': ['One change'],
              },
            ],
      },
      _ => {
        'schemaVersion': 1,
        if (accountCount != null) 'registeredAccountCount': accountCount,
        if (scmUserCount != null) 'scmUserCount': scmUserCount,
        'downloadCount': 5,
        'onlineUserCount': 2,
        'fleetCount': 3,
        'overlayUsageSeconds': 3600,
        'updatedAt': '2026-09-15T12:00:00Z',
      },
    };
  }
}

Widget _app(
  Widget home, {
  Locale locale = const Locale('zh', 'CN'),
  AppearanceMode mode = AppearanceMode.dark,
}) {
  final tokens = StyleRegistry()
      .resolve(AppPreferences.defaults.designStyleId, mode)
      .tokens;
  return MaterialApp(
    locale: locale,
    supportedLocales: AppStrings.runtimeSupportedLocales(),
    localizationsDelegates: const [
      AppStringsDelegate(),
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    theme: buildStarBridgeTheme(tokens, locale),
    home: Scaffold(body: home),
  );
}
