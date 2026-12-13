import '../../app/localization/app_strings.dart';
import '../points_shop/points_shop_models.dart';
import '../points_shop/points_shop_presentation.dart';
import 'notification_inbox_controller.dart';

/// Title and body of a local "points arrived" notice, labelled like the
/// shop's records so 成就 / 旅程里程碑 / 今日签 read the same everywhere.
(String, String) pointsNoticeCopy(AppStrings strings, InboxItem item) {
  final points = item.points!;
  final entry = PointsEntry(
    entryId: points.entryId,
    kind: points.kind,
    sourceKey: points.sourceKey,
    delta: points.delta,
    balanceAfter: points.balanceAfter,
    createdAt: item.created,
  );
  return (
    pointsText(strings, 'noticeTitle', {
      'delta': formatPointsDelta(points.delta),
    }),
    pointsText(strings, 'noticeBody', {
      'source': pointsEntryLabel(entry, strings),
      'balance': formatPoints(points.balanceAfter),
    }),
  );
}
