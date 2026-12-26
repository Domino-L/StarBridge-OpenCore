import 'package:flutter/widgets.dart';

/// Wording for game telemetry (D1479: an advanced option, strongly recommended).
/// Benefits list only what this version does; achievements are named once
/// their tests pass (TELEMETRY-BENEFITS-1218.md).
final class GameTelemetryCopy {
  const GameTelemetryCopy._({
    required this.title,
    required this.recommended,
    required this.openPanel,
    required this.lead,
    required this.benefits,
    required this.onboardingBenefits,
    required this.worksWithout,
    required this.connected,
    required this.connecting,
    required this.stale,
    required this.passphraseChanged,
    required this.serviceOff,
    required this.gameNotRunning,
    required this.howTitle,
    required this.steps,
    required this.menuPath,
    required this.keepOff,
    required this.shotOff,
    required this.shotOn,
    required this.readsTitle,
    required this.reads,
    required this.independence,
    required this.onboardingTitle,
    required this.showHow,
    required this.later,
    required this.lockedLine,
    required this.needsTelemetry,
    required this.hintTitle,
    required this.hintBody,
    required this.optionsTitle,
    required this.achievementsSwitch,
    required this.achievementsHint,
    required this.hintSwitch,
    required this.hintSwitchHint,
    required this.homeTitle,
    required this.homeBody,
    required this.close,
    required this.benefitsTitle,
  });

  final String title, recommended, lead, worksWithout;

  /// D1666: the entry to the live telemetry panel.
  final String openPanel;
  final List<String> benefits, onboardingBenefits;
  final String connected, connecting, stale, passphraseChanged, serviceOff, gameNotRunning;
  final String howTitle, keepOff, shotOff, shotOn, readsTitle, independence;
  final List<String> steps, menuPath, reads;
  final String onboardingTitle, showHow, later, lockedLine, needsTelemetry, hintTitle, hintBody;
  final String optionsTitle, achievementsSwitch, achievementsHint, hintSwitch, hintSwitchHint;
  final String homeTitle, homeBody, close, benefitsTitle;

  static GameTelemetryCopy of(Locale locale) => locale.languageCode != 'zh'
      ? _en
      : locale.countryCode == 'TW' || locale.scriptCode == 'Hant'
      ? _zhHant
      : _zhHans;

  static const _zhHans = GameTelemetryCopy._(
    title: '游戏遥测',
    recommended: '推荐开启',
    openPanel: '打开遥测面板',
    lead: '开启后可以带来多项提升：量子航行能看到还要多久到，游戏记录更准，还有开启后才会出现的隐藏成就。',
    benefits: [
      '量子航行时，浮层显示倒计时',
      '浮层：按走路、驾驶、炮塔、采矿等场景切换内容，能显示飞船速度、燃料、护盾、船体和所在地（即将加入）',
      '游戏记录：能记下倒地，死亡、坠机、航行和起降记得更准；UEC 收支记在本机，只在这台电脑上，不上传（即将加入）',
      '有开启后才会出现的隐藏成就',
    ],
    onboardingBenefits: [
      '量子航行时，浮层显示倒计时',
      '游戏记录更准：能记下倒地，死亡和坠机判定更准（即将加入）',
      '有开启后才会出现的隐藏成就',
    ],
    worksWithout: '不开也能用：在线状态、房间、浮层和现有成就照常靠游戏日志工作。',
    connected: '已开启，正在读取',
    connecting: '正在连接…',
    stale: '暂时没有新数据，先用游戏日志',
    passphraseChanged: '游戏里换了新口令，正在重新读取',
    serviceOff: '未开启，现在只用游戏日志',
    gameNotRunning: '游戏未运行',
    howTitle: '在游戏里开启',
    steps: ['进入游戏后打开「选项」', '选「通讯、FOIP、VR 与头部追踪」', '把「游戏遥测」设为「是」，马上生效'],
    menuPath: ['选项', '通讯、FOIP、VR 与头部追踪', '游戏遥测：是'],
    keepOff: '口令不用复制，星海舰桥会自动读取。发送操作的那个开关保持关闭，星海舰桥不会向游戏发送任何操作。',
    shotOff: '截图 1：这一页，游戏遥测为「否」（框出分页名和游戏遥测这一行）',
    shotOn: '截图 2：改成「是」之后（高亮游戏遥测，标出发送操作的开关保持「否」）',
    readsTitle: '数据怎么用',
    reads: [
      '只连接本机，只读取，不向游戏发送任何操作',
      '口令从游戏档案中读取，只在本机使用，不保存',
      '遥测数据只留在这台电脑上；只上传成就是否解锁，可以在上面关掉',
    ],
    independence: '游戏遥测由 Cloud Imperium 提供。星海舰桥是独立项目，未获其认可或支持。',
    onboardingTitle: '开启游戏遥测',
    showHow: '查看开启方法',
    later: '以后再说',
    lockedLine: '在游戏里开启遥测后可用',
    needsTelemetry: '需要开启游戏遥测',
    hintTitle: '游戏遥测未开启',
    hintBody: '游戏遥测未开启',
    optionsTitle: '选项',
    achievementsSwitch: '用游戏遥测判定成就',
    achievementsHint: '关掉后，需要遥测的成就不会出现，也不会解锁；已经获得的不受影响',
    hintSwitch: '游戏内提示',
    hintSwitchHint: '遥测没开时，在面罩上提示一次',
    homeTitle: '开启游戏遥测（推荐）',
    homeBody: '量子航行能看到还要多久到，还有开启后才会出现的隐藏成就。',
    close: '关闭，不再提示',
    benefitsTitle: '开启后能得到',
  );

