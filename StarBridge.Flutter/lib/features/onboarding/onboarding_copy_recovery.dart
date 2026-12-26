import '../../app/localization/app_strings.dart';
import 'onboarding_copy.dart';

/// The same words as the account pages (CX-0751-SCM-BLOCK).
String scmUnreachableText(OnboardingCopy copy) =>
    AppStrings.resolve(copy.locale).text('account.error.scmUnreachable');

String onlineReviewFailureText(OnboardingCopy copy, String code) =>
    code == 'host:account.scm_unreachable'
    ? scmUnreachableText(copy)
    : copy.text(switch (code) {
        'host:firstUse.sign_in_not_confirmed' => 'onlineReview.signInFailed',
        'host:firstUse.reauthorization_required' =>
          'onlineReview.reauthorizationRequired',
        'host:firstUse.context_changed' ||
        'host:firstUse.revision_conflict' ||
        'client:generation' => 'onlineReview.contextChanged',
        'host:firstUse.operation_in_progress' =>
          'onlineReview.tryAfterOperation',
        'transport:timeout' => 'onlineReview.timedOut',
        _ => 'onlineReview.checkFailed',
      });

const onboardingRecoveryWords = <String, (String, String, String)>{
  'entryAlreadyConfigured': (
    "这台设备已有设置。请在相应的设置页修改账号或游戏日志。",
    "這台裝置已有設定。請在對應的設定頁修改帳號或遊戲日誌。",
    "This device is already set up. Update your account or game log in Settings.",
  ),
  'onlineReview.signInFailed': (
    'SCM 登录还没完成，请重新登录。',
    'SCM 登入還沒完成，請重新登入。',
    'SCM sign-in did not finish. Sign in again.',
  ),
  'onlineReview.contextChanged': (
    '登录或切换状态有变化，请重新检查。',
    '登入或切換狀態有變化，請重新檢查。',
    'The sign-in or switch status changed. Check again.',
  ),
  'onlineReview.tryAfterOperation': (
    '上一步还在处理，请稍后重新检查。',
    '上一步還在處理，請稍後重新檢查。',
    'The previous step is still in progress. Check again shortly.',
  ),
  'onlineReview.timedOut': (
    '等待确认超时，请重新检查结果。',
    '等待確認逾時，請重新檢查結果。',
    'Confirmation timed out. Check the result again.',
  ),
  'onlineReview.checkFailed': (
    '暂时无法核对在线账号，请重试。',
    '暫時無法核對線上帳號，請重試。',
    'The online account could not be checked. Try again.',
  ),
};
