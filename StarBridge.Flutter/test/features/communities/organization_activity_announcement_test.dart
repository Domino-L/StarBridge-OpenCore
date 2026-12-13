import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/common/organization_activity_announcements.dart';
import 'package:starbridge_flutter/features/common/organization_activity_page.dart';
import 'package:starbridge_flutter/features/communities/community_announcement_entry.dart';
import 'package:starbridge_flutter/features/communities/community_announcements_controller.dart';
import 'package:starbridge_flutter/features/official_fleet/bridge_official_fleet_communication_adapter.dart';

import '../../_support/organization_activity_wire.dart';
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show size;
import 'community_announcements_test.dart'
    show announcementAuthor, announcementPage, announcementRow, target;

void main() {
  testWidgets(
    'fleet announcement times out, recovers and keeps its action spacing',
    (tester) async {
      size(tester, const Size(1280, 700));
      const source = 'officialFleet:7';
      final wire = ActivityWire();
      wire.session.acceptHostCapabilities([
        ...wire.session.hostCapabilities,
        'officialFleet.communication',
      ]);
      final requests = wire.requests.where(
        (request) =>
            request.name == 'officialFleet.communication' &&
            request.payload['action'] == 'announcements',
      );
      final page = {
        ...announcementPage(),
        'canManage': false,
        'current': {
          ...announcementRow(),
          'author': announcementAuthor(hasAvatar: false),
          'editor': announcementAuthor(hasAvatar: false),
        },
      };
      wire.other = (request) {
        if (request.name != 'officialFleet.communication' ||
            request.payload['action'] != 'open') {
          return;
        }
        wire.reply(request, {
          'sourceRef': source,
          'targetRef': target,
          'name': 'Fixture fleet',
          'announcementsAvailable': true,
          'chatAvailable': false,
          'chatSendAvailable': false,
          'readReceiptsAvailable': false,
        });
      };
      final port = createOfficialFleetCommunicationAdapter(
        wire.session,
        source,
      );
      await port.open();
      final model = CommunityAnnouncementsController(port, target);
      addTearDown(model.dispose);
      final rally = find.byKey(const Key('fixture-rally'));
      final publish = find.byKey(const Key('fixture-publish'));
      const loadingText = '正在读取公告…';
      final loading = find.text(loadingText);
      final error = find.byKey(const Key('activity-announcement-read-error'));
      final refresh = find.byKey(const Key('announcement-entry-refresh'));
      await tester.pumpWidget(
        scopedApp(
          activityAnnouncements(
            CommunityAnnouncementEntry(
              port: port,
              targetRef: target,
              controller: model,
            ),
            (announcement, history, _, feedback) => OrganizationActivityPage(
              title: 'Fixture fleet',
              announcement: announcement,
              history: history,
              announcementReadFeedback: feedback,
              // Supply visible controls in both states to exercise the stage
              // layout independently of fleet write permissions.
              rallyStart: TextButton(
                key: const Key('fixture-rally'),
                onPressed: () {},
                child: const Text('召集在线成员'),
              ),
              announcementAction: TextButton(
                key: const Key('fixture-publish'),
                onPressed: () {},
                child: const Text('发布新公告'),
              ),
            ),
          ),
          InteractionSuite.standard,
        ),
      );
      // The shared entry starts its read after mounting. Settle the initial
      // frames and verify that the fake host has received the announcement read.
      await tester.pumpAndSettle();
      expect(requests, hasLength(1));
      expect(loading, findsOneWidget);

      void expectGaps(Finder feedback) {
        final feedbackRect = tester.getRect(feedback);
        final rallyRect = tester.getRect(rally);
        final publishRect = tester.getRect(publish);
        expect(rallyRect.top - feedbackRect.bottom, greaterThanOrEqualTo(12));
        expect(publishRect.top - rallyRect.bottom, greaterThanOrEqualTo(12));
      }

      expectGaps(loading);
      await tester.pump(const Duration(seconds: 14));
      expect(loading, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1100));
      await tester.pump();
      expect(loading, findsNothing);
      expect(error, findsOneWidget);
      expect(find.text('公告暂时无法读取，请刷新重试。'), findsOneWidget);
      expect(find.text('刷新公告'), findsOneWidget);
      expectGaps(error);

      await tester.pump(const Duration(seconds: 6));
      expect(requests, hasLength(2));
      expect(error, findsOneWidget);
      expect(refresh, findsOneWidget);
      expect(loading, findsNothing);
      expectGaps(error);

      wire.reply(requests.last, page);
      await tester.pump();
      expect(find.text('Announcement'), findsOneWidget);
      expect(error, findsNothing);
      expect(refresh, findsNothing);

      await tester.pump(const Duration(seconds: 10));
      expect(requests, hasLength(3));
      expect(loading, findsNothing);
      expect(find.text('Announcement'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 15100));
      await tester.pump();
      expect(error, findsOneWidget);
      await tester.tap(refresh);
      await tester.pump();
      expect(requests, hasLength(4));
      expect(loading, findsOneWidget);
      expect(error, findsNothing);
      expectGaps(loading);
      wire.reply(requests.last, page);
      await tester.pump();
      expect(find.text('Announcement'), findsOneWidget);
      expect(error, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await port.close();
        await wire.session.close();
      });
    },
  );
}