  static const _zhHant = GameTelemetryCopy._(
    title: '遊戲遙測',
    recommended: '推薦開啟',
    openPanel: '打開遙測面板',
    lead: '開啟後可以帶來多項提升：量子航行能看到還要多久到，遊戲紀錄更準，還有開啟後才會出現的隱藏成就。',
    benefits: [
      '量子航行時，浮層顯示倒數計時',
      '浮層：依走路、駕駛、砲塔、採礦等場景切換內容，能顯示飛船速度、燃料、護盾、船體和所在地（即將加入）',
      '遊戲紀錄：能記下倒地，死亡、墜機、航行和起降記得更準；UEC 收支記在本機，只在這台電腦上，不上傳（即將加入）',
      '有開啟後才會出現的隱藏成就',
    ],
    onboardingBenefits: [
      '量子航行時，浮層顯示倒數計時',
      '遊戲紀錄更準：能記下倒地，死亡和墜機判定更準（即將加入）',
      '有開啟後才會出現的隱藏成就',
    ],
    worksWithout: '不開也能用：上線狀態、房間、浮層和現有成就照常靠遊戲日誌運作。',
    connected: '已開啟，正在讀取',
    connecting: '正在連線…',
    stale: '暫時沒有新資料，先用遊戲日誌',
    passphraseChanged: '遊戲裡換了新口令，正在重新讀取',
    serviceOff: '未開啟，現在只用遊戲日誌',
    gameNotRunning: '遊戲未執行',
    howTitle: '在遊戲裡開啟',
    steps: ['進入遊戲後打開「選項」', '選「通訊、FOIP、VR 與頭部追蹤」', '把「遊戲遙測」設為「是」，立即生效'],
    menuPath: ['選項', '通訊、FOIP、VR 與頭部追蹤', '遊戲遙測：是'],
    keepOff: '口令不用複製，星海艦橋會自動讀取。傳送操作的那個開關保持關閉，星海艦橋不會向遊戲傳送任何操作。',
    shotOff: '截圖 1：這一頁，遊戲遙測為「否」（框出分頁名和遊戲遙測這一行）',
    shotOn: '截圖 2：改成「是」之後（標亮遊戲遙測，標出傳送操作的開關保持「否」）',
    readsTitle: '資料怎麼用',
    reads: [
      '只連線本機，只讀取，不向遊戲傳送任何操作',
      '口令從遊戲檔案中讀取，只在本機使用，不保存',
      '遙測資料只留在這台電腦上；只上傳成就是否解鎖，可以在上面關閉',
    ],
    independence: '遊戲遙測由 Cloud Imperium 提供。星海艦橋是獨立專案，未獲其認可或支援。',
    onboardingTitle: '開啟遊戲遙測',
    showHow: '查看開啟方法',
    later: '以後再說',
    lockedLine: '在遊戲裡開啟遙測後可用',
    needsTelemetry: '需要開啟遊戲遙測',
    hintTitle: '遊戲遙測未開啟',
    hintBody: '遊戲遙測未開啟',
    optionsTitle: '選項',
    achievementsSwitch: '用遊戲遙測判定成就',
    achievementsHint: '關掉後，需要遙測的成就不會出現，也不會解鎖；已經獲得的不受影響',
    hintSwitch: '遊戲內提示',
    hintSwitchHint: '遙測沒開時，在面罩上提示一次',
    homeTitle: '開啟遊戲遙測（推薦）',
    homeBody: '量子航行能看到還要多久到，還有開啟後才會出現的隱藏成就。',
    close: '關閉，不再提示',
    benefitsTitle: '開啟後能得到',
  );

