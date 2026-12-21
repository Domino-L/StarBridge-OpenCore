import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/runtime/startup_prompt_queue.dart';
import 'package:starbridge_flutter/app/runtime/updated_summary_flow.dart';
import 'package:starbridge_flutter/features/settings/application_update_announcement.dart';
import 'package:starbridge_flutter/features/settings/application_update_poster.dart';
import 'package:starbridge_flutter/features/settings/automatic_update_port.dart';
import 'package:starbridge_flutter/features/settings/help_support_port.dart';
import 'package:starbridge_flutter/features/settings/updated_summary_dialog.dart';
import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';
import 'package:starbridge_flutter/platform/bridge/in_memory_bridge_connection.dart';

import 'silent_update_ui_test.dart' show FakeUpdates, app;

const _patch = {
  'version': '0.7.4.3',
  'publishedOn': '2027-01-01',
  'title': '问题修复',
  'summary': '修复几个问题。',
  'highlights': ['【修复】第一项改动。', '【已知问题】不进弹窗。'],
};

const _major = {
  'version': '0.8.0',
  'publishedOn': '2027-02-01',
  'title': '大版本',
  'summary': '很多新东西。',
  'highlights': <String>[],
  'poster': {
    'headline': '大版本上线',
    'subline': '换了不少地方。',
    'cards': [
      {'label': '一', 'text': '第一张卡。'},
      {'label': '二', 'text': '第二张卡。'},
      {'label': '三', 'text': '第三张卡。'},
    ],
  },
};

class _History implements HelpSupportPort {
  bool fail = false;
  @override
  Future<Map<String, dynamic>> read(String name) async {
    if (fail) throw StateError('unavailable');
    return {
      'schemaVersion': 1,
      'edition': 'starbridge',
      'entries': [_major, _patch],
    };
  }

  @override
  Future<void> send(String contact, String message) async {}
}

SilentUpdateNotice _to(String version, [String kind = 'updated']) =>
    SilentUpdateNotice('b' * 64, kind, '0.7.4.2', version);

Future<UpdatedSummaryFlow> _start(
  WidgetTester tester,
  FakeUpdates updates,
  _History history,
) async {
  final queue = StartupPromptQueue(quietPeriod: Duration.zero);
  final pair = InMemoryBridgeConnection.createPair();
  final session = BridgeClientSession(
    connection: pair.client,
    sessionGeneration: 0,
  )..acceptHostCapabilities(['applicationUpdates.silentNotice.read']);
  final base = app(const SizedBox()) as MaterialApp;
  await tester.pumpWidget(
    MaterialApp(
      locale: base.locale,
      theme: base.theme,
      supportedLocales: base.supportedLocales,
      localizationsDelegates: base.localizationsDelegates,
      navigatorObservers: [queue],
      home: base.home,
    ),
  );
  final flow = UpdatedSummaryFlow(
    session: session,
    queue: queue,
    ready: () => true,
    updates: updates,
    history: history,
  );
  addTearDown(() async {
    queue.dispose();
    await session.close();
    await pair.host.close();
  });
  flow.wake();
  await tester.pumpAndSettle();
  await tester.pump(const Duration(seconds: 1));
  await tester.pumpAndSettle();
  return flow;
}

