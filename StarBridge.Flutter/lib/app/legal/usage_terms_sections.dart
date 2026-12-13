import 'package:flutter/material.dart';

import '../localization/help_support_strings.dart';
import '../runtime/test_build_notice_copy.dart';
import 'cig_fankit_notice.dart';
import '../../design_system/interaction/starbridge_text_context_menu.dart';

/// The terms and notices themselves, shown once to accept and any time to read.
/// [license] is the caller's view of the full client license.
class UsageTermsSections extends StatelessWidget {
  const UsageTermsSections({required this.license, super.key});
  final Widget license;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context);
    final notice = rsiToolNoticeCopy(locale);
    String t(String cn, String tw, String en) => locale.languageCode == 'en'
        ? en
        : locale.scriptCode == 'Hant' ||
              const {'TW', 'HK', 'MO'}.contains(locale.countryCode)
        ? tw
        : cn;
    Widget heading(String cn, String tw, String en) => Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 8),
      child: Semantics(
        header: true,
        child: Text(
          t(cn, tw, en),
          style: Theme.of(context).textTheme.titleMedium,
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        heading('使用风险与非官方声明', '使用風險與非官方聲明', 'Risks and unofficial status'),
        Text(testBuildNoticeBody(locale)),
        heading(notice.title, notice.title, notice.title),
        SelectableText(
          notice.body,
          key: const Key('usage-terms-rsi-notice'),
          contextMenuBuilder: starBridgeTextContextMenu,
        ),
        heading('数据与可选功能', '資料與可選功能', 'Data and optional features'),
        Text(
          t(
            '登录、消息及其他联网功能需要连接相应服务。游玩时长统计和启用状态共享须单独确认。启用状态共享后，从未设置过的好友共享和活动事件共享默认开启，可在「设置 › 同步与隐私」中关闭。从未设置过的组织和主舰队机库共享会在保存完整扫描后默认开启，只共享舰船清单和图鉴图，可在「我的共享设置」中关闭。',
            '登入、訊息及其他連線功能需要連接相應服務。遊玩時長統計和啟用狀態共享須另外確認。啟用狀態共享後，從未設定過的好友共享和活動事件分享預設開啟，可在「設定 › 同步與隱私」中關閉。從未設定過的組織和主艦隊機庫共享會在儲存完整掃描後預設開啟，只共享艦船清單和圖鑑圖，可在「我的共享設定」中關閉。',
            'Sign-in, messaging and other online features connect to their services. Play-time recording and enabling status sharing require separate confirmation. After you enable status sharing, friend and activity event sharing default to on if you have never chosen settings for them. You can turn them off in Settings › Sync & Privacy. If you have never set up hangar sharing with your organizations and main fleet, saving a complete scan turns it on for your ship list with catalog images. You can turn it off in My sharing settings.',
          ),
        ),
        const SizedBox(height: 8),
        Text(
          key: const Key('usage-terms-hangar-account'),
          t(
            '机库（从 RSI 读到的舰船，以及你的备注和收藏）会保存到你的账号；舰队和组织能看到什么，按你的共享设置。',
            '機庫（從 RSI 讀到的艦船，以及你的備註和收藏）會儲存到你的帳號；艦隊和組織能看到什麼，依你的分享設定。',
            'Your hangar (the ships read from RSI, with your notes and bookmarks) is saved to your account; what fleets and organizations can see follows your sharing settings.',
          ),
        ),
        heading('游戏素材权利声明', '遊戲素材權利聲明', 'Game content rights'),
        const Text(CigFankitLegalNotice.requiredEnglish),
        heading('完整客户端许可', '完整用戶端授權條款', 'Full client license'),
        license,
      ],
    );
  }
}
