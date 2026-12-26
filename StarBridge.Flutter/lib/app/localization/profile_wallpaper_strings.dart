// Shared keys for the three supported languages.
const profileWallpaperCopy = <String, (String, String, String)>{
  'profile.wallpaper.all': ('全部', '全部', 'All'),
  'profile.wallpaper.redeemable': ('可兑换', '可兌換', 'Redeemable'),
  'profile.wallpaper.active': ('使用中', '使用中', 'In use'),
  'profile.wallpaper.expand': ('展开', '展開', 'Expand'),
  'profile.wallpaper.collapse': ('收起', '收起', 'Collapse'),
  'profile.wallpaper.storage': ('个人页背景', '個人頁背景', 'Profile wallpapers'),
  'profile.wallpaper.keep': (
    '保留正在使用的背景套装',
    '保留使用中的背景套裝',
    'Keeps the wallpaper pack in use',
  ),
  'profile.wallpaper.clearCache': ('清除', '清除', 'Clear'),
  'profile.wallpaper.pendingChoice': (
    '已选择，准备好后自动换上',
    '已選擇，準備好後自動換上',
    'Selected. Applies when ready.',
  ),
  'profile.wallpaper.groupDownloading': ('正在下载', '正在下載', 'Downloading'),
  'profile.wallpaper.groupFailed': ('下载失败', '下載失敗', 'Download failed'),
  'profile.wallpaper.networkError': (
    '网络连接失败',
    '網路連線失敗',
    'Network connection failed',
  ),
  'profile.wallpaper.storageError': (
    '无法写入磁盘',
    '無法寫入磁碟',
    'Could not write to disk',
  ),
  'profile.wallpaper.noDownloads': (
    '还没有下载的背景',
    '還沒有下載的背景',
    'No wallpapers downloaded yet',
  ),
  'profile.wallpaper.back': ('返回选图', '返回選圖', 'Back to wallpapers'),
  'profile.wallpaper.empty': (
    '没有符合条件的背景',
    '沒有符合條件的背景',
    'No matching wallpapers',
  ),
  'profile.wallpaper.reset': (
    '这张背景现在要在兑换商店兑换，已换回默认背景。',
    '這張背景現在要在兌換商店兌換，已換回預設背景。',
    'This background now needs to be redeemed in the points shop, so it has been switched back to the default.',
  ),
  'profile.wallpaper.openShop': ('去商店', '去商店', 'Open shop'),
  'profile.wallpaper.settings': ('背景下载', '背景下載', 'Wallpaper downloads'),
  'profile.wallpaper.settingsHint': (
    '自动模式会选择较快的下载线路。',
    '自動模式會選擇較快的下載線路。',
    'Automatic mode selects the faster download route.',
  ),
  'profile.wallpaper.route': ('下载线路', '下載線路', 'Download route'),
  'profile.wallpaper.auto': ('自动', '自動', 'Automatic'),
  'profile.wallpaper.hk': ('香港', '香港', 'Hong Kong'),
  'profile.wallpaper.jp': ('日本', '日本', 'Japan'),
  'profile.wallpaper.jpRetired': (
    '日本线路已停用',
    '日本線路已停用',
    'The Japan line is retired',
  ),
  'profile.wallpaper.noSites': (
    '此版本不提供背景下载',
    '此版本不提供背景下載',
    'This build has no wallpaper downloads',
  ),
  'profile.wallpaper.autoPack': (
    '解锁后自动下载整包',
    '解鎖後自動下載整包',
    'Automatically download newly unlocked packs',
  ),
  'profile.wallpaper.other': ('其他', '其他', 'Other'),
  'profile.wallpaper.freePack': ('免费背景', '免費背景', 'Free wallpapers'),
  'profile.wallpaper.decorations': ('装饰', '裝飾', 'Decorations'),
  'profile.wallpaper.use': ('使用', '使用', 'Use'),
  'profile.wallpaper.download': ('下载', '下載', 'Download'),
  'profile.wallpaper.deleteSelected': ('删除所选', '刪除所選', 'Delete selected'),
  'profile.wallpaper.delete': ('删除', '刪除', 'Delete'),
  'profile.wallpaper.unlockedDownload': (
    '已解锁，点下载',
    '已解鎖，點下載',
    'Unlocked, tap Download',
  ),
  // D58 (user 11-23): the 182 newer pack pictures are official CIG releases.
  'legal.cigOfficial.title': ('图片来源', '圖片來源', 'Image source'),
  'legal.cigOfficial.notice': (
    '图片来自 Cloud Imperium Games 官方发布，版权归 CIG。',
    '圖片來自 Cloud Imperium Games 官方發佈，版權歸 CIG。',
    'Images from official Cloud Imperium Games releases. Copyright CIG.',
  ),
  // D604: corner credit and ownership line for official pictures.
  'profile.wallpaper.credit': (
    '© CIG · RSI 官网',
    '© CIG · RSI 官網',
    '© CIG · RSI website',
  ),
  'profile.wallpaper.disclaimer': (
    '图片版权归 Cloud Imperium Rights。本应用不是 CIG 官方作品，未获其认可或背书。',
    '圖片版權歸 Cloud Imperium Rights。本應用不是 CIG 官方作品，未獲其認可或背書。',
    'Images © Cloud Imperium Rights. This app is not an official CIG product and is not endorsed by CIG.',
  ),
  'profile.wallpaper.downloaded': ('已下载', '已下載', 'Downloaded'),
  'profile.wallpaper.inUse': ('正在使用', '正在使用', 'In use'),
  'profile.wallpaper.locked': (
    '这张背景还没解锁',
    '這張背景還沒解鎖',
    'This wallpaper is still locked',
  ),
  'profile.wallpaper.redeemSet': (
    '在兑换商店兑换「{name}」可用',
    '在兌換商店兌換「{name}」可用',
    'Redeem “{name}” in the points shop to use this background.',
  ),
  'profile.wallpaper.redeem': (
    '在兑换商店兑换后可用',
    '在兌換商店兌換後可用',
    'Redeem in the points shop to use this background.',
  ),
  'profile.wallpaper.unavailable': ('暂不提供', '暫不提供', 'Currently unavailable'),
  'profile.wallpaper.goToShop': ('去兑换商店', '去兌換商店', 'Go to points shop'),
  'profile.wallpaper.unlocked': (
    '新背景已解锁：{packs}',
    '新背景已解鎖：{packs}',
    'New wallpapers unlocked: {packs}',
  ),
  'profile.wallpaper.openDownloadStatus': (
    '背景原图还未就绪。打开装饰查看下载状态。',
    '背景原圖還未就緒。開啟裝飾查看下載狀態。',
    'The full-size wallpaper is not ready. Open Decorations to check the download.',
  ),
  'profile.wallpaper.failed': (
    '原图下载失败，点此重试。',
    '原圖下載失敗，點此重試。',
    'The full-size image failed to download. Select to retry.',
  ),
  'profile.wallpaper.diskFull': (
    '磁盘空间不足，背景原图暂时无法下载（还需要约 {mb} MB）',
    '磁碟空間不足，背景原圖暫時無法下載（還需要約 {mb} MB）',
    'There is not enough disk space to download the full-size wallpaper (about {mb} MB more is needed).',
  ),
  'profile.wallpaper.clear': (
    '去清理已下载的背景包',
    '去清理已下載的背景包',
    'Manage downloaded wallpaper packs',
  ),
  'profile.wallpaper.verifyFailed': (
    '这张背景的文件校验未通过，已暂停下载。',
    '這張背景的檔案驗證未通過，已暫停下載。',
    'This wallpaper failed verification. Its download is paused.',
  ),
  'profile.wallpaper.manualUnavailable': (
    '所选下载线路暂时不可用，可以改回自动。',
    '所選下載線路暫時無法使用，可以改回自動。',
    'The selected download route is temporarily unavailable. You can switch back to Automatic.',
  ),
  'profile.wallpaper.operationFailed': (
    '暂时无法完成，请重试。',
    '暫時無法完成，請重試。',
    'Could not complete the operation. Try again.',
  ),
  'profile.wallpaper.allPacks': ('显示所有背景包', '顯示所有背景包', 'Show all packs'),
  'profile.wallpaper.selected': ('已选择，等待保存', '已選擇，等待儲存', 'Selected for saving'),
  'profile.wallpaper.retry': ('重试', '重試', 'Retry'),
  // One source failing never blanks the decoration panel (user 11-23).
  'profile.wallpaper.packsUnavailable': (
    '背景包暂时无法下载，先列出内置背景。',
    '背景包暫時無法下載，先列出內建背景。',
    'Wallpaper packs are unavailable right now. Built-in wallpapers are listed below.',
  ),
  'profile.wallpaper.packsComing': (
    '背景包会在正式版提供，先列出内置背景。',
    '背景包會在正式版提供，先列出內建背景。',
    'Wallpaper packs come with the full release. Built-in wallpapers are listed below.',
  ),
  'profile.wallpaper.unlocksUnavailable': (
    '解锁记录暂时读不到，已解锁的背景可能显示为锁住。',
    '解鎖記錄暫時讀不到，已解鎖的背景可能顯示為鎖住。',
    'Unlock records are unavailable right now. Unlocked wallpapers may show as locked.',
  ),
  'profile.wallpaper.onThisPc': ('本机已有', '本機已有', 'On this PC'),
};

String? profileWallpaperFailureKey(String? code) => switch (code) {
  'wallpaper.disk_full' => 'profile.wallpaper.diskFull',
  'wallpaper.integrity' => 'profile.wallpaper.verifyFailed',
  'wallpaper.manual_unavailable' => 'profile.wallpaper.manualUnavailable',
  null => null,
  _ => 'profile.wallpaper.failed',
};
