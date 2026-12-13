import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/product_features.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/features/common/organization_activity_reader.dart';
import 'package:starbridge_flutter/features/common/organization_activity_time.dart';
import 'package:starbridge_flutter/features/common/organization_poll.dart';
import 'package:starbridge_flutter/features/common/organization_poll_actions.dart';
import 'package:starbridge_flutter/features/common/organization_poll_compose.dart';
import 'package:starbridge_flutter/features/common/organization_poll_view.dart';

import '../../_support/restricted_files.dart';
import '../../_support/organization_activity_wire.dart';
import '../../_support/organization_poll_fixture.dart';
import '../../design_system/interaction/interaction_batch3i_test.dart'
    show scopedApp;
import '../friends/social_layout_test.dart' show loadFonts, size;

void main() {
  const boundary = Key('poll-golden-boundary');
  final mode = menuOverlayEnabled ? 'menu-enabled' : 'menu-disabled';
  final previewTime = DateTime.utc(2030, 1, 4, 12);
  setUpAll(loadFonts);

  testWidgets('poll countdown display honors injected and local clocks', (
    tester,
  ) async {
    final closes = DateTime.utc(2030, 1, 4, 12);
    final poll = OrganizationPoll.fromWire({
      ...pollFixture(closesAt: closes),
      'status': 'OPEN',
    });
    Future<void> pump(Duration? offset) async {
      final view = OrganizationPollView(
        poll: poll,
        now: closes.subtract(const Duration(hours: 1)),
      );
      await tester.pumpWidget(
        scopedApp(
          SingleChildScrollView(
            child: offset == null
                ? view
                : OrganizationActivityTime(offset: offset, child: view),
          ),
          InteractionSuite.standard,
          reduce: true,
        ),
      );
      await tester.pumpAndSettle();
    }

    await pump(const Duration(hours: 8));
    expect(find.textContaining('20:00 截止', findRichText: true), findsWidgets);
    await pump(const Duration(hours: -6));
    expect(find.textContaining('06:00 截止', findRichText: true), findsWidgets);
    await pump(null);
    expect(
      find.textContaining(
        '${pollClock(closes.toLocal())} 截止',
        findRichText: true,
      ),
      findsWidgets,
    );
  });

  for (final width in [1600, 1100, 760]) {
    for (final count in [2, 4, 6]) {
      for (final shelf in [false, true]) {
        final place = shelf ? 'shelf' : 'stage';
        final name = 'poll-$mode-$width-$place-$count';
        final golden = 'goldens/$name.png';
        restrictedTestWidgets(name, (tester) async {
          size(tester, Size(width.toDouble(), 800));
          await tester.pumpWidget(
            scopedApp(
              RepaintBoundary(
                key: boundary,
                child: Center(
                  child: SizedBox(
                    width: shelf ? width * .42 : width * .55,
                    child: SingleChildScrollView(
                      child: OrganizationActivityTime(
                        offset: const Duration(hours: 8),
                        child: OrganizationPollView(
                          poll: OrganizationPoll.fromWire(
                            pollFixture(
                              count: count,
                              names: count == 6,
                              voted: count == 4,
                              tie: count == 2,
                              closesAt: previewTime.add(
                                const Duration(hours: 2),
                              ),
                            ),
                          ),
                          now: previewTime,
                          shelf: shelf,
                          open: () {},
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              InteractionSuite.standard,
              reduce: true,
            ),
          );
          await tester.pumpAndSettle();
          await expectLater(
            find.byKey(boundary),
            matchesGoldenFile(golden),
          );
        }, kind: 'golden', path: 'test/features/communities/$golden');
      }
    }
  }

  for (final kind in ['plain', 'time', 'full']) {
    final name = 'poll-$mode-compose-$kind';
    final golden = 'goldens/$name.png';
    restrictedTestWidgets(name, (tester) async {
      final wire = ActivityWire();
      final reader =
          OrganizationActivityReader(wire.session, (
              type: 'COMMUNITY',
              id: 'Example',
            ))
            ..status = OrganizationActivityStatus.ready
            ..canCreatePoll = true
            ..polls = PollPage(
              polls: [
                for (var i = 0; i < (kind == 'full' ? 10 : 0); i++)
                  samplePoll(),
              ],
            );
      final actions = PollActions(reader);
      size(tester, const Size(1280, 900));
      await tester.pumpWidget(
        scopedApp(
          RepaintBoundary(
            key: boundary,
            child: OrganizationPollCompose(
              organization: '星海舰桥',
              actions: actions,
            ),
          ),
          InteractionSuite.standard,
          reduce: true,
        ),
      );
      // scopedApp builds its child on the next frame.
      await tester.pump();
      if (kind == 'time') {
        await tester.tap(find.byKey(const Key('poll-compose-类型-true')));
        await tester.pumpAndSettle();
        // The default zone is the machine's current offset, which moves with daylight
        // saving; the baseline pins one zone instead.
        await tester.tap(find.byKey(const Key('poll-compose-zone')));
        await tester.pumpAndSettle();
        // The menu list only builds the rows it shows.
        final zone = find.text('时区：UTC+08:00');
        await tester.scrollUntilVisible(
          zone,
          48,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.pumpAndSettle();
        await tester.tap(zone.last);
      }
      if (kind != 'full') {
        await tester.enterText(
          find.byKey(const Key('poll-compose-title')),
          '周末打哪个？',
        );
      }
      await tester.pumpAndSettle();
      try {
        await expectLater(
          find.byKey(boundary),
          matchesGoldenFile(golden),
        );
      } finally {
        await tester.pumpWidget(const SizedBox());
        actions.dispose();
        reader.dispose();
        await tester.runAsync(() => wire.session.close());
      }
    }, kind: 'golden', path: 'test/features/communities/$golden');
  }
}
