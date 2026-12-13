import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/common/organization_announcement_day.dart';
import 'package:starbridge_flutter/features/common/organization_announcement_management_port.dart';
import 'package:starbridge_flutter/features/common/organization_announcement_related_days.dart';

void main() {
  group('announcement days from the Host (D520)', () {
    test('reads days and falls back to the title without a note', () {
      final days = parseAnnouncementDays([
        {
          'announcementId': 'a1',
          'startsOn': '2030-01-02',
          'endsOn': '2030-01-04',
          'label': null,
          'title': '舰船共享延长',
        },
        {
          'announcementId': 'a2',
          'startsOn': '2030-01-10',
          'endsOn': null,
          'label': '大战役',
          'title': '周末活动',
        },
      ]);
      expect(days, hasLength(2));
      expect(days.first.text, '舰船共享延长');
      expect(days.first.days, hasLength(3));
      expect(days.last.text, '大战役');
      expect(days.last.days.single, DateTime(2030, 1, 10));
    });

    test(
      'a missing field or any bad entry leaves the calendar without them',
      () {
        expect(parseAnnouncementDays(null), isEmpty);
        for (final bad in [
          {'announcementId': 'a', 'startsOn': '2030-02-30', 'title': 't'},
          {
            'announcementId': 'a',
            'startsOn': '2030-01-05',
            'endsOn': '2030-01-04',
            'title': 't',
          },
          {'announcementId': '', 'startsOn': '2030-01-05', 'title': 't'},
          {'announcementId': 'a', 'startsOn': '2030-01-05', 'title': ' '},
          {
            'announcementId': 'a',
            'startsOn': '2030-01-05',
            'title': 't',
            'label': 3,
          },
        ]) {
          expect(parseAnnouncementDays([bad]), isEmpty, reason: '$bad');
        }
        expect(
          parseAnnouncementDays([
            for (var i = 0; i < 51; i++)
              {'announcementId': '$i', 'startsOn': '2030-01-05', 'title': 't'},
          ]),
          isEmpty,
        );
      },
    );
  });

  group('related days on main fleet announcements (D520)', () {
    OrganizationAnnouncementIntent intent(
      String action, {
      AnnouncementRelatedDays? days,
      bool clear = false,
    }) => OrganizationAnnouncementIntent(
      sourceRef: 'officialFleet:7',
      editRef: 'e' * 32,
      requestId: 'c' * 32,
      action: action,
      announcementRef: action == 'publish' ? null : 'a' * 32,
      title: action == 'withdraw' ? null : '标题',
      content: action == 'withdraw' ? null : '正文',
      relatedDays: days,
      clearRelatedDays: clear,
    );

    test('publish carries the days; edit can clear them; the menu relay reads both', () {
      final days = AnnouncementRelatedDays(
        startsOn: DateTime(2030, 1, 2),
        endsOn: DateTime(2030, 1, 4),
        label: ' 训练周 ',
      );
      final publish = intent('publish', days: days).toPayload();
      expect(publish['relatedDays'], {
        'startsOn': '2030-01-02',
        'endsOn': '2030-01-04',
        'label': '训练周',
      });
      final cleared = intent('edit', clear: true).toPayload();
      expect(cleared.containsKey('relatedDays'), isTrue);
      expect(cleared['relatedDays'], isNull);
      expect(intent('edit').toPayload().containsKey('relatedDays'), isFalse);

      final relayed = OrganizationAnnouncementIntent.parse(publish);
      expect(relayed.relatedDays?.summary, '1月2日–1月4日');
      expect(
        OrganizationAnnouncementIntent.parse(cleared).clearRelatedDays,
        isTrue,
      );
    });

    test('withdraw never carries days and spans stay within 31 days', () {
      expect(
        () => intent(
          'withdraw',
          days: AnnouncementRelatedDays(startsOn: DateTime(2030)),
        ),
        throwsFormatException,
      );
      expect(() => intent('publish', clear: true), throwsFormatException);
      expect(
        () => AnnouncementRelatedDays(
          startsOn: DateTime(2030, 1, 1),
          endsOn: DateTime(2030, 2, 1),
        ),
        throwsFormatException,
      );
      expect(
        () =>
            AnnouncementRelatedDays(startsOn: DateTime(2030), label: '字' * 41),
        throwsFormatException,
      );
    });

    test('the manage receipt may say what happened to the days', () {
      final sent = intent('publish');
      final receipt = OrganizationAnnouncementOutcome.parseManage({
        'schemaVersion': 1,
        'sourceRef': sent.sourceRef,
        'editRef': sent.editRef,
        'requestId': sent.requestId,
        'action': 'publish',
        'status': 'accepted',
        'revision': 3,
        'relatedDays': 'failed',
      }, sent);
      expect(receipt.relatedDays, 'failed');
      expect(
        () => OrganizationAnnouncementOutcome.parseManage({
          'schemaVersion': 1,
          'sourceRef': sent.sourceRef,
          'editRef': sent.editRef,
          'requestId': sent.requestId,
          'action': 'publish',
          'status': 'accepted',
          'revision': 3,
          'relatedDays': 'maybe',
        }, sent),
        throwsFormatException,
      );
    });
  });
}
