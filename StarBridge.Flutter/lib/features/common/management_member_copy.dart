import 'package:flutter/widgets.dart';

import '../../app/localization/app_strings.dart';

String managementText(BuildContext context, String key) {
  const copy = {
    'conditions': ('条件 # 个', '條件 # 個', '# filters'),
    'all': ('全部', '全部', 'All'),
    'away7': ('7 天未上线', '7 天未上線', 'Offline for 7 days'),
    'away30': ('30 天未上线', '30 天未上線', 'Offline for 30 days'),
    'disconnected': ('未接入星海舰桥', '未接入星海艦橋', 'Not connected to StarBridge'),
    'bridge': ('星海舰桥', '星海艦橋', 'StarBridge'),
    'filter': ('筛选', '篩選', 'Filter'),
    'apply': ('应用', '套用', 'Apply'),
    'clear': ('清除全部', '清除全部', 'Clear all'),
    'cancel': ('取消', '取消', 'Cancel'),
    'whole': ('全队排序', '全隊排序', 'Sort all'),
    'read': ('已读 # / @', '已讀 # / @', 'Read # / @'),
    'matches': ('符合 # / @', '符合 # / @', 'Matches # / @'),
    'coverage': (
      '已读到角色的 # 人中',
      '已讀到角色的 # 人中',
      'Among # members with roles loaded',
    ),
    'rosterChanged': (
      '名单有变化，需要重新读取',
      '名單有變化，需要重新讀取',
      'The roster changed. Reload it from the start.',
    ),
    'pageError': ('第 # 页读取失败', '第 # 頁讀取失敗', 'Could not read page #'),
    'removeChip': ('去掉条件', '移除條件', 'Remove filter'),
    'picked': ('已选 # 人', '已選 # 人', '# selected'),
    'batch': ('批量操作', '批次操作', 'Batch actions'),
    'batchAdd': ('批量设置角色', '批次設定角色', 'Set roles'),
    'batchDrop': ('批量撤销角色', '批次撤銷角色', 'Revoke roles'),
    'batchRemove': ('批量移出', '批次移出', 'Remove members'),
    'deselect': ('取消选择', '取消選擇', 'Deselect'),
    'confirmRemove': ('确认移出 # 人？', '確認移出 # 人？', 'Remove # members?'),
    'confirm': ('确认', '確認', 'Confirm'),
    'skip': ('已跳过', '已略過', 'Skipped'),
    'success': ('成功', '成功', 'Succeeded'),
    'partial': ('部分成功', '部分成功', 'Partially succeeded'),
    'reconfirm': ('待重新确认', '待重新確認', 'Confirm again'),
    'failure': ('失败', '失敗', 'Failed'),
    'unsent': ('未发送', '未發送', 'Unsent'),
    'retryFailed': ('重试失败的', '重試失敗的', 'Retry failed'),
    'done': ('完成', '完成', 'Done'),
    'working': ('正在处理', '正在處理', 'Processing'),
    'roleChanged': (
      '角色已变更，请重新选择',
      '角色已變更，請重新選擇',
      'Roles changed. Select again.',
    ),
    'refreshFailed': (
      '已提交，请核对最新角色',
      '已提交，請核對最新角色',
      'Submitted. Check the latest role.',
    ),
    'missingMember': ('不在名单中', '不在名單中', 'No longer on the roster'),
    'memberChanged': (
      '成员身份或职位已变更，请重新选择',
      '成員身分或職位已變更，請重新選擇',
      'Membership or rank changed. Select again.',
    ),
    'unverified': (
      '无法核实成员身份或权限',
      '無法核實成員身分或權限',
      'Could not verify membership or permissions',
    ),
    'readFailed': ('无法读取成员权限', '無法讀取成員權限', 'Could not read member permissions'),
    'search': ('搜索成员名称', '搜尋成員名稱', 'Search member names'),
    'name': ('名字', '名字', 'Name'),
    'rank': ('官网职位', '官網職位', 'Official position'),
    'roles': ('角色', '角色', 'Roles'),
    'connected': ('已接入星海舰桥', '已接入星海艦橋', 'Connected to StarBridge'),
    'last': ('最后在线', '最後在線', 'Last online'),
    'online': ('在线', '在線', 'Online'),
    'loading': ('读取中', '讀取中', 'Loading'),
    'failed': ('读取失败', '讀取失敗', 'Could not load'),
    'unavailable': ('成员名单暂不可用', '成員名單暫不可用', 'Member list unavailable'),
    'retry': ('重试', '重試', 'Retry'),
    'empty': ('暂无成员', '暫無成員', 'No members yet'),
    'noMatch': ('没有符合条件的成员', '沒有符合條件的成員', 'No matching members'),
    'sort': ('本页排序', '本頁排序', 'Sort this page'),
    'actions': ('成员操作', '成員操作', 'Member actions'),
    'assign': ('设置角色', '設定角色', 'Set roles'),
    'revoke': ('撤销角色', '撤銷角色', 'Revoke roles'),
    'remove': ('移出成员', '移出成員', 'Remove member'),
    'owner': ('请先转让会长身份', '請先轉讓會長身分', 'Transfer ownership first'),
    'self': ('不能对自己执行此操作', '無法對自己執行此操作', 'You cannot do this to yourself'),
    'denied': ('没有操作权限', '沒有操作權限', 'Permission required'),
    'noGrant': ('没有可撤销的角色', '沒有可撤銷的角色', 'No roles to revoke'),
    'noPermission': ('角色没有可授予的权限', '角色沒有可授予的權限', 'No assignable permissions'),
    'multi': ('可以同时有多个角色', '可以同時有多個角色', 'Select one or more roles'),
    'single': ('每人只能有一个角色', '每人只能有一個角色', 'One role per member'),
    'pending': ('回执未定', '回執未定', 'Outcome pending'),
    'add': ('加上', '加上', 'Add'),
    'drop': ('去掉', '移除', 'Remove'),
    'unchanged': ('没有改动', '沒有改動', 'No changes'),
    'onlyRevoke': ('取消勾选要撤销的角色', '取消勾選要撤銷的角色', 'Uncheck roles to revoke'),
    'noOptions': ('暂无可选角色', '暫無可選角色', 'No roles available'),
    'replayed': (
      '已保留其他人新增的角色。如需撤销，请取消勾选后再保存。',
      '已保留其他人新增的角色。如需撤銷，請取消勾選後再儲存。',
      'Roles added by others are kept. Uncheck them to revoke them before saving.',
    ),
    'incomplete': (
      '部分更改尚未保存，请核对后再试。',
      '部分變更尚未儲存，請核對後再試。',
      'Some changes remain unsaved. Review and retry.',
    ),
  };
  final v = copy[key]!;
  final locale = AppStrings.of(context).locale;
  return locale.languageCode != 'zh'
      ? v.$3
      : locale.scriptCode == 'Hant' ||
            locale.countryCode == 'TW' ||
            locale.countryCode == 'HK'
      ? v.$2
      : v.$1;
}
