import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_checkbox_tile.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/communities/community_hangar_sharing_dialog.dart';
import 'package:starbridge_flutter/features/communities/community_hangar_sharing_port.dart';
import 'package:starbridge_flutter/features/communities/community_organization_sharing_adapter.dart';
import 'package:starbridge_flutter/features/communities/communities_module.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_action_button.dart';

import '../friends/social_layout_test.dart' show loadFonts;

class _Port implements CommunityHangarSharingPort {
  final changes = StreamController<void>.broadcast(sync: true);
  @override
  Stream<void> get invalidations => changes.stream;
  @override
  bool get hangarSharingAvailable => true;
  int reads = 0, writes = 0;
  bool images = false;
  List<String> selected = ['a' * 32];
  List<String> organizations = ['a', 'b'];
  bool explicitTargets = true;
  String result = 'accepted';
  String? readError;
  String? saveError;
  @override
  Future<CommunityHangarSharing> readHangarSharing() async {
    reads++;
    if (readError != null) throw CommunityFailure(readError!);
    return CommunityHangarSharing.parse({
      'schemaVersion': 1,
      'maximumTargets': 64,
      'editRef': 'c' * 32,
      'usesExplicitTargets': explicitTargets,
      'options': [
        for (final id in organizations)
          {
            'targetRef': id * 32,
            'name': 'Org $id',
            'communityCode': id,
            'selected': selected.contains(id * 32),
          },
      ],
    });
  }

  @override
  Future<CommunityHangarSharingOutcome> saveHangarSharing(
    String editRef,
    List<String> selectedRefs, {
    bool includeImages = false,
  }) async {
    writes++;
    images = includeImages;
    selected = List.of(selectedRefs);
    return CommunityHangarSharingOutcome(result, error: saveError);
  }
}

Widget _host(_Port port, Locale locale) => MaterialApp(
  theme: buildStarBridgeTheme(
    FutureRestraintStyle.resolve(AppearanceMode.dark),
    locale,
  ),
  locale: locale,
  supportedLocales: AppStrings.supportedLocales,
  localizationsDelegates: const [
    AppStringsDelegate(),
    ...GlobalMaterialLocalizations.delegates,
  ],
  home: Scaffold(
    body: Builder(
      builder: (context) => TextButton(
        onPressed: () => showDialog<bool>(
          context: context,
          builder: (_) => CommunityHangarSharingDialog(port: port),
        ),
        child: const Text('Open'),
      ),
    ),
  ),
);

