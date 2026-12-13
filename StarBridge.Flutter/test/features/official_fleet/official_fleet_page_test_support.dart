import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/bootstrap/starbridge_app.dart';
import 'package:starbridge_flutter/app/composition/app_composition.dart';
import 'package:starbridge_flutter/features/account/in_memory_account_adapter.dart';
import 'package:starbridge_flutter/features/common/organization_communication_port.dart';
import 'package:starbridge_flutter/features/communities/community_ships_port.dart';
import 'package:starbridge_flutter/features/official_fleet/in_memory_official_fleet_adapter.dart';
import 'package:starbridge_flutter/features/official_fleet/in_memory_official_fleet_members_adapter.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_members_models.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_members_port.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_overview_port.dart';
import 'package:starbridge_flutter/features/official_fleet/unavailable_official_fleet_overview_adapter.dart';
import 'package:starbridge_flutter/platform/window/in_memory_window_chrome.dart';

import '../communities/community_ships_test.dart' show shipRow;

ScrollPosition memberScroll(WidgetTester tester) {
  final rows = find.byKey(const Key('official-fleet-members-rows'));
  final vertical = find.byWidgetPredicate(
    (widget) =>
        widget is Scrollable &&
        axisDirectionToAxis(widget.axisDirection) == Axis.vertical,
  );
  expect(
    find.descendant(of: rows, matching: vertical),
    findsNothing,
    reason: 'Member rows must not create a nested scrolling viewport',
  );
  final owner = find.ancestor(of: rows, matching: vertical);
  expect(owner, findsOneWidget);
  return tester.state<ScrollableState>(owner).position;
}

Future<void> pumpFleetShell(
  WidgetTester tester, {
  InMemoryOfficialFleetAdapter? fleet,
  OfficialFleetMembersPort? members,
  OfficialFleetOverviewPort? overview,
  CommunityShipsPort? sharedShips,
  Size size = const Size(1280, 800),
  bool signedIn = true,
  void Function(AppComposition)? configure,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final composition = AppComposition.forTest(
    windowChrome: InMemoryWindowChrome(),
    accountPort: InMemoryAccountAdapter.forReview(
      signedIn ? AccountReviewState.signedIn : AccountReviewState.signedOut,
    ),
    officialFleetPort:
        fleet ?? InMemoryOfficialFleetAdapter.forReview(signedIn: signedIn),
    officialFleetMembersPort:
        members ?? InMemoryOfficialFleetMembersAdapter.forReview(),
    officialFleetOverviewPort:
        overview ?? UnavailableOfficialFleetOverviewAdapter(),
    officialFleetSharedShipsPort: sharedShips,
    officialFleetCommunicationFactory: sharedShips == null
        ? null
        : (_) => _WorkspaceContext(),
  );
  configure?.call(composition);
  await tester.pumpWidget(StarBridgeApp(composition: composition));
  await tester.pumpAndSettle();
}

class PartialMembersPort implements OfficialFleetMembersPort {
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<OfficialFleetMemberDirectorySnapshot> read(
    OfficialFleetMemberDirectoryQuery query,
  ) async => OfficialFleetMemberDirectorySnapshot.available(
    query: query,
    members: const [],
    totalCount: null,
    onlineCount: null,
    inGameCount: null,
    totalPages: null,
    coverage: OfficialFleetRosterCoverage.scmRegisteredMembers,
  );
  @override
  Future<void> close() async {}
}

class FailingSearchPort implements OfficialFleetMembersPort {
  bool fail = true;
  final queries = <OfficialFleetMemberDirectoryQuery>[];
  final delegate = InMemoryOfficialFleetMembersAdapter.forReview();
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<OfficialFleetMemberDirectorySnapshot> read(
    OfficialFleetMemberDirectoryQuery query,
  ) async {
    queries.add(query);
    if (fail && query.search == 'temporary') {
      throw StateError('Transient source failure');
    }
    return delegate.read(query);
  }

  @override
  Future<void> close() async {}
}

// Synthetic authorized public projection only, through the real production
// shared port and parser. Never used by default production composition.
class SharedShips implements CommunityShipsPort {
  final targets = <String>[];
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  bool get shipsAvailable => true;
  @override
  Future<CommunityShipsPage> readShips(
    String targetRef, {
    int offset = 0,
    String? revision,
    CommunityShipQuery? query,
  }) async {
    targets.add(targetRef);
    return CommunityShipsPage.parse({
      'schemaVersion': 1,
      'queryVersion': 2,
      'query': query!.toPayload(),
      'targetRef': targetRef,
      'revision': 'b' * 64,
      'offset': offset,
      'next': null,
      'totalCount': 3,
      'matchedCount': 3,
      'ships': [
        for (var i = 1; i <= 3; i++)
          {
            ...shipRow(),
            'shipRef': i.toRadixString(16).padLeft(32, '0'),
            'displayName': 'Synthetic shared ship $i',
            'ownerCallsign': 'Synthetic holder $i',
            'ownerHasAvatar': false,
            'hasCustomImage': false,
            'ownerOnline': false,
            'ownerLiveStatus': 'Unknown',
            'catalogPriceUsd': '175',
          },
      ],
    });
  }
}

class _WorkspaceContext extends Fake implements OrganizationCommunicationPort {
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  bool get chatAvailable => false;
  @override
  bool get announcementsAvailable => false;
  @override
  Future<OrganizationCommunicationContext> open() async =>
      OrganizationCommunicationContext('a' * 32, 'ASTER');
  @override
  Future<void> close() async {}
}
