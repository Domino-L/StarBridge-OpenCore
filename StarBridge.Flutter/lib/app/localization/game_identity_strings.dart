const gameIdentityZhCn = <String, String>{
  'account.identity.verificationRequired':
      '这个 SCM 账号还没有验证游戏身份。验证前，共享和需要游戏身份的在线功能不可用，本地功能不受影响。',
  'account.identity.verificationPending': 'SCM 正在处理游戏身份验证，完成后这里会更新。',
  'account.gameIdentity.action': '验证游戏身份',
  'account.gameIdentity.title': '验证游戏身份',
  'account.gameIdentity.body': '验证由 SCM 完成。星海舰桥不会要求、读取或保存你的 RSI 密码。',
  'account.gameIdentity.stepCode': '1 获取验证码',
  'account.gameIdentity.stepSubmit': '2 提交验证',
  'account.gameIdentity.handle': 'RSI Handle',
  'account.gameIdentity.handleHelp':
      '填写 RSI 个人资料里显示的 Handle。验证后它会绑定到当前 SCM 账号，不能马上更换。',
  'account.gameIdentity.handleHelpDetected':
      '已从游戏日志填入。请核对：验证后这个 Handle 会绑定到当前 SCM 账号，不能马上更换。',
  'account.gameIdentity.handleFromLog': '来自游戏日志',
  'account.gameIdentity.handleHelpFixed':
      '验证后它会绑定到当前 SCM 账号，不能马上更换。要验证别的 Handle，请先用那个账号进一次游戏，再回来登录。',
  'account.gameIdentity.identityChanged':
      '游戏日志里的身份已经变了，这次没有提交。请关闭后重新验证。',
  'account.gameIdentity.invalidHandle': '请填写正确的 RSI Handle，至少 3 个字符。',
  'account.gameIdentity.getCode': '获取验证码',
  'account.gameIdentity.copy': '复制',
  'account.gameIdentity.copied': '验证码已复制。',
  'account.gameIdentity.codeCopied': '验证码已复制。粘贴到 RSI 资料页的 Short Bio 并保存。',
  'account.gameIdentity.copyFailed': '无法自动复制，请手动复制验证码。',
  'account.gameIdentity.remaining': '有效期 {minutes} 分 {seconds} 秒',
  'account.gameIdentity.expiredShort': '验证码已过期',
  'account.gameIdentity.expired': '验证码已过期，请返回上一步重新获取。',
  'account.gameIdentity.openRsi': '打开 RSI 资料页',
  'account.gameIdentity.openFailed': '无法打开浏览器，请手动打开 RSI 网站的资料页。',
  'account.gameIdentity.instructions':
      '1. 把验证码粘贴到 RSI 资料页的 Short Bio，并保存。\n2. 回到这里，填写联系方式后提交。',
  'account.gameIdentity.contact': '联系方式',
  'account.gameIdentity.contactHint': '邮箱、QQ、Discord 等，至少 7 个字符',
  'account.gameIdentity.contactHelp': 'SCM 要求填写，由 SCM 保存，可能在 SCM 交易里显示给别人。',
  'account.gameIdentity.invalidContact': '联系方式需要 7 到 256 个字符。',
  'account.gameIdentity.submit': '提交验证',
  'account.gameIdentity.back': '上一步',
  'account.gameIdentity.cancel': '取消',
  'account.gameIdentity.checking': '正在读取 RSI 公开资料并核对验证码…',
  'account.gameIdentity.rejected': 'SCM 没有通过这次验证。请确认 Short Bio 已保存后再试。',
  'account.gameIdentity.reauthorize': 'SCM 授权已失效或缺少验证权限，请退出后重新登录。',
  'account.gameIdentity.unavailable': '暂时连不上 SCM，请稍后重试。',
  'account.gameIdentity.outcomeUnknown': '暂时无法确认验证结果。请先查看账号状态，还没通过再重新提交。',
};

