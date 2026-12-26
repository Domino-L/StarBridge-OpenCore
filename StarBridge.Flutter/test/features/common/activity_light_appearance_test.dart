import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/design_system/tokens/starbridge_tokens.dart';
import 'package:starbridge_flutter/features/common/organization_communication.dart';
import 'package:starbridge_flutter/features/common/organization_event_compose.dart';
import 'package:starbridge_flutter/features/common/organization_poll_compose.dart';
import 'package:starbridge_flutter/features/communities/community_announcements_dialog.dart';
import 'package:starbridge_flutter/features/communities/community_workspace_view.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_activity_section.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_models.dart';
import 'package:starbridge_flutter/features/official_fleet/official_fleet_rally.dart';
import 'package:starbridge_flutter/platform/bridge/activity_protocol.dart';
import 'package:starbridge_flutter/platform/bridge/activity_scope_handoff.dart';
import 'package:starbridge_flutter/shared/remote_image.dart';
import 'package:starbridge_flutter/shared/remote_image_loader.dart';

import '../../_support/organization_activity_wire.dart';
import '../../_support/organization_event_fixture.dart';
import '../../_support/organization_poll_fixture.dart';
import '../../_support/visual_output_dir.dart';
import '../../support/remote_image_fixture.dart';
import '../communities/bridge_communities_test.dart' show CommunityHarness;
import '../communities/community_announcements_test.dart'
    show announcementAuthor, announcementPage, announcementRow, target;
import '../communities/community_workspace_test.dart' show workspacePayload;
import '../friends/social_layout_test.dart' show loadFonts, size;

const _zh = Locale('zh', 'CN');
const _window = Size(1400, 900);
const _artUrl = 'https://activity.example.test/background.jpg';
final _windows = TargetPlatformVariant.only(TargetPlatform.windows);
final _page = find.byKey(const Key('organization-activity-page'));
final _createPoll = find.byKey(const Key('activity-create-poll'));
final _createEvent = find.byKey(const Key('activity-create-event'));
final _allAnnouncements = find.byKey(
  const Key('community-announcement-history-entry'),
);

/// The activity pages always paint a dark ground. Their words, and the dialogs
/// opened from them, must stay readable in the light appearance too.
void main() {
  setUpAll(loadFonts);

  for (final (name, open) in [
    ('fleet', _openFleet),
    ('community', _openCommunity),
  ]) {
    testWidgets('$name: words read on the page in the light appearance', (
      tester,
    ) async {
      final picture = GlobalKey();
      final close = await open(tester, picture, AppearanceMode.light);
      try {
        await _save(tester, picture, '$name-light');
        await _expectReadable(tester, picture, _page, atLeast: 8);
      } finally {
        await close();
      }
    }, variant: _windows);

    testWidgets('$name: with a background picture', (tester) async {
      final picture = GlobalKey();
      final close = await open(
        tester,
        picture,
        AppearanceMode.light,
        art: true,
      );
      try {
        await _save(tester, picture, '$name-light-art');
        expect(_darkWords(tester, _page), isEmpty);
      } finally {
        await close();
      }
    }, variant: _windows);

    testWidgets('$name: the dark appearance', (tester) async {
      final picture = GlobalKey();
      final close = await open(tester, picture, AppearanceMode.dark);
      try {
        await _save(tester, picture, '$name-dark');
        await _expectReadable(tester, picture, _page, atLeast: 8);
        // The very same colours as around the page, not a look-alike.
        final around = tester.element(find.byType(Scaffold).first);
        expect(tester.element(_page).tokens, same(around.tokens));
      } finally {
        await close();
      }
    }, variant: _windows);

    for (final (dialog, button, type) in [
      ('poll', _createPoll, OrganizationPollCompose),
      ('event', _createEvent, OrganizationEventCompose),
    ]) {
      testWidgets('$name: the new $dialog dialog', (tester) async {
        final picture = GlobalKey();
        final close = await open(tester, picture, AppearanceMode.light);
        try {
          await _tap(tester, button);
          final opened = find.byType(type);
          expect(opened, findsOneWidget);
          await _save(tester, picture, '$name-light-$dialog');
          await _expectReadable(tester, picture, opened, atLeast: 5);
        } finally {
          await close();
        }
      }, variant: _windows);
    }
  }

  testWidgets('the announcements dialog follows its page', (tester) async {
    final picture = GlobalKey();
    final close = await _openCommunity(tester, picture, AppearanceMode.light);
    try {
      await _tap(tester, _allAnnouncements);
      final opened = find.byType(CommunityAnnouncementsDialog);
      expect(opened, findsOneWidget);
      await _save(tester, picture, 'community-light-announcements');
      await _expectReadable(tester, picture, opened, atLeast: 3);
      expect(Theme.of(tester.element(opened)).brightness, Brightness.dark);
    } finally {
      await close();
    }
  }, variant: _windows);
}

Future<void> _tap(WidgetTester tester, Finder button) async {
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await _settle(tester);
}

/// Pictures decode and blur on the real event loop.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 25));
  }
}

