import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_checkbox_tile.dart';
import 'package:starbridge_flutter/design_system/styles/future_restraint_style.dart';
import 'package:starbridge_flutter/design_system/theme/theme_builder.dart';
import 'package:starbridge_flutter/design_system/tokens/color_tokens.dart';
import 'package:starbridge_flutter/features/hangar/bridge_local_hangar.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_port.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_save_panel.dart';
import 'package:starbridge_flutter/features/hangar/local_hangar_reconciliation.dart';

import 'package:starbridge_flutter/platform/bridge/bridge_client_session.dart';

import 'bridge_local_hangar_test.dart' show LocalConnection;

void main() {
  for (final locale in [
    const Locale('zh', 'CN'),
    const Locale('zh', 'TW'),
    const Locale('en'),
  ]) {
    for (final (phase, count, movesToFormer) in [
      ('complete', 2, false),
      ('complete', 1, null),
      ('complete', 1, false),
      ('needsReview', 1, false),
      ('complete', 0, null),
      ('complete', 0, true),
      ('complete', 2, true),
    ]) {
      testWidgets('save consent: $locale $phase $count $movesToFormer', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(360, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final fallback = PanelPort(movesToFormer: movesToFormer);
        LocalConnection? connection;
        LocalHangarPort port = fallback;
        if (phase == 'complete' && count == 1) {
          connection = LocalConnection()
            ..singleShipScan = true
            ..singleShipMovesToFormer = movesToFormer;
          final session = BridgeClientSession(
            connection: connection,
            sessionGeneration: 7,
          )..acceptHostCapabilities(['hangar.localReconciliation']);
          addTearDown(session.close);
          port = BridgeLocalHangar(session);
        }
        var saved = 0;
        await tester.pumpWidget(
          MaterialApp(
            locale: locale,
            supportedLocales: const [
              Locale('zh', 'CN'),
              Locale('zh', 'TW'),
              Locale('en'),
            ],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: buildStarBridgeTheme(
              FutureRestraintStyle.resolve(AppearanceMode.dark),
              locale,
            ),
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(12),
                child: LocalHangarSavePanel(
                  port: port,
                  view: {
                    'operationId': 'scan',
                    'shipCount': count,
                    'phase': phase,
                    if (connection != null)
                      'ships': [
                        {
                          'title': movesToFormer == null
                              ? 'Pledge B'
                              : 'Pledge A',
                        },
                      ],
                  },
                  onSaved: () => saved++,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final button = find.byKey(const Key('local-hangar-save'));
        final checkbox = find.byKey(const Key('local-hangar-confirm'));
        if (count == 0 || movesToFormer != false) {
          final text = switch ((count == 0, locale.countryCode)) {
            (true, 'CN') => '确认清空本机机库',
            (true, 'TW') => '確認清空本機機庫',
            (true, _) => 'Confirm emptying this device’s hangar',
            (false, 'CN') => '确认移除不在机库里的舰船',
            (false, 'TW') => '確認移除不在機庫裡的艦船',
            (false, _) => 'Confirm removing ships no longer in the hangar',
          };
          expect(find.text(text), findsOneWidget);
          expect(tester.widget<FilledButton>(button).onPressed, isNull);
          await tester.tap(
            find.ancestor(
              of: checkbox,
              matching: find.byType(StarBridgeCheckboxTile),
            ),
          );
          await tester.pumpAndSettle();
        } else {
          expect(checkbox, findsNothing);
        }
        expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
        await tester.tap(button);
        await tester.pumpAndSettle();
        expect(fallback.confirmed, count == 0);
        if (connection != null) {
          expect(
            connection.requests.map((request) => request.name),
            containsAll(['hangarReader.removals', 'hangarReader.save']),
          );
        }
        expect(saved, 1);
        expect(tester.takeException(), isNull);
      });
    }
  }
}

class PanelPort implements LocalHangarPort, LocalHangarReconciliationPort {
  PanelPort({this.movesToFormer = false});
  final bool? movesToFormer;
  @override
  bool get reconciliationAvailable => true;
  @override
  Future<LocalHangarRemovalPreview> previewRemovals(
    String operationId,
    int expectedRevision,
  ) async =>
      (groups: const <LocalHangarRemovalGroup>[], movesToFormer: movesToFormer);
  @override
  Future<LocalHangarSnapshot> saveResolved(
    String operationId,
    int expectedRevision, {
    required List<String> removedShipIds,
    bool confirmEmpty = false,
  }) => save(operationId, expectedRevision, confirmEmpty: confirmEmpty);
  bool confirmed = false;
  @override
  Future<LocalHangarSnapshot> read() async => const LocalHangarSnapshot(
    revision: 1,
    ships: [LocalHangarShip(id: "saved", title: "Saved ship")],
  );
  @override
  Future<LocalHangarSnapshot> save(
    String operationId,
    int expectedRevision, {
    bool confirmEmpty = false,
  }) async {
    confirmed = confirmEmpty;
    return LocalHangarSnapshot(
      revision: 1,
      operationId: operationId,
      ships: const [],
    );
  }
}
