import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/preferences/in_memory_app_preferences.dart';
import 'package:starbridge_flutter/app/shell/widgets/attention_badge.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_interaction_theme.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_tooltip.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/styles/org_sidebar_palette.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/communities/community_directory_models.dart';
import 'package:starbridge_flutter/features/communities/community_shortcut_row.dart';
import 'package:starbridge_flutter/features/communities/community_sidebar_status.dart';
import 'package:starbridge_flutter/features/communities/community_workspace_port.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_rally.dart';

import 'community_workspace_test.dart' show workspacePayload;

const _org = CommunityCard(
  name: 'Harbor Interstellar Special Operations and Logistics Group',
  targetRef: 'test-org',
);
const _capture = Key('organization-sidebar-capture');
final _bar = find.byKey(const Key('org-sidebar-rally-bar'));
final _outline = find.byKey(const Key('org-sidebar-rally-outline'));
final _fill = find.byKey(const Key('org-sidebar-rally-fill'));
final _sweep = find.byKey(const Key('org-sidebar-rally-sweep'));
final _status = find.byKey(const Key('org-sidebar-status'));
final _name = find.byKey(const Key('org-sidebar-name'));

Widget _frame(
  Widget child, {
  double width = 224,
  AppearanceMode theme = AppearanceMode.dark,
  bool disableAnimations = false,
  bool reduceMotion = false,
}) {
  const locale = Locale('en', 'US');
  return MaterialApp(
    locale: locale,
    supportedLocales: AppStrings.supportedLocales,
    localizationsDelegates: const [
      AppStringsDelegate(),
      ...GlobalMaterialLocalizations.delegates,
    ],
    theme: buildStarBridgeTheme(FutureRestraintStyle.resolve(theme), locale),
    themeAnimationDuration: Duration.zero,
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(disableAnimations: disableAnimations),
        child: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: RepaintBoundary(
              key: _capture,
              child: SizedBox(
                width: width,
                child: Material(
                  color: Theme.of(context).colorScheme.surface,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: StarBridgeInteractionConfiguration(
                      suite: InteractionSuite.standard,
                      reduceMotion: reduceMotion,
                      child: child,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

CommunityWorkspaceMember _member(int index, String status, bool online) =>
    CommunityWorkspaceMember.parse({
      'memberRef': index.toRadixString(16).padLeft(32, '0'),
      'gameName': 'Member $index',
      'callsign': '',
      'roleTitle': 'Member',
      'roleColor': '#FFFFFF',
      'isSelf': false,
      'isOwner': false,
      'online': online,
      'hasAvatar': false,
      'liveStatus': status,
      'arrivalPendingConfirmation': false,
    });

class _FleetRally extends OfficialFleetRallyController {
  _FleetRally(DateTime now)
    : super(const UnavailableOfficialFleetRallyPort(), now: () => now);

  @override
  OfficialFleetRally? current;
}

void main() {
  test(
    'official fleet hook follows expiry, cancellation and cannot attend',
    () {
      final now = DateTime.utc(2026, 11, 23);
      final controller = _FleetRally(now);
      addTearDown(controller.dispose);
      void show(
        String state,
        DateTime expiry, [
        OfficialFleetRallyAnswer? answer,
      ]) {
        controller.current = OfficialFleetRally(
          rallyId: 'rally',
          text: '',
          minutes: 1,
          startedAt: now,
          expiresAt: expiry,
          state: state,
          coming: 0,
          cannot: 0,
          pending: 0,
          answer: answer,
        );
      }

      final future = now.add(const Duration(minutes: 1));
      show('active', future, OfficialFleetRallyAnswer.coming);
      expect(CommunitySidebarRally.fromOfficialFleet(controller)?.id, 'rally');
      show('cancelled', future);
      expect(CommunitySidebarRally.fromOfficialFleet(controller), isNull);
      show('active', now);
      expect(CommunitySidebarRally.fromOfficialFleet(controller), isNull);
      show('active', future, OfficialFleetRallyAnswer.cannot);
      expect(CommunitySidebarRally.fromOfficialFleet(controller), isNull);
    },
  );

  testWidgets(
    'sidebar presence keeps the last count after it expires, marked stale',
    (tester) async {
      final now = tester.binding.clock.now;
      final presence = CommunitySidebarPresence(now);
      addTearDown(presence.dispose);
      CommunityWorkspace roster({String query = ''}) =>
          CommunityWorkspace.parse(
            workspacePayload(query: query)
              ..['fetchedAt'] = now().toIso8601String(),
          );
      final first = roster();
      presence.observe(first);
      expect(presence.count(first.targetRef), (inGame: 1, online: 1));
      // A filtered (searched) roster is not the whole organization: it is
      // ignored and the last complete count stays until it expires.
      presence.observe(roster(query: 'filtered'));
      expect(presence.count(first.targetRef), (inGame: 1, online: 1));
      presence.observe(roster());
      expect(presence.isStale(first.targetRef), isFalse);
      await tester.pump(CommunitySidebarPresence.freshness);
      // User 11-27 ("甚至还会消失"): past freshness the row keeps the same
      // number with a weak hint instead of disappearing.
      expect(presence.count(first.targetRef), (inGame: 1, online: 1));
      expect(presence.isStale(first.targetRef), isTrue);
      expect(tester.binding.transientCallbackCount, 0);
    },
  );

  test(
    'authorized sidebar presence excludes invisible and unshared states',
    () {
      expect(
        countCommunitySidebarPresence([
          _member(1, 'InGame', true),
          _member(2, 'AppOnline', true),
          _member(3, 'Invisible', true),
          _member(4, 'InGame', false),
          _member(5, 'Unknown', true),
        ]),
        (inGame: 1, online: 2),
      );
      expect(
        countCommunitySidebarPresence([
          _member(1, 'Invisible', true),
          _member(2, 'Offline', false),
        ]),
        isNull,
      );
    },
  );

  testWidgets('a stale count stays on the row and says how old it is', (
    tester,
  ) async {
    final counted = DateTime.utc(2026, 11, 28, 8);
    var clock = counted.add(const Duration(minutes: 3, seconds: 10));
    Widget row() => _frame(
      CommunityShortcutRow(
        community: _org,
        iconOnly: false,
        selected: false,
        presence: (inGame: 3, online: 7),
        presenceStaleSince: counted,
        now: () => clock,
      ),
    );
    await tester.mount(row());
    // User 11-28 ("稍前？"): the age replaces the unclear "earlier" word.
    expect(find.text('In game 3 · Online 7 · 3 min ago'), findsOneWidget);
    // The row's own minute tick moves the age on.
    clock = clock.add(const Duration(seconds: 50));
    await tester.pump(const Duration(seconds: 50));
    expect(find.text('In game 3 · Online 7 · 4 min ago'), findsOneWidget);
    clock = counted.add(const Duration(hours: 2, minutes: 5));
    await tester.mount(row());
    await tester.pump(const Duration(minutes: 1));
    expect(find.text('In game 3 · Online 7 · 2 h ago'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a fresh count has no age and no age timer', (tester) async {
    await tester.mount(
      _frame(
        const CommunityShortcutRow(
          community: _org,
          iconOnly: false,
          selected: false,
          presence: (inGame: 3, online: 7),
        ),
      ),
    );
    expect(find.text('In game 3 · Online 7'), findsOneWidget);
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
  });

  test('staleSince reports when a stale count was counted', () {
    var clock = DateTime.utc(2026, 11, 28, 8);
    final presence = CommunitySidebarPresence(() => clock);
    addTearDown(presence.dispose);
    final roster = CommunityWorkspace.parse(
      workspacePayload()..['fetchedAt'] = clock.toIso8601String(),
    );
    presence.observe(roster);
    expect(presence.staleSince(roster.targetRef), isNull);
    final counted = clock;
    // A failed read marks it stale at once; the counted time stays.
    clock = clock.add(const Duration(seconds: 20));
    presence.markStale(roster.targetRef);
    expect(presence.staleSince(roster.targetRef), counted);
  });

  test('a complete roster with nobody online replaces an older count', () {
    var clock = DateTime.utc(2026, 11, 27, 8);
    final presence = CommunitySidebarPresence(() => clock);
    addTearDown(presence.dispose);
    final busy = CommunityWorkspace.parse(
      workspacePayload()..['fetchedAt'] = clock.toIso8601String(),
    );
    presence.observe(busy);
    expect(presence.count(busy.targetRef), (inGame: 1, online: 1));
    clock = clock.add(const Duration(seconds: 30));
    final payload = workspacePayload()..['fetchedAt'] = clock.toIso8601String();
    for (final member in (payload['members'] as List).cast<Map>()) {
      member['online'] = false;
      member['liveStatus'] = 'Offline';
    }
    final empty = CommunityWorkspace.parse(payload);
    presence.observe(empty);
    expect(presence.count(empty.targetRef), (inGame: 0, online: 0));
  });

  testWidgets('presence defaults on, can be disabled, and zero is shown', (
    tester,
  ) async {
    final prefs = InMemoryAppPreferences();
    addTearDown(prefs.dispose);
    const counts = (inGame: 3, online: 7);
    await tester.mount(
      _frame(
        ValueListenableBuilder(
          valueListenable: prefs.projection,
          builder: (_, values, _) => CommunityShortcutRow(
            community: _org,
            iconOnly: false,
            selected: false,
            presence: values.effective.showOrganizationPresence ? counts : null,
          ),
        ),
      ),
    );
    expect(find.text('In game 3 · Online 7'), findsOneWidget);
    expect(await prefs.setShowOrganizationPresence(false), isTrue);
    await tester.pump();
    expect(_status, findsNothing);
    await tester.mount(
      _frame(
        const CommunityShortcutRow(
          community: _org,
          iconOnly: false,
          selected: false,
          presence: (inGame: 0, online: 0),
        ),
      ),
    );
    // User 11-27: an organization with nobody online keeps its row line.
    expect(find.text('In game 0 · Online 0'), findsOneWidget);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('rally sweeps once across rebuild and list remount', (
    tester,
  ) async {
    final sightings = CommunitySidebarRallySightings();
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final now = tester.binding.clock.now;
    final expiry = now().add(const Duration(minutes: 3));
    Future<void> show(String id, int unread) => tester.mount(
      _frame(
        SizedBox(
          height: 150,
          child: ListView.builder(
            controller: scroll,
            scrollCacheExtent: const ScrollCacheExtent.pixels(0),
            itemExtent: 50,
            itemCount: 40,
            itemBuilder: (_, index) => index == 0
                ? CommunityShortcutRow(
                    community: _org,
                    iconOnly: false,
                    selected: false,
                    unread: unread,
                    rally: CommunitySidebarRally(id, expiry),
                    rallySightings: sightings,
                    now: now,
                  )
                : const SizedBox.shrink(),
          ),
        ),
      ),
    );
    await show('first', 1);
    expect(_sweep, findsOneWidget);
    await tester.pump();
    // The sweep is about 0.6 s; allow one frame of margin for where its
    // ticker starts after the strings finish loading.
    await tester.pump(const Duration(milliseconds: 650));
    await tester.pump();
    expect(_sweep, findsNothing);
    expect(tester.binding.transientCallbackCount, 0);
    await show('first', 2);
    expect(_sweep, findsNothing);
    scroll.jumpTo(1000);
    await tester.pump();
    expect(_name, findsNothing);
    scroll.jumpTo(0);
    await tester.pump();
    expect(_name, findsOneWidget);
    expect(_sweep, findsNothing);
    await show('second', 2);
    expect(_sweep, findsOneWidget);
    await tester.mount(const SizedBox.shrink());
  });

  testWidgets('rally counts on minute boundaries and restores lower priority', (
    tester,
  ) async {
    final now = tester.binding.clock.now;
    final sightings = CommunitySidebarRallySightings();
    final rally = CommunitySidebarRally(
      'countdown',
      now().add(const Duration(seconds: 125)),
    );
    Widget frame(CommunitySidebarRally? active) => _frame(
      CommunityShortcutRow(
        community: _org,
        iconOnly: false,
        selected: false,
        unread: 7,
        presence: const (inGame: 3, online: 7),
        rally: active,
        rallySightings: sightings,
        doNotDisturb: true,
        now: now,
      ),
    );
    await tester.mount(frame(rally));
    expect(find.text('Rally · 3 min'), findsOneWidget);
    expect(find.byType(AttentionCount), findsOneWidget);
    expect(find.text('In game 3 · Online 7'), findsNothing);
    expect(_sweep, findsNothing);
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('Rally · 3 min'), findsOneWidget);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Rally · 2 min'), findsOneWidget);
    await tester.pump(const Duration(minutes: 1));
    expect(find.text('Rally · 1 min'), findsOneWidget);
    await tester.pump(const Duration(minutes: 1));
    expect(find.text('In game 3 · Online 7'), findsOneWidget);
    expect(_bar, findsNothing);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.mount(frame(null));
    expect(find.text('In game 3 · Online 7'), findsOneWidget);
  });

  testWidgets('muted rally obeys override and keeps its unread grey', (
    tester,
  ) async {
    final sightings = CommunitySidebarRallySightings();
    final now = tester.binding.clock.now;
    final expiry = now().add(const Duration(minutes: 2));
    Widget frame(String id, {required bool alerts, bool reduced = false}) =>
        _frame(
          CommunityShortcutRow(
            community: _org,
            iconOnly: false,
            selected: false,
            muted: true,
            unread: 4,
            rally: CommunitySidebarRally(id, expiry),
            rallySightings: sightings,
            rallyAlerts: alerts,
            now: now,
          ),
          disableAnimations: reduced,
        );
    await tester.mount(frame('quiet', alerts: false));
    expect(find.byKey(const Key('org-sidebar-muted')), findsOneWidget);
    expect(
      tester
          .widget<Opacity>(find.byKey(const Key('org-sidebar-logo-opacity')))
          .opacity,
      lessThan(1),
    );
    final palette = OrgSidebarPalette.of(tester.element(_status));
    expect(
      tester.widget<AttentionCount>(find.byType(AttentionCount)).background,
      palette.mutedBadge,
    );
    expect(tester.widget<Text>(_status).style?.color, isNot(palette.amber));
    expect(_bar, findsNothing);
    expect(_outline, findsNothing);
    expect(_fill, findsNothing);
    expect(_sweep, findsNothing);

    await tester.mount(frame('quiet', alerts: true));
    expect(_bar, findsOneWidget);
    expect(_sweep, findsNothing);

    await tester.mount(frame('reduced', alerts: true, reduced: true));
    expect(_bar, findsOneWidget);
    expect(_outline, findsOneWidget);
    expect(_fill, findsOneWidget);
    expect(tester.widget<Text>(_status).style?.color, palette.amber);
    expect(_sweep, findsNothing);
    expect(tester.binding.transientCallbackCount, 0);

    await tester.mount(frame('loud', alerts: true));
    expect(_sweep, findsOneWidget);
    await tester.mount(const SizedBox.shrink());
  });

  for (final mode in AppearanceMode.values) {
    for (final width in [224.0, 168.0, 76.0]) {
      testWidgets('organization sidebar visual ${mode.name} ${width.toInt()}', (
        tester,
      ) async {
        final compact = width == 76;
        final now = tester.binding.clock.now;
        final rally = CommunitySidebarRally(
          'visual',
          now().add(const Duration(minutes: 12)),
        );
        await tester.mount(
          _frame(
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CommunityShortcutRow(
                  community: _org,
                  iconOnly: compact,
                  selected: false,
                  unread: 2,
                  presence: const (inGame: 3, online: 7),
                ),
                CommunityShortcutRow(
                  community: _org,
                  iconOnly: compact,
                  selected: false,
                  muted: true,
                  unread: 9,
                  rally: rally,
                  rallySightings: CommunitySidebarRallySightings(),
                  now: now,
                ),
              ],
            ),
            width: width,
            theme: mode,
            disableAnimations: !compact,
          ),
        );
        expect(
          tester.getSize(find.byType(CommunityShortcutRow).first).height,
          50,
        );
        expect(_bar, findsOneWidget);
        expect(_outline, findsOneWidget);
        expect(_fill, compact ? findsNothing : findsOneWidget);
        expect(_sweep, findsNothing);
        if (compact) {
          expect(_status, findsNothing);
          expect(_name, findsNothing);
          final hints = tester.widgetList<StarBridgeTooltip>(
            find.byType(StarBridgeTooltip),
          );
          expect(hints.map((tip) => tip.message), contains(contains('Rally')));
          expect(
            hints.map((tip) => tip.message),
            contains(contains('Online 7')),
          );
        } else {
          expect(_name, findsNWidgets(2));
          final name = tester.widget<Text>(_name.first);
          expect(name.maxLines, 1);
          expect(name.softWrap, isFalse);
          expect(name.overflow, TextOverflow.fade);
        }
        expect(tester.takeException(), isNull);
        final output = Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'];
        if (output != null && output.isNotEmpty) {
          final boundary = tester.renderObject<RenderRepaintBoundary>(
            find.byKey(_capture),
          );
          await tester.runAsync(() async {
            final image = await boundary.toImage(pixelRatio: 2);
            try {
              final png = (await image.toByteData(
                format: ui.ImageByteFormat.png,
              ))!;
              final directory = await Directory(output).create(recursive: true);
              await File(
                '${directory.path}/org-sidebar-${mode.name}-${width.toInt()}.png',
              ).writeAsBytes(png.buffer.asUint8List());
            } finally {
              image.dispose();
            }
          });
        }
        await tester.mount(const SizedBox.shrink());
      });
    }
  }

  testWidgets('application reduced motion consumes the sweep immediately', (
    tester,
  ) async {
    final sightings = CommunitySidebarRallySightings();
    final now = tester.binding.clock.now;
    final row = CommunityShortcutRow(
      community: _org,
      iconOnly: false,
      selected: false,
      rally: CommunitySidebarRally(
        'reduced',
        now().add(const Duration(minutes: 2)),
      ),
      rallySightings: sightings,
      now: now,
    );
    await tester.mount(_frame(row, reduceMotion: true));
    expect(_bar, findsOneWidget);
    expect(_sweep, findsNothing);
    await tester.mount(_frame(row));
    expect(_sweep, findsNothing);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.mount(const SizedBox.shrink());
  });
}

/// App strings load asynchronously: let one frame pass after mounting so the
/// row is built before the first expectation (the original setup checked the
/// still-empty first frame).
extension on WidgetTester {
  Future<void> mount(Widget widget) async {
    await pumpWidget(widget);
    await pump();
  }
}