Map<String, Object?> _activities(String type, String id) => {
  ...eventOrganization(
    events: [
      eventFixture(),
      eventFixture(
        id: 'second-event',
        title: '新人带飞',
        starts: eventNow.add(const Duration(days: 1)),
      ),
    ],
    polls: [pollFixture(closesAt: eventNow.add(const Duration(days: 2)))],
  ),
  'scopeType': type,
  'scopeId': id,
};

Widget _app(GlobalKey picture, AppearanceMode mode, Widget child) =>
    RepaintBoundary(
      key: picture,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: _zh,
        supportedLocales: AppStrings.supportedLocales,
        localizationsDelegates: const [
          AppStringsDelegate(),
          ...GlobalMaterialLocalizations.delegates,
        ],
        theme: buildStarBridgeTheme(FutureRestraintStyle.resolve(mode), _zh),
        home: Scaffold(
          body: Padding(padding: const EdgeInsets.all(16), child: child),
        ),
      ),
    );

Future<Future<void> Function()> _openFleet(
  WidgetTester tester,
  GlobalKey picture,
  AppearanceMode mode, {
  bool art = false,
}) async {
  size(tester, _window);
  final wire = ActivityWire(eventCapability: true)
    ..organizations = [_activities('OFFICIAL_FLEET', '7')];
  final bytes = await _art(tester);
  final loader = RemoteImageLoader(
    mode: ImageMode(),
    createClient: () => _Client(bytes),
  );
  if (art) {
    await tester.runAsync(
      () => loader.load(_artUrl, kind: RemoteImageResourceKind.organization),
    );
  }
  final rally = OfficialFleetRallyController(
    BridgeOfficialFleetRallyPort(wire.session),
  );
  final communication = OrganizationCommunication(null);
  await tester.pumpWidget(
    _app(
      picture,
      mode,
      RemoteImageScope(
        loader: loader,
        child: SingleChildScrollView(
          child: OfficialFleetActivitySection(
            rally: rally,
            communication: communication,
            fleet: OfficialFleetSummary(
              sourceRef: 'officialFleet:7',
              sid: 'FIXTURE',
              name: '远航舰队',
              officialRankName: null,
              officialRankValue: null,
              profile: art
                  ? const OfficialFleetProfileDetails(backgroundUrl: _artUrl)
                  : null,
            ),
            session: wire.session,
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
  return () async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    rally.dispose();
    communication.dispose();
    loader.dispose();
    await tester.runAsync(wire.session.close);
  };
}

Future<Future<void> Function()> _openCommunity(
  WidgetTester tester,
  GlobalKey picture,
  AppearanceMode mode, {
  bool art = false,
}) async {
  size(tester, _window);
  final bytes = await _art(tester);
  final wire = CommunityHarness(
    capabilities: [
      'communities.workspace',
      'communities.media',
      'communities.announcements',
      'communities.announcementDetail',
      activityEventsCapability,
      activityScopeMethod,
      activityReadMethod,
    ],
    responses: {
      'communities.workspace': workspacePayload()
        ..['name'] = '远航社区'
        ..['hasBackground'] = art,
      if (art)
        'communities.media': {
          'schemaVersion': 1,
          'targetRef': target,
          'kind': 'background',
          'memberRef': null,
          'mimeType': bytes.first == 0xFF ? 'image/jpeg' : 'image/png',
          'offset': 0,
          'next': null,
          'totalBytes': bytes.length,
          'version': sha256.convert(bytes).toString(),
          'data': base64Encode(bytes),
        },
      'communities.announcements': {
        ...announcementPage(),
        'canManage': false,
        'current': {
          ...announcementRow(),
          'title': '周六晚八点舰队合照',
          'content': '在新巴贝奇停机坪集合，穿舰队涂装。',
          'author': announcementAuthor(hasAvatar: false),
          'editor': announcementAuthor(hasAvatar: false),
        },
      },
      activityScopeMethod: {'schemaVersion': 1, 'scopeRef': 'fixture'},
      activityReadMethod: {
        'schemaVersion': 1,
        'complete': true,
        'features': ['events'],
        'organizations': [_activities('COMMUNITY', 'ORG_A')],
      },
    },
  );
  await tester.pumpWidget(
    _app(
      picture,
      mode,
      CommunityWorkspaceView(
        port: wire.adapter,
        targetRef: target,
        actions: const SizedBox.shrink(),
      ),
    ),
  );
  await _settle(tester);
  await tester.tap(find.byKey(const ValueKey('community-section-broadcast')));
  await _settle(tester);
  return () async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    await tester.runAsync(wire.close);
  };
}

/// The visible words in the light appearance's text colours: with a picture
/// behind them the ground is dark as well.
List<String> _darkWords(WidgetTester tester, Finder scope) {
  final light = FutureRestraintStyle.resolve(AppearanceMode.light).colors;
  return [
    for (final words in _words(tester, scope))
      if (words.text.style?.color case final color?
          when color == light.textPrimary || color == light.textSecondary)
        words.text.toPlainText(),
  ];
}

Iterable<RenderParagraph> _words(WidgetTester tester, Finder scope) sync* {
  final texts = find
      .descendant(of: scope, matching: find.byType(RichText))
      .hitTestable();
  for (final element in texts.evaluate()) {
    final paragraph = element.renderObject! as RenderParagraph;
    if (paragraph.text.toPlainText().trim().isNotEmpty) yield paragraph;
  }
}

/// Every visible word in a normal or secondary text colour against what is
/// really painted around it. Disabled words and words on filled buttons have
/// their own colours and are left out.
Future<void> _expectReadable(
  WidgetTester tester,
  GlobalKey picture,
  Finder scope, {
  required int atLeast,
}) async {
  final body = {
    for (final mode in AppearanceMode.values) ...[
      FutureRestraintStyle.resolve(mode).colors.textPrimary,
      FutureRestraintStyle.resolve(mode).colors.textSecondary,
    ],
  };
  final view =
      picture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final (pixels, width, height) = (await tester.runAsync(() async {
    final image = await view.toImage();
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final result = (data!.buffer.asUint8List(), image.width, image.height);
    image.dispose();
    return result;
  }))!;
  double luminance(Offset at) {
    final x = at.dx.round().clamp(0, width - 1);
    final i = (at.dy.round().clamp(0, height - 1) * width + x) * 4;
    return Color.fromARGB(
      255,
      pixels[i],
      pixels[i + 1],
      pixels[i + 2],
    ).computeLuminance();
  }

  var checked = 0;
  final poor = <String>[];
  for (final words in _words(tester, scope)) {
    final color = words.text.style?.color;
    if (color == null || !body.contains(color)) continue;
    final rect = MatrixUtils.transformRect(
      words.getTransformTo(view),
      Offset.zero & words.size,
    );
    // Inside the words' own box: its edges can lie on the border of a tight
    // control. Strokes and their soft edges are nearer to the words' colour
    // than the ground is, and fill up to half the box in bold type, so the
    // ground is what stands three quarters up the sorted contrasts.
    final ink = color.computeLuminance();
    final contrasts = [
      for (var y = 1; y < 12; y++)
        for (var x = 1; x < 40; x++)
          if (luminance(
                rect.topLeft +
                    Offset(rect.width * x / 40, rect.height * y / 12),
              )
              case final ground)
            (math.max(ink, ground) + .05) / (math.min(ink, ground) + .05),
    ]..sort();
    final contrast = contrasts[contrasts.length * 3 ~/ 4];
    checked++;
    if (contrast < 4.5) {
      poor.add('${words.text.toPlainText()}: ${contrast.toStringAsFixed(1)}');
    }
  }
  expect(poor, isEmpty);
  expect(checked, greaterThanOrEqualTo(atLeast));
}

/// The background picture of the review pictures, else a generated one.
Future<List<int>> _art(WidgetTester tester) async {
  final path = Platform.environment['STARBRIDGE_ACTIVITY_ART'] ?? '';
  return (await tester.runAsync(() async {
    if (path.isNotEmpty) return File(path).readAsBytes();
    final recorder = ui.PictureRecorder();
    const rect = Rect.fromLTWH(0, 0, 480, 270);
    Canvas(recorder).drawRect(rect, Paint()..color = const Color(0xFF9FB4C4));
    final image = await recorder.endRecording().toImage(480, 270);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  }))!;
}

/// Writes a picture only when a visual output directory is configured.
Future<void> _save(WidgetTester tester, GlobalKey picture, String name) async {
  if ((Platform.environment['STARBRIDGE_TEST_VISUAL_DIR'] ?? '').isEmpty) {
    return;
  }
  final view =
      picture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  void repaint(RenderObject node) {
    node.markNeedsPaint();
    node.visitChildren(repaint);
  }

  debugDisableShadows = false;
  try {
    repaint(view);
    await tester.pump();
    await tester.runAsync(() async {
      final image = await view.toImage();
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      image.dispose();
      final path = visualOutputDir('activity-light');
      await Directory(path).create(recursive: true);
      await File('$path/$name.png').writeAsBytes(bytes.buffer.asUint8List());
    });
  } finally {
    debugDisableShadows = true;
  }
  repaint(view);
  await tester.pump();
}

/// Serves the one background picture.
class _Client implements HttpClient {
  _Client(this.bytes);
  final List<int> bytes;
  @override
  Future<HttpClientRequest> getUrl(Uri uri) async => _Request(bytes);
  @override
  void close({bool force = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Request implements HttpClientRequest {
  _Request(this.bytes);
  final List<int> bytes;
  @override
  Future<HttpClientResponse> close() async => _Response(bytes);
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this.bytes);
  final List<int> bytes;
  @override
  final HttpHeaders headers = _Headers();
  @override
  int get statusCode => 200;
  @override
  int get contentLength => bytes.length;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(bytes).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Headers extends Fake implements HttpHeaders {
  @override
  List<String>? operator [](String name) => null;
  @override
  String? value(String name) => null;
}