void main() {
  testWidgets('patch release pops once with its changes', (tester) async {
    final updates = FakeUpdates()..notice = _to('0.7.4.3');
    final flow = await _start(tester, updates, _History());
    expect(find.byType(UpdatedSummaryDialog), findsOneWidget);
    expect(find.text('已更新到 0.7.4.3'), findsOneWidget);
    expect(find.text('【修复】第一项改动。'), findsOneWidget);
    expect(find.textContaining('已知问题'), findsNothing);
    expect(updates.seen, ['b' * 64]);
    await tester.tap(find.byKey(const Key('updated-summary-close')));
    await tester.pumpAndSettle();
    expect(find.byType(UpdatedSummaryDialog), findsNothing);
    flow.wake();
    await tester.pumpAndSettle();
    expect(find.byType(UpdatedSummaryDialog), findsNothing);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('major release uses the poster', (tester) async {
    await _start(tester, FakeUpdates()..notice = _to('0.8.0'), _History());
    expect(find.byType(ApplicationUpdatePoster), findsOneWidget);
    expect(find.text('大版本上线'), findsOneWidget);
    expect(find.text('第三张卡。'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('unreadable history still names the version', (tester) async {
    await _start(
      tester,
      FakeUpdates()..notice = _to('0.7.4.3'),
      _History()..fail = true,
    );
    expect(find.text('已更新到 0.7.4.3'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('rollback notice never pops the summary', (tester) async {
    final updates = FakeUpdates()..notice = _to('0.7.4.2', 'rollback');
    await _start(tester, updates, _History());
    expect(find.byType(UpdatedSummaryDialog), findsNothing);
    expect(updates.seen, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  test('poster pictures come only from the bundled folder', () {
    final points = releaseKeyPoints({
      'poster': {
        'headline': '大版本',
        'hero': 'assets/release-notes/hero.jpg',
        'cards': [
          {'label': '一', 'text': '有图。', 'image': 'assets/release-notes/a.jpg'},
          {'label': '二', 'text': '没图。'},
          {'label': '三', 'text': '网址不认。', 'image': 'https://example.com/a.jpg'},
          {
            'label': '四',
            'text': '别的目录不认。',
            'image': 'assets/release-notes/../brand/scm_mark.png',
          },
        ],
      },
    })!;
    expect(points.heroAsset, 'assets/release-notes/hero.jpg');
    expect(points.highlights.map((item) => item.image), [
      'assets/release-notes/a.jpg',
      null,
      null,
      null,
    ]);
    // 更新服务器发来的说明文字带不了图。
    final remote = UpdateAnnouncement.parse('# 标题\n- 【一】甲\n- 【二】乙\n- 【三】丙')!;
    expect(remote.heroAsset, isNull);
    expect(remote.highlights.every((item) => item.image == null), isTrue);
  });

  test('D1021: the release tool hero object shows its bundled copy', () {
    UpdateAnnouncement points(Object? hero) => releaseKeyPoints({
      'poster': {
        'headline': '大版本',
        'hero': hero,
        'cards': [
          for (final label in ['一', '二', '三']) {'label': label, 'text': '字。'},
        ],
      },
    })!;
    const file = 'release-notes/art/new-babbage-peaks-poster-v1.jpg';
    expect(
      points({
        'file': file,
        'asset': 'assets/home-scenes/new-babbage-peaks-poster-v1.jpg',
      }).heroAsset,
      'assets/home-scenes/new-babbage-peaks-poster-v1.jpg',
    );
    expect(
      points({'file': file, 'asset': 'assets/release-notes/hero.jpg'})
          .heroAsset,
      'assets/release-notes/hero.jpg',
    );
    // 只写了下载用的 file：不联网，用默认主图。
    expect(points({'file': file}).heroAsset, isNull);
    for (final bad in [
      file,
      'assets/brand/scm_mark.png',
      'assets/home-scenes/../brand/scm_mark.png',
      'https://example.com/a.jpg',
    ]) {
      expect(
        points({'file': file, 'asset': bad}).heroAsset,
        isNull,
        reason: bad,
      );
    }
  });

  testWidgets('missing poster pictures fall back without errors', (
    tester,
  ) async {
    final poster = Map<String, Object>.of(
      _major['poster']! as Map<String, Object>,
    )..['hero'] = 'assets/release-notes/not-shipped.jpg';
    await tester.pumpWidget(
      app(
        UpdatedSummaryDialog(
          version: '0.8.0',
          entry: {..._major, 'poster': poster},
          history: _History(),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pumpAndSettle();
    expect(find.text('第三张卡。'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  // 开源导出里没有首页场景图：对象写法指向的图读不到时同样退回默认主图。
  testWidgets('D1021: a hero object whose picture is not shipped falls back', (
    tester,
  ) async {
    final poster =
        Map<String, Object>.of(_major['poster']! as Map<String, Object>)
          ..['hero'] = {
            'file': 'release-notes/art/not-shipped.jpg',
            'asset': 'assets/home-scenes/not-shipped.jpg',
          };
    await tester.pumpWidget(
      app(
        UpdatedSummaryDialog(
          version: '0.8.0',
          entry: {..._major, 'poster': poster},
          history: _History(),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pumpAndSettle();
    expect(find.text('第三张卡。'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