  static const _en = GameTelemetryCopy._(
    title: 'Game telemetry',
    recommended: 'Recommended',
    openPanel: 'Open telemetry panel',
    lead: 'Turning it on brings several improvements: see how long a quantum jump has left, more accurate game records, and a hidden achievement that only appears with telemetry on.',
    benefits: [
      'During quantum travel, the overlay shows a countdown',
      'Overlay: content that changes for walking, piloting, turrets, mining and more, plus ship speed, fuel, shields, hull and your location (coming soon)',
      'Game records: downed is recorded, and deaths, crashes, trips and landings are more accurate; a UEC ledger kept on this PC only, never uploaded (coming soon)',
      'A hidden achievement that only appears with telemetry on',
    ],
    onboardingBenefits: [
      'During quantum travel, the overlay shows a countdown',
      'More accurate records: downed is recorded, deaths and crashes are judged better (coming soon)',
      'A hidden achievement that only appears with telemetry on',
    ],
    worksWithout: 'Works without it: online status, rooms, the overlay and current achievements keep working from the game log.',
    connected: 'On, reading',
    connecting: 'Connecting…',
    stale: 'No new data for now; using the game log',
    passphraseChanged: 'The game has a new passphrase; reading it again',
    serviceOff: 'Off; using the game log only',
    gameNotRunning: 'The game is not running',
    howTitle: 'Turn it on in the game',
    steps: ['In the game, open Options', 'Select Comms, FOIP, VR & Head Tracking', 'Set Game Telemetry to Yes; it starts at once'],
    menuPath: ['Options', 'Comms, FOIP, VR & Head Tracking', 'Game Telemetry: Yes'],
    keepOff: 'No need to copy the passphrase; StarBridge reads it. Leave Game Telemetry Actions off: StarBridge never sends anything to the game.',
    shotOff: 'Screenshot 1: this page with Game Telemetry set to No (frame the tab and the Game Telemetry row)',
    shotOn: 'Screenshot 2: after setting it to Yes (highlight Game Telemetry; mark Game Telemetry Actions as left on No)',
    readsTitle: 'How the data is used',
    reads: [
      'Connects only on this PC, reads only, never sends anything to the game',
      'Reads the passphrase from the game profile, uses it only on this PC and never saves it',
      'Telemetry stays on this PC; only whether an achievement unlocked is uploaded, and you can turn that off above',
    ],
    independence: 'Game telemetry is provided by Cloud Imperium. StarBridge is an independent project, not endorsed or supported by them.',
    onboardingTitle: 'Turn on game telemetry',
    showHow: 'How to turn it on',
    later: 'Later',
    lockedLine: 'Available after you turn on telemetry in the game',
    needsTelemetry: 'Needs game telemetry',
    hintTitle: 'Game telemetry is off',
    hintBody: 'Telemetry off',
    optionsTitle: 'Options',
    achievementsSwitch: 'Use game telemetry for achievements',
    achievementsHint: 'When off, achievements that need telemetry do not appear or unlock; ones you already have are not affected',
    hintSwitch: 'In-game hint',
    hintSwitchHint: 'While telemetry is off, show a hint on the visor once',
    homeTitle: 'Turn on game telemetry (recommended)',
    homeBody: 'See how long a quantum jump has left; there is also a hidden achievement that only appears with telemetry on.',
    close: 'Close and do not show again',
    benefitsTitle: 'What you get',
  );
}
