import '../../design_system/appearance/appearance_layers.dart';
import '../../design_system/appearance/holiday_calendar.dart';

/// 主引擎算出现在的节日，随显示设置传给菜单浮层。
String? menuHolidayId({
  required bool enabled,
  required DateTime now,
  HolidayCalendar? calendar,
}) {
  final preview = menuHolidayPreview;
  if (preview != null) return preview;
  return enabled
      ? (calendar ?? BuiltInHolidayCalendar()).activeOn(now)?.id
      : null;
}

/// 调试预览（STARBRIDGE_HOLIDAY_PREVIEW）：主窗口预览某个节日时，托盘快捷卡和菜单浮层
/// 一起跟着，不看日期也不看开关。只在本次运行有效；正常运行为 null。
String? menuHolidayPreview;

/// 浮层引擎的外观层。浮层的主题不读这一层，所以这里只换星标，配色和平时一样。
AppearanceLayers menuAppearanceLayers(String? holidayId) {
  for (final theme in BuiltInHolidayCalendar().themes) {
    if (theme.id == holidayId) return AppearanceLayers(holiday: theme);
  }
  return AppearanceLayers.standard;
}
