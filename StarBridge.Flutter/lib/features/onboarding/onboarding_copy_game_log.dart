import 'onboarding_copy.dart';
import 'onboarding_copy_recovery.dart';

/// Game log failure copy (CX-074-GAMELOG-STEP). Looked up by [OnboardingCopy].
const onboardingGameLogWords = <String, (String, String, String)>{
  'logUnreadable': (
    '游戏日志被其他程序占用，或者没有读取权限。请关闭占用它的程序后重试。',
    '遊戲日誌被其他程式占用，或者沒有讀取權限。請關閉占用它的程式後重試。',
    'Another program is using the game log, or you do not have permission to read it. Close any program using the log and try again.',
  ),
  'logFilesystemUnsupported': (
    '游戏所在磁盘的文件系统暂不支持读取游戏日志（需要 NTFS）。',
    '遊戲所在磁碟的檔案系統暫不支援讀取遊戲日誌（需要 NTFS）。',
    'The drive where the game is installed uses an unsupported file system. Reading the game log requires NTFS.',
  ),
  'firstStateLocked': (
    '本机首次使用记录正被另一个星海舰桥占用，请确认只运行了一个星海舰桥后重试',
    '本機首次使用記錄正被另一個星海艦橋占用，請確認只執行了一個星海艦橋後重試',
    'Another instance of StarBridge is using the first-use records on this device. Make sure only one instance is running, then try again.',
  ),
  'firstStateInvalid': (
    '本机首次使用记录无法更新（代码：firstUse.invalid_state）',
    '本機首次使用記錄無法更新（代碼：firstUse.invalid_state）',
    'Could not update the first-use records on this device (Code: firstUse.invalid_state)',
  ),
  'evidenceChanged': (
    '游戏正在写入日志，请先关闭游戏再选择。',
    '遊戲正在寫入日誌，請先關閉遊戲再選擇。',
    'The game is writing to the log. Close the game before selecting the log again.',
  ),
  'evidenceLimit': (
    '游戏日志太大或读取太慢。请启动一次游戏进入主菜单后退出，再重新选择。',
    '遊戲日誌太大或讀取太慢。請啟動一次遊戲進入主選單後退出，再重新選擇。',
    'The game log is too large or took too long to read. Start the game, reach the main menu, then quit and select the log again.',
  ),
  'logSearch.changed': (
    '列表已更新，请重新选择',
    '清單已更新，請重新選擇',
    'The list has changed. Please select a log again.',
  ),
  'logContextChanged': (
    "游戏日志选择已变化，请重新查找后再试。",
    "遊戲日誌選擇已變更，請重新尋找後再試。",
    "The game log selection changed. Search for the log and try again.",
  ),
  'logStateWriteFailed': (
    '无法保存本机日志设置。请检查数据目录的写入权限和可用空间后重试。',
    '無法儲存本機日誌設定。請檢查資料目錄的寫入權限及可用空間後重試。',
    'Could not save the local log setup. Check write permissions and free space in the data folder, then try again.',
  ),
  'logCheckTimeout': (
    '本机日志检查超时，请重新查找后再试。',
    '本機日誌檢查逾時，請重新查找後再試。',
    'The local log check timed out. Search for the log and try again.',
  ),
  'logCheckDisconnected': (
    '与本机宿主的连接已中断。请重新打开星海舰桥后重试。',
    '與本機宿主的連線已中斷。請重新開啟星海艦橋後重試。',
    'The connection to the local host was lost. Reopen StarBridge and try again.',
  ),
  'logCheckInvalidResponse': (
    '无法读取本机宿主返回的检查结果，请重新检查。',
    '無法讀取本機宿主傳回的檢查結果，請重新檢查。',
    'The local host returned an unreadable check result. Check again.',
  ),
  'errorCode': ('（代码：{code}）', '（代碼：{code}）', ' (Code: {code})'),
  'resetLogSources': (
    '重置本机游戏日志选择',
    '重置本機遊戲日誌選擇',
    'Reset game log selection on this device',
  ),
  'resetLogSources.confirmation': (
    '只清除已选的游戏日志和检查进度，本机身份档案和本地记录保留。原记录会备份。',
    '只清除已選的遊戲日誌和檢查進度，本機身分檔案和本機記錄保留。原記錄會備份。',
    'This clears your game log selection and verification progress. Your device profiles and local records are kept. The original setup record will be backed up.',
  ),
  'resetLogSources.action': ('重置选择', '重置選擇', 'Reset selection'),
  'resetLogSources.statisticsCleared': (
    '待确认的统计选项已清除。',
    '待確認的統計選項已清除。',
    'The pending statistics preference was cleared.',
  ),
};

