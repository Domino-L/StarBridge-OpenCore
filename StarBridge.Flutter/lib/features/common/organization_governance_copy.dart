import 'package:flutter/widgets.dart';

import '../../app/localization/app_strings.dart';

/// The permission copy, for the section's entry on the overview.
String organizationGovernanceText(BuildContext context, String key) {
  final copy = organizationGovernanceCopy[key]!;
  final locale = AppStrings.of(context).locale;
  return locale.languageCode == 'en'
      ? copy.$3
      : locale.scriptCode == 'Hant' ||
            locale.countryCode == 'TW' ||
            locale.countryCode == 'HK'
      ? copy.$2
      : copy.$1;
}

const organizationGovernanceCopy = <String, (String, String, String)>{
  'refreshEvidence.refresh': ('刷新星级证明', '重新整理星級證明', 'Refresh rank evidence'),
  'refreshEvidence.sending': ('正在请求刷新…', '正在請求重新整理…', 'Requesting refresh…'),
  'refreshEvidence.requested': (
    '已请求刷新，约 1 分钟后回来重试。权限是否恢复请以重新读取的结果为准。',
    '已請求重新整理，約 1 分鐘後回來重試。權限是否恢復請以重新讀取的結果為準。',
    'Refresh requested. Come back in about 1 minute and try again. Read permissions again to check whether they have recovered.',
  ),
  'refreshEvidence.cached': (
    '刷新未完成，SCM 返回了旧资料。请稍后再试。',
    '重新整理未完成，SCM 傳回了舊資料。請稍後再試。',
    'Refresh did not complete; SCM returned cached data. Try again later.',
  ),
  'refreshEvidence.rateLimited': (
    '还要等 {minutes} 分钟才能刷新。',
    '還要等 {minutes} 分鐘才能重新整理。',
    'Wait {minutes} more minutes before refreshing.',
  ),
  'refreshEvidence.globalBusy': (
    '刷新服务繁忙，请稍后再点一次。',
    '重新整理服務繁忙，請稍後再點一次。',
    'The refresh service is busy. Try again later.',
  ),
  'refreshEvidence.verificationRequired': (
    '请先在 SCM 完成或重新进行账户验证，再回来刷新。',
    '請先在 SCM 完成或重新進行帳戶驗證，再回來重新整理。',
    'Complete or repeat account verification on SCM, then come back to refresh.',
  ),
  'refreshEvidence.signInRequired': (
    '请重新登录 SCM 后再刷新。',
    '請重新登入 SCM 後再重新整理。',
    'Sign in to SCM again, then refresh.',
  ),
  'refreshEvidence.unavailable': (
    '没有确认刷新结果，请稍后手动重试。',
    '沒有確認重新整理結果，請稍後手動重試。',
    'The refresh result could not be confirmed. Try again manually later.',
  ),

  'fleet.permissions': ('我的身份', '我的身分', 'My identity'),
  'fleet.refreshEvidence.refresh': ('刷新我的等级', '重新整理我的等級', 'Refresh my rank'),
  'fleet.stale': (
    '成员资料超过 48 小时未更新。刷新等级后可以重新核对权限。',
    '成員資料超過 48 小時未更新。重新整理等級後可以再次核對權限。',
    'Your member record is over 48 hours old. Refresh your rank to check your permissions again.',
  ),
  'fleet.readUnavailable': (
    '暂时读不到你的舰队身份。',
    '暫時讀不到你的艦隊身分。',
    'Your fleet identity is temporarily unavailable.',
  ),
  'identityHelp': (
    '你在这个舰队里的等级、职位，以及你能做的事。',
    '你在這個艦隊裡的等級、職位，以及你能做的事。',
    'See your rank, position, and what you can do in this fleet.',
  ),
  'rankStars': ('{count} 星', '{count} 星', '{count} stars'),
  'position': ('职位：{position}', '職位：{position}', 'Position: {position}'),
  'rankUpdated': (
    '等级取自官网职位，{time}前更新。',
    '等級取自官網職位，{time}前更新。',
    'Rank comes from your official site position, updated {time} ago.',
  ),
  'rankSource': (
    '等级取自官网职位。',
    '等級取自官網職位。',
    'Rank comes from your official site position.',
  ),
  'rankDays': ('{count} 天', '{count} 天', '{count} d'),
  'rankHours': ('{count} 小时', '{count} 小時', '{count} hr'),
  'rankMinutes': ('{count} 分钟', '{count} 分鐘', '{count} min'),
  'canDo': ('你能做的事', '你能做的事', 'What you can do'),
  'communication': ('沟通', '溝通', 'Communication'),
  'activities': ('活动', '活動', 'Activities'),
  'management': ('管理', '管理', 'Management'),
  'capabilityAvailable': ('有', '有', 'Available'),
  'capabilityMissing': ('没有', '沒有', 'Not available'),
  'leaderActions': ('负责人操作', '負責人操作', 'Leader actions'),
  'managementEnabled': ('管理：已启用', '管理：已啟用', 'Management enabled'),
  'managementDisabled': ('管理：未启用', '管理：未啟用', 'Management disabled'),
  'fleet.announcements.manage': (
    '发布和管理公告',
    '發布和管理公告',
    'Publish and manage announcements',
  ),
  'fleet.audit.view': ('查看操作记录', '查看操作記錄', 'View activity log'),
  'fleet.organization.roles.manage': (
    '管理成员角色',
    '管理成員角色',
    'Manage member roles',
  ),
  'permissions': ('我的权限', '我的權限', 'My permissions'),
  'useOnly': (
    '这里显示你当前可用的权限。',
    '這裡顯示你目前可用的權限。',
    'Your currently available permissions are shown here.',
  ),
  'rally.manage': ('发起召集', '發起召集', 'Start rallies'),
  // Activities projection (six capabilities); same words as the activity page.
  'polls.create': ('发起投票', '發起投票', 'Start a poll'),
  'events.create': ('发起活动', '發起活動', 'Create an event'),
  'announcements.manage': ('维护公告', '維護公告', 'Manage announcements'),
  'audit.view': ('查看治理审计', '檢視治理稽核', 'View governance audit'),
  'organization.roles.manage': ('维护应用角色', '維護應用角色', 'Manage application roles'),
  'allowed': ('当前允许', '目前允許', 'Currently allowed'),
  'denied': ('当前不允许', '目前不允許', 'Currently denied'),
  'unavailable': ('当前无法确认', '目前無法確認', 'Currently unavailable'),
  'notGranted': ('尚未授予此能力', '尚未授予此能力', 'Not granted'),
  'rootAuthority': ('负责人管理', '負責人管理', 'Leader management'),
  'unconfigured': (
    'SCM 舰队等级验证尚未开放',
    'SCM 艦隊等級驗證尚未開放',
    'SCM fleet rank verification is not yet available',
  ),
  'role.leader': (
    '你是舰队负责人（RSI 等级 1）',
    '你是艦隊負責人（RSI 等級 1）',
    'You are a fleet leader (RSI rank 1)',
  ),
  'role.admin': (
    '你是舰队管理员（RSI 等级 2–3），当前权限见下方',
    '你是艦隊管理員（RSI 等級 2–3），目前權限見下方',
    'You are a fleet admin (RSI rank 2–3). Current permissions are shown below.',
  ),
  'role.editor': (
    '你是舰队编辑者（RSI 等级 4）',
    '你是艦隊編輯者（RSI 等級 4）',
    'You are a fleet editor (RSI rank 4)',
  ),
  'role.member': ('你是舰队成员', '你是艦隊成員', 'You are a fleet member'),
  'stale': (
    '你的成员资料超过 48 小时未更新，部分权限暂时无法确认。请在 SCM 个人页或舰队页点刷新后重试。',
    '你的成員資料超過 48 小時未更新，部分權限暫時無法確認。請在 SCM 個人頁或艦隊頁點重新整理後重試。',
    'Your member record is over 48 hours old, so some rights cannot be confirmed. Refresh it on your SCM profile or fleet page, then try again.',
  ),
  'staleSince': (
    '你的成员资料上次更新于 {time}，已超过 48 小时，部分权限暂时无法确认。请在 SCM 个人页或舰队页点刷新后重试。',
    '你的成員資料上次更新於 {time}，已超過 48 小時，部分權限暫時無法確認。請在 SCM 個人頁或艦隊頁點重新整理後重試。',
    'Your member record was last updated {time}, over 48 hours ago, so some rights cannot be confirmed. Refresh it on SCM, then try again.',
  ),
  'activateHint': (
    '每位负责人需要各自启用一次管理，才能委派权限、发起召集。',
    '每位負責人需要各自啟用一次管理，才能委派權限、發起召集。',
    'Each leader enables management once before delegating or starting rallies.',
  ),
  'fleet.activeHint': (
    '撤销后，你委派给别人的权限会立即失效。需要时可以重新启用管理。',
    '撤銷後，你委派給別人的權限會立即失效。需要時可以重新啟用管理。',
    'Revoking management immediately removes the permissions you delegated. You can enable management again later.',
  ),
  'fleet.activateHint': (
    '启用后，你可以委派权限和发起召集。',
    '啟用後，你可以委派權限和發起召集。',
    'Enable management to delegate permissions and start rallies.',
  ),
  'activeHint': (
    '你已启用管理。撤销后，你本人委派出去的权限也会一并失效；其他负责人各自启用的管理不受影响。',
    '你已啟用管理。撤銷後，你本人委派出去的權限也會一併失效；其他負責人各自啟用的管理不受影響。',
    'Management is enabled for you. Revoking also ends the permissions you delegated; other leaders keep their own.',
  ),
  'activateMine': ('启用管理', '啟用管理', 'Enable management'),
  'revokeMine': ('撤销我的管理', '撤銷我的管理', 'Revoke my management'),
  'write.conflict': (
    '权限状态刚刚变化，已刷新，请确认后再操作。',
    '權限狀態剛剛變化，已重新整理，請確認後再操作。',
    'Permissions just changed and were refreshed. Check and try again.',
  ),
  'write.notAllowed': (
    '当前不能执行这项操作，已刷新权限。',
    '目前不能執行這項操作，已重新整理權限。',
    'This is not allowed right now. Permissions were refreshed.',
  ),
  'write.outcomeUnknown': (
    '没有收到确认结果，请稍后再点一次（不会重复执行）。',
    '沒有收到確認結果，請稍後再點一次（不會重複執行）。',
    'No confirmation arrived. Try again later; it will not run twice.',
  ),
  'write.identityUnavailable': (
    '登录状态需要恢复，请稍后重试。',
    '登入狀態需要恢復，請稍後重試。',
    'Sign-in needs to recover. Try again later.',
  ),
  'write.unavailable': (
    '暂时无法完成，请稍后重试。',
    '暫時無法完成，請稍後重試。',
    'Not available right now. Try again later.',
  ),
  'observed': (
    '已读取根资格状态；各项控制分别核验',
    '已讀取根資格狀態；各項控制分別核驗',
    'Root qualification observed; each control is evaluated separately',
  ),
  'activate': ('启用管理', '啟用管理', 'Enable management'),
  // The relay's 'recover' control lets a leader revoke their management
  // (audit root.recover); the old label said the opposite (D8).
  'recover': ('撤销管理', '撤銷管理', 'Revoke management'),
  'revokeConfirmTitle': ('撤销你的管理？', '撤銷你的管理？', 'Revoke your management?'),
  'write.revoked': (
    '已撤销你的管理。你委派出去的权限已失效；需要时可以重新启用。',
    '已撤銷你的管理。你委派出去的權限已失效；需要時可以重新啟用。',
    'Your management is revoked and the permissions you delegated ended. You can enable it again.',
  ),
  'reload': ('重新加载', '重新載入', 'Reload'),
  'delegate': ('委派权限', '委派權限', 'Delegate permissions'),
  'oldHost': (
    '当前版本暂不支持读取权限状态，请更新客户端。',
    '目前版本暫不支援讀取權限狀態，請更新用戶端。',
    'This version cannot read permission status. Please update the client.',
  ),
  'readUnavailable': (
    '暂时读不到你的权限。',
    '暫時讀不到你的權限。',
    'Your permissions could not be read right now.',
  ),
};