const gameIdentityZhTw = <String, String>{
  'account.identity.verificationRequired':
      '這個 SCM 帳號還沒有驗證遊戲身分。驗證前，共享和需要遊戲身分的線上功能不可用，本機功能不受影響。',
  'account.identity.verificationPending': 'SCM 正在處理遊戲身分驗證，完成後這裡會更新。',
  'account.gameIdentity.action': '驗證遊戲身分',
  'account.gameIdentity.title': '驗證遊戲身分',
  'account.gameIdentity.body': '驗證由 SCM 完成。星海艦橋不會要求、讀取或保存你的 RSI 密碼。',
  'account.gameIdentity.stepCode': '1 取得驗證碼',
  'account.gameIdentity.stepSubmit': '2 提交驗證',
  'account.gameIdentity.handle': 'RSI Handle',
  'account.gameIdentity.handleHelp':
      '填寫 RSI 個人資料裡顯示的 Handle。驗證後它會綁定到目前 SCM 帳號，不能馬上更換。',
  'account.gameIdentity.handleHelpDetected':
      '已從遊戲日誌填入。請核對：驗證後這個 Handle 會綁定到目前 SCM 帳號，不能馬上更換。',
  'account.gameIdentity.handleFromLog': '來自遊戲日誌',
  'account.gameIdentity.handleHelpFixed':
      '驗證後它會綁定到目前 SCM 帳號，不能馬上更換。要驗證別的 Handle，請先用那個帳號進一次遊戲，再回來登入。',
  'account.gameIdentity.identityChanged':
      '遊戲日誌裡的身分已經變了，這次沒有提交。請關閉後重新驗證。',
  'account.gameIdentity.invalidHandle': '請填寫正確的 RSI Handle，至少 3 個字元。',
  'account.gameIdentity.getCode': '取得驗證碼',
  'account.gameIdentity.copy': '複製',
  'account.gameIdentity.copied': '驗證碼已複製。',
  'account.gameIdentity.codeCopied': '驗證碼已複製。貼到 RSI 資料頁的 Short Bio 並保存。',
  'account.gameIdentity.copyFailed': '無法自動複製，請手動複製驗證碼。',
  'account.gameIdentity.remaining': '有效期 {minutes} 分 {seconds} 秒',
  'account.gameIdentity.expiredShort': '驗證碼已過期',
  'account.gameIdentity.expired': '驗證碼已過期，請返回上一步重新取得。',
  'account.gameIdentity.openRsi': '開啟 RSI 資料頁',
  'account.gameIdentity.openFailed': '無法開啟瀏覽器，請手動開啟 RSI 網站的資料頁。',
  'account.gameIdentity.instructions':
      '1. 把驗證碼貼到 RSI 資料頁的 Short Bio，並保存。\n2. 回到這裡，填寫聯絡方式後提交。',
  'account.gameIdentity.contact': '聯絡方式',
  'account.gameIdentity.contactHint': '信箱、QQ、Discord 等，至少 7 個字元',
  'account.gameIdentity.contactHelp': 'SCM 要求填寫，由 SCM 保存，可能在 SCM 交易裡顯示給別人。',
  'account.gameIdentity.invalidContact': '聯絡方式需要 7 到 256 個字元。',
  'account.gameIdentity.submit': '提交驗證',
  'account.gameIdentity.back': '上一步',
  'account.gameIdentity.cancel': '取消',
  'account.gameIdentity.checking': '正在讀取 RSI 公開資料並核對驗證碼…',
  'account.gameIdentity.rejected': 'SCM 沒有通過這次驗證。請確認 Short Bio 已保存後再試。',
  'account.gameIdentity.reauthorize': 'SCM 授權已失效或缺少驗證權限，請登出後重新登入。',
  'account.gameIdentity.unavailable': '暫時連不上 SCM，請稍後重試。',
  'account.gameIdentity.outcomeUnknown': '暫時無法確認驗證結果。請先查看帳號狀態，還沒通過再重新提交。',
};

const gameIdentityEn = <String, String>{
  'account.identity.verificationRequired':
      'This SCM account has not verified a game identity. Until it does, sharing and online features that need a game identity stay off. Local features are not affected.',
  'account.identity.verificationPending':
      'SCM is processing your game identity verification. This updates when it finishes.',
  'account.gameIdentity.action': 'Verify game identity',
  'account.gameIdentity.title': 'Verify game identity',
  'account.gameIdentity.body':
      'SCM performs the verification. StarBridge never asks for, reads or stores your RSI password.',
  'account.gameIdentity.stepCode': '1 Get a code',
  'account.gameIdentity.stepSubmit': '2 Submit',
  'account.gameIdentity.handle': 'RSI Handle',
  'account.gameIdentity.handleHelp':
      'Enter the Handle shown on your RSI profile. It will be bound to this SCM account and cannot be changed right away.',
  'account.gameIdentity.handleHelpDetected':
      'Filled in from your game log. Check it: it will be bound to this SCM account and cannot be changed right away.',
  'account.gameIdentity.handleFromLog': 'From the game log',
  'account.gameIdentity.handleHelpFixed':
      'It will be bound to this SCM account and cannot be changed right away. To verify another Handle, enter the game with that account first, then sign in again.',
  'account.gameIdentity.identityChanged':
      'The identity in your game log has changed, so nothing was submitted. Close this and verify again.',
  'account.gameIdentity.invalidHandle':
      'Enter a valid RSI Handle of at least 3 characters.',
  'account.gameIdentity.getCode': 'Get code',
  'account.gameIdentity.copy': 'Copy',
  'account.gameIdentity.copied': 'Code copied.',
  'account.gameIdentity.codeCopied':
      'Code copied. Paste it into the Short Bio on your RSI profile and save.',
  'account.gameIdentity.copyFailed':
      'Could not copy automatically. Please copy the code by hand.',
  'account.gameIdentity.remaining': 'Valid for {minutes}m {seconds}s',
  'account.gameIdentity.expiredShort': 'Code expired',
  'account.gameIdentity.expired': 'The code expired. Go back and get a new one.',
  'account.gameIdentity.openRsi': 'Open RSI profile',
  'account.gameIdentity.openFailed':
      'Could not open a browser. Please open your profile on the RSI site by hand.',
  'account.gameIdentity.instructions':
      '1. Paste the code into the Short Bio on your RSI profile and save.\n2. Come back, enter a contact and submit.',
  'account.gameIdentity.contact': 'Contact',
  'account.gameIdentity.contactHint':
      'Email, QQ, Discord or similar, at least 7 characters',
  'account.gameIdentity.contactHelp':
      'Required by SCM and stored by SCM. It may be shown to others in SCM trades.',
  'account.gameIdentity.invalidContact':
      'The contact must be 7 to 256 characters.',
  'account.gameIdentity.submit': 'Submit',
  'account.gameIdentity.back': 'Back',
  'account.gameIdentity.cancel': 'Cancel',
  'account.gameIdentity.checking':
      'Reading your public RSI profile and checking the code…',
  'account.gameIdentity.rejected':
      'SCM did not accept this verification. Make sure the Short Bio is saved, then try again.',
  'account.gameIdentity.reauthorize':
      'Your SCM authorization expired or lacks verification access. Sign out and sign in again.',
  'account.gameIdentity.unavailable':
      'SCM cannot be reached right now. Please try again later.',
  'account.gameIdentity.outcomeUnknown':
      'The result could not be confirmed. Check your account status, and submit again only if it has not passed.',
};