void main() {
  setUpAll(loadFonts);
  test('CONSENT-STATE #12: unwrapped hangar editor saves changes directly', () async {
    final port = _Port();
    addTearDown(port.changes.close);
    final editor = CommunityOrganizationSharingAdapter(port);
    final draft = await editor.read(null);
    // A concurrent change to untouched B must survive the fresh-snapshot merge.
    port.selected.add('b' * 32);
    final outcome = await editor.save(draft.editRef, null, null, []);
    expect(outcome.status, 'accepted');
    expect(port.writes, 1);
    expect(port.reads, 2);
    expect(port.selected, ['b' * 32]);
  });
  testWidgets(
    'CONSENT-STATE #26: host rejection keeps hangar save visible with reason and permits closing',
    (tester) async {
      final port = _Port()
        ..result = 'rejected'
        ..saveError = 'privacy_local.invisible';
      addTearDown(port.changes.close);
      hangarExplicitSave[port] = () async {
        Future<CommunityHangarSharingOutcome> wrapped(
          Map<String, bool> choices,
          Set<String> changed,
          Future<CommunityHangarSharingOutcome> Function(
            void Function(String?),
            bool Function(),
            Future<bool> Function(Set<String>),
          )
          save,
        ) => save((_) {}, () => true, (_) async => true);
        return wrapped;
      };
      await tester.pumpWidget(_host(port, const Locale('en')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      tester
          .widget<StarBridgeCheckboxTile>(
            find.byWidgetPredicate(
              (w) =>
                  w is StarBridgeCheckboxTile &&
                  w.controlKey == ValueKey('hangar-share-target-${'b' * 32}'),
            ),
          )
          .onChanged!(true);
      await tester.pump();
      await tester.tap(find.byKey(const Key('hangar-sharing-save')));
      await tester.pumpAndSettle();
      final save = find.byKey(const Key('hangar-sharing-save'));
      expect(save, findsOneWidget);
      expect(
        tester
            .widget<StarBridgeActionButton>(
              find.ancestor(
                of: save,
                matching: find.byType(StarBridgeActionButton),
              ),
            )
            .onActivate,
        isNull,
      );
      expect(
        find.text("You're invisible. Go back online to share."),
        findsWidgets,
      );
      tester
          .widget<StarBridgeCheckboxTile>(
            find.byWidgetPredicate(
              (w) =>
                  w is StarBridgeCheckboxTile &&
                  w.controlKey == ValueKey('hangar-share-target-${'b' * 32}'),
            ),
          )
          .onChanged!(false);
      await tester.pump();
      tester
          .widget<StarBridgeCheckboxTile>(
            find.byWidgetPredicate(
              (w) =>
                  w is StarBridgeCheckboxTile &&
                  w.controlKey == ValueKey('hangar-share-target-${'a' * 32}'),
            ),
          )
          .onChanged!(false);
      await tester.pump();
      expect(
        tester
            .widget<StarBridgeActionButton>(
              find.ancestor(
                of: save,
                matching: find.byType(StarBridgeActionButton),
              ),
            )
            .onActivate,
        isNotNull,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  for (final withdraw in [false, true]) {
    testWidgets(
      'image choice is explicit and suppressed on withdrawal $withdraw',
      (tester) async {
        final port = _Port();
        addTearDown(port.changes.close);
        await tester.pumpWidget(_host(port, const Locale('en')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        final option = find.byKey(const ValueKey('hangar-share-images'));
        expect(tester.widget<Checkbox>(option).value, isFalse);
        await tester.tap(
          find.byWidgetPredicate(
            (w) =>
                w is StarBridgeCheckboxTile &&
                w.controlKey == const ValueKey('hangar-share-images'),
          ),
        );
        await tester.pump();
        if (withdraw) {
          await tester.tap(find.text('Org a'));
          await tester.pump();
        }
        await tester.tap(find.byType(FilledButton));
        await tester.pumpAndSettle();
        expect(port.writes, 1);
        expect(port.images, !withdraw);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets('empty confirmed audience does not offer a fictitious revoke', (
    tester,
  ) async {
    final port = _Port()
      ..organizations = []
      ..selected = [];
    addTearDown(port.changes.close);
    await tester.pumpWidget(_host(port, const Locale('zh', 'CN')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('还没有可共享的组织。'), findsOneWidget);
    expect(find.text('停止组织共享'), findsNothing);
    expect(find.text('当前共享组织数：0。'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    expect(port.writes, 0);
  });
  testWidgets(
    'missing server capability explains availability without retry loop',
    (tester) async {
      final port = _Port()..readError = 'upgradeRequired';
      addTearDown(port.changes.close);
      await tester.pumpWidget(_host(port, const Locale('zh', 'CN')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('机库共享需要更新星海舰桥后使用。现有共享设置未改变。'), findsOneWidget);
      // Grey with the reason, never hidden (unusable-control rule).
      final refresh = find.byKey(const Key('hangar-sharing-refresh'));
      expect(refresh, findsOneWidget);
      expect(tester.widget<OutlinedButton>(refresh).onPressed, isNull);
      expect(find.text('需要更新星海舰桥后使用'), findsOneWidget);
      expect(port.writes, 0);
    },
  );
  testWidgets(
    'relay without hangar sharing says hangar sharing is not available yet',
    (tester) async {
      final port = _Port()..readError = 'hangarSharingUnavailable';
      addTearDown(port.changes.close);
      await tester.pumpWidget(_host(port, const Locale('zh', 'CN')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('机库共享暂未开放。现有共享设置未改变。'), findsOneWidget);
      expect(find.text('机库共享需要更新星海舰桥后使用。现有共享设置未改变。'), findsNothing);
      // Grey with the reason, never hidden (unusable-control rule).
      final refresh = find.byKey(const Key('hangar-sharing-refresh'));
      expect(refresh, findsOneWidget);
      expect(tester.widget<OutlinedButton>(refresh).onPressed, isNull);
      expect(find.text('机库共享暂未开放'), findsOneWidget);
      expect(port.writes, 0);
    },
  );
  testWidgets('relay refusing a hangar sharing save says it is not available yet', (
    tester,
  ) async {
    final port = _Port()
      ..result = 'rejected'
      ..saveError = 'hangarSharingUnavailable';
    addTearDown(port.changes.close);
    await tester.pumpWidget(_host(port, const Locale('zh', 'CN')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Org b'));
    await tester.pump();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(port.writes, 1);
    expect(find.text('机库共享暂未开放。现有共享设置未改变。'), findsOneWidget);
  });
  testWidgets('relay without image sharing says image sharing is not available yet', (
    tester,
  ) async {
    final port = _Port()
      ..result = 'rejected'
      ..saveError = 'imageSharingUnavailable';
    addTearDown(port.changes.close);
    await tester.pumpWidget(_host(port, const Locale('zh', 'CN')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Org b'));
    await tester.pump();
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(port.writes, 1);
    expect(find.text('图片共享暂未开放。现有共享设置未改变。'), findsOneWidget);
    expect(find.text('机库共享需要更新星海舰桥后使用。现有共享设置未改变。'), findsNothing);
  });
  testWidgets('legacy empty audience is not presented as confirmed unshared', (
    tester,
  ) async {
    final port = _Port()
      ..organizations = []
      ..selected = []
      ..explicitTargets = false;
    addTearDown(port.changes.close);
    await tester.pumpWidget(_host(port, const Locale('zh', 'CN')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('当前共享组织数：0。'), findsNothing);
    expect(find.text('当前沿用旧版共享规则，尚未设置明确的组织范围。'), findsOneWidget);
    expect(find.text('设为不向组织共享'), findsOneWidget);
    expect(port.writes, 0);
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(port.writes, 1);
    expect(port.selected, isEmpty);
  });
  testWidgets('draft selection is separate from saved sharing status', (
    tester,
  ) async {
    final port = _Port()..selected = [];
    addTearDown(port.changes.close);
    await tester.pumpWidget(_host(port, const Locale('zh', 'CN')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tester.tap(find.text('Org a'));
    await tester.pump();
    expect(find.text('当前共享组织数：0。'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNotNull,
    );
    expect(port.writes, 0);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(port.writes, 0);
  });
  for (final locale in const [
    Locale('zh', 'CN'),
    Locale('zh', 'TW'),
    Locale('en'),
  ]) {
    testWidgets('multi-select fits narrow window ${locale.toLanguageTag()}', (
      tester,
    ) async {
      tester.view.reset();
      tester.view.physicalSize = const Size(420, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final port = _Port();
      addTearDown(port.changes.close);
      await tester.pumpWidget(_host(port, locale));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(port.writes, 0);
      expect(find.byType(StarBridgeCheckboxTile), findsNWidgets(3));
      await tester.ensureVisible(find.text('Org b'));
      await tester.tap(find.text('Org b'));
      await tester.pump();
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(port.selected.toSet(), {'a' * 32, 'b' * 32});
      expect(port.writes, 1);
      expect(port.images, isFalse);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets(
    'unknown write cannot repeat until refreshed; invalidation removes draft',
    (tester) async {
      final port = _Port()..result = 'unknown';
      addTearDown(port.changes.close);
      await tester.pumpWidget(_host(port, const Locale('en')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Org a'));
      await tester.pump();
      expect(find.text('Stop organization sharing'), findsOneWidget);
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(port.selected, isEmpty);
      expect(find.byType(FilledButton), findsNothing);
      expect(port.writes, 1);
      await tester.tap(find.byKey(const Key('hangar-sharing-refresh')));
      await tester.pumpAndSettle();
      // CONSENT-STATE #12: the unwrapped save rereads the snapshot to merge
      // only the changes, so the refresh is the third read.
      expect(port.reads, 3);
      port.changes.add(null);
      await tester.pumpAndSettle();
      expect(find.byType(StarBridgeCheckboxTile), findsNothing);
      expect(find.byType(FilledButton), findsNothing);
    },
  );
}