String onboardingFailureText(
  OnboardingCopy copy,
  String? code, {
  bool alwaysShowCode = false,
}) {
  if (code == null) return copy.text('error');
  final safeCode = _reasonCode.hasMatch(code) ? code : 'firstUse.unavailable';
  if (safeCode == 'account.scm_unreachable') {
    final code = copy.text('errorCode').replaceAll('{code}', safeCode);
    return '${scmUnreachableText(copy)}${alwaysShowCode ? code : ''}';
  }
  final message = switch (safeCode) {
    'firstUse.identity_mismatch' => 'signInIdentityMismatch',
    'firstUse.evidence_required' => 'signInEvidenceRequired',
    'firstUse.game_not_running' => 'signInGameNotRunning',
    'firstUse.game_process_unreadable' => 'signInGameProcessUnreadable',
    'firstUse.game_other_folder' => 'signInGameOtherFolder',
    'firstUse.game_not_ready' => 'signInGameNotReady',
    'firstUse.log_changing' => 'signInLogChanging',
    'firstUse.log_too_large' => 'signInLogTooLarge',
    'firstUse.log_unreadable_scan' => 'signInLogUnreadableScan',
    'firstUse.multiple_game_accounts' => 'signInMultipleGameAccounts',
    'firstUse.log_no_identity' => 'signInLogNoIdentity',
    'firstUse.verification_required' => 'signInVerifyRequired',
    'firstUse.reverification_required' => 'signInReverifyRequired',
    'firstUse.verification_pending' => 'signInVerifyPending',
    'firstUse.reauthorization_required' => 'signInReauthorize',
    'firstUse.identity_unavailable' => 'signInCheckUnavailable',
    'firstUse.account_unreachable' => 'signInAccountUnreachable',
    'firstUse.installation_failed' ||
    'firstUse.recovery_required' => 'signInInstallFailed',
    'firstUse.sign_in_not_confirmed' => 'signInNotConfirmed',
    'firstUse.source_invalid' => 'sourceInvalid',
    'firstUse.storage_unavailable' => 'storageUnavailable',
    'firstUse.log_unreadable' => 'logUnreadable',
    'firstUse.log_filesystem_unsupported' => 'logFilesystemUnsupported',
    'firstUse.state_locked' => 'firstStateLocked',
    'firstUse.invalid_state' => 'firstStateInvalid',
    'firstUse.evidence_changed' => 'evidenceChanged',
    'firstUse.evidence_limit' => 'evidenceLimit',
    'firstUse.context_changed' ||
    'firstUse.source_changed' when alwaysShowCode => 'logContextChanged',
    'firstUse.write_failed' when alwaysShowCode => 'logStateWriteFailed',
    'bridge.timeout' when alwaysShowCode => 'logCheckTimeout',
    'bridge.disconnected' when alwaysShowCode => 'logCheckDisconnected',
    'bridge.invalid_response' when alwaysShowCode => 'logCheckInvalidResponse',
    'logSearch.changed' => 'logSearch.changed',
    _ => 'error',
  };
  // This text already names its code; never append it twice.
  if (safeCode == 'firstUse.invalid_state') return copy.text(message);
  // These name their own next step; the copied diagnostics carry the reason.
  if (_plainReasons.contains(safeCode)) return copy.text(message);
  return alwaysShowCode ||
          message == 'error' && safeCode.startsWith('firstUse.') ||
          message.startsWith('signIn')
      ? onboardingFailureWithCode(copy, safeCode, message)
      : copy.text(message);
}

const _plainReasons = {
  'firstUse.verification_required',
  'firstUse.reverification_required',
  'firstUse.verification_pending',
};

final _reasonCode = RegExp(
  r'^(?:firstUse|bridge|account)\.[a-z_]{1,48}$|^logSearch\.changed$',
);

String onboardingFailureWithCode(
  OnboardingCopy copy,
  String code,
  String message,
) =>
    '${copy.text(message)}${copy.text('errorCode').replaceAll('{code}', code)}';
