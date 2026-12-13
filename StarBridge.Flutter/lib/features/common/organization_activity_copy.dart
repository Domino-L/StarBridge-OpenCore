import 'package:flutter/widgets.dart';

String activityText(BuildContext context, String key) {
  final locale = Localizations.maybeLocaleOf(context) ?? const Locale('en');
  final text = organizationActivityCopy[key]!;
  if (locale.languageCode != 'zh') return text.$3;
  return locale.scriptCode == 'Hant' ||
          const {'TW', 'HK'}.contains(locale.countryCode)
      ? text.$2
      : text.$1;
}

const organizationActivityCopy = {
  'heading': ('组织活动', '組織活動', 'Organization activities'),
  'loading': ('正在读取活动', '正在讀取活動', 'Loading activities'),
  'empty': (
    '这个组织还没有活动',
    '這個組織還沒有活動',
    'This organization has no activities yet',
  ),
  'emptyHelp': (
    '有召集、公告时会出现在这里',
    '有召集、公告時會出現在這裡',
    'Rallies and announcements will appear here',
  ),
  'unavailable': (
    '活动暂时不可用',
    '活動暫時無法使用',
    'Activities are temporarily unavailable',
  ),
  'retryHelp': ('稍后会自动重试', '稍後會自動重試', 'We’ll try again shortly'),
  'retry': ('重试', '重試', 'Retry'),
  'upgrade': (
    '活动需要更新后才能用',
    '活動需要更新後才能使用',
    'Activities require a service update',
  ),
  'upgradeHelp': (
    '这个组织所在的服务还没更新到新版本',
    '這個組織所在的服務還沒更新到新版本',
    'The service for this organization hasn’t been updated yet',
  ),
  'schedule': ('日程', '日程', 'Schedule'),
  'noSchedule': ('还没有安排', '還沒有安排', 'Nothing scheduled yet'),
  'poll': ('投票', '投票', 'Polls'),
  'noPoll': ('没有进行中的投票', '沒有進行中的投票', 'No active polls'),
  'fortune': ('今日签', '今日籤', 'Today’s fortune'),
  'soon': ('即将开放', '即將開放', 'Coming soon'),
  'unavailableShort': ('暂时不可用', '暫時無法使用', 'Temporarily unavailable'),
  'allPolls': ('全部投票', '全部投票', 'All polls'),
  'soonNote': ('会在服务器更新后开放', '會在伺服器更新後開放', 'Opens after the service update'),
  'announcement': ('公告', '公告', 'Announcement'),
  'all': ('全部', '全部', 'All'),
  'createPoll': ('发起投票', '發起投票', 'Start a poll'),
  'createEvent': ('发起活动', '發起活動', 'Create an event'),
  'allSchedules': ('全部日程', '全部日程', 'All events'),
  'allAnnouncements': ('全部公告', '全部公告', 'All announcements'),
  'announcementExpand': ('展开全文', '展開全文', 'Show full text'),
  'announcementCollapse': ('收起', '收合', 'Show less'),
  'randomTeams': ('随机分队', '隨機分隊', 'Random teams'),
  'activityCategory': ('活动', '活動', 'Activities'),
  'rally': ('召集', '召集', 'Rally'),
  'minutesAgo': ('{count} 分钟前', '{count} 分鐘前', '{count} min ago'),
  'minutesToClose': ('分钟后截止', '分鐘後截止', 'min until close'),
  'activityPermission': (
    '可发起活动（投票和日程）',
    '可發起活動（投票和日程）',
    'Can create activities (polls and events)',
  ),
  'fixed': ('固定有', '固定有', 'Always allowed'),
  'fleetActivityRank': ('职级 {rank}', '職級 {rank}', 'Rank {rank}'),
  'fleetActivityPermissionsReadOnly': (
    '只有职级 1 可以修改活动权限。',
    '只有職級 1 可以修改活動權限。',
    'Only rank 1 can change activity permissions.',
  ),
  'enableRole': ('启用后才能勾选', '啟用後才能勾選', 'Enable this role to select it'),
  'conflict': (
    '别人刚改过，请刷新后再改',
    '別人剛改過，請重新整理後再改',
    'Someone just changed this. Refresh before editing',
  ),
  'ambiguous': (
    '这个组织的成员信息暂时对不上，请稍后再试',
    '這個組織的成員資料暫時對不上，請稍後再試',
    'This organization’s member records don’t match right now. Try again later',
  ),
  'disabledRole': (
    '停用的角色不能勾选',
    '停用的角色不能勾選',
    'Disabled roles can’t be selected',
  ),
  'unknownWrite': (
    '不确定有没有保存成功，请刷新确认',
    '不確定有沒有儲存成功，請重新整理確認',
    'We couldn’t confirm the save. Refresh to check',
  ),
  'individualPermissionsLater': (
    '个人权限设置以后开放',
    '個人權限設定日後開放',
    'Individual permission settings will be available later',
  ),
  'readingPermissions': ('正在读取权限', '正在讀取權限', 'Reading permissions'),
  'savingPermissions': ('正在保存', '正在儲存', 'Saving'),
  'refresh': ('刷新', '重新整理', 'Refresh'),
};
