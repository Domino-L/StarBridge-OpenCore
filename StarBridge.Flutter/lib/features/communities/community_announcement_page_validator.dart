import 'community_announcements_port.dart';

final class CommunityAnnouncementPageValidator {
  static void validate(
    CommunityAnnouncementsPage next, {
    required String targetRef,
    required CommunityAnnouncementsPage? previous,
    required bool more,
    required int minimumRevision,
  }) {
    if (next.targetRef != targetRef ||
        next.offset != (more ? previous!.next! : 0) ||
        next.revision < minimumRevision ||
        previous != null && next.revision < previous.revision ||
        more &&
            (next.revision != previous!.revision ||
                next.current?.announcementRef !=
                    previous.current?.announcementRef ||
                next.totalHistoryCount != previous.totalHistoryCount)) {
      throw const FormatException();
    }
  }
}
