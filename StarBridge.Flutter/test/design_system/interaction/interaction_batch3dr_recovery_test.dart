import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_interaction/starbridge_interaction.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_activation_origin.dart';
import 'package:starbridge_flutter/design_system/interaction/starbridge_switch.dart';
import 'package:starbridge_flutter/features/settings/in_memory_sync_privacy_adapter.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_controller.dart';
import 'package:starbridge_flutter/features/settings/local_privacy_settings.dart';
import 'package:starbridge_flutter/features/settings/privacy_publication_port.dart';
import 'package:starbridge_flutter/features/settings/privacy_settings_page.dart';
import 'package:starbridge_flutter/features/settings/privacy_v2_scope.dart';
import 'package:starbridge_flutter/features/settings/sync_privacy_module.dart';
import 'package:starbridge_flutter/features/settings/v2/settings_layout.dart';

import '../../features/settings/privacy_publication_recovery_ui_test.dart'
    as original;
import 'interaction_batch3do_test.dart' as fixture;
import 'interaction_batch3dr_test.dart';

class RecoveringPort extends original.RecoveryPrivacy {
  RecoveringPort() {
    snapshot = LocalPrivacySnapshot(
      revision: snapshot.revision,
      settings: snapshot.settings!.copyWith(publicationEnabled: false),
    );
  }
  final writeGate = Completer<void>();
  final applyGate = Completer<void>();
  bool readFails = false;
  final requests = <String>[];
  final submitted = <LocalPrivacySettings>[];
  final writeSources = <InteractionSource>[];
  final applySources = <InteractionSource>[];

  @override
  Future<LocalPrivacySnapshot> save(LocalPrivacySettings settings) async {
    writes++;
    submitted.add(settings);
    writeSources.add(currentStarBridgeActivationSource);
    await writeGate.future;
    return snapshot = LocalPrivacySnapshot(
      revision: snapshot.revision + 1,
      settings: settings,
    );
  }

  @override
  Future<PrivacyPublicationView> publication(
    String action, {
    int? revision,
    bool firstOfficialDefault = false,
  }) async {
    requests.add(action);
    if (readFails && action == 'status') {
      throw StateError('synthetic status unavailable');
    }
    if (action == 'apply') {
      applySources.add(currentStarBridgeActivationSource);
      await applyGate.future;
    }
    return super.publication(
      action,
      revision: revision,
      firstOfficialDefault: firstOfficialDefault,
    );
  }
}

void main() {
  setUpAll(fixture.loadFonts);
  for (final suite in InteractionSuite.values) {
    for (final readStatus in [false, true]) {
      for (final source in ['pointer', 'keyboard', 'reader']) {
        testWidgets(
          '$suite $source embedded recovery readStatus=$readStatus keeps pending visible and preserves original writes',
          (t) async {
            fixture.size(t, const Size(1000, 900));
            final semantics = t.ensureSemantics();
            final p = RecoveringPort();
            final c = LocalPrivacyController(p);
            final sync = createSyncPrivacyModule(
              InMemorySyncPrivacyAdapter.forReview(),
            );
            await sync.initialize();
            try {
              await t.pumpWidget(
                editorApp(
                  PrivacySettingsPage(localPrivacy: c, syncPrivacy: sync),
                  suite,
                ),
              );
              await editorFrames(t);
              if (readStatus) {
                p.readFails = true;
                await c.refreshPublication();
                await c.refreshPublication();
                expect(c.publicationReadFailures, 2);
                p.readFails = false;
                await c.refreshPublication();
                expect(c.publicationReadFailures, 0);
                await t.pump();
              }
              final saved = p.snapshot;
              final expected = saved.settings!.copyWith(
                publicationEnabled: true,
              );
              expect(p.writes, 0);
              final before = p.requests.length;
              final queue = t
                  .widget<PrivacyV2Scope>(find.byType(PrivacyV2Scope))
                  .queue;
              const id = 'privacy-live-sharing';
              final row = find.byKey(settingsRowKey(id));
              final target = find.descendant(
                of: row,
                matching: find.byType(SuitePressable),
              );
              await fixture.act(t, target, source, '共享我的游戏状态');
              await editorFrames(t, 2);

              void expectPending() {
                expect(queue.pending(id), isTrue);
                expect(queue.busy, isTrue);
                expect(queue.value(id, false), isTrue);
                final saving = find.descendant(
                  of: row,
                  matching: find.text(
                    AppStrings.of(t.element(row)).text('privacy.local.saving'),
                  ),
                );
                expect(saving, findsOneWidget);
                final rect = t.getRect(saving);
                expect(rect.top, greaterThanOrEqualTo(0));
                expect(rect.bottom, lessThanOrEqualTo(900));
                expect(
                  t
                      .widget<StarBridgeSwitch>(
                        find.descendant(
                          of: row,
                          matching: find.byType(StarBridgeSwitch),
                        ),
                      )
                      .value,
                  isTrue,
                );
                expect(p.writes, 1);
                expect(p.submitted.single.toJson(), expected.toJson());
              }

              expectPending();
              expect(c.saving, isTrue);
              expect(p.snapshot, same(saved));
              expect(p.requests.skip(before), isEmpty);

              // A recovered status read must not lose or replay the queued
              // write. Keep pending visible through save AND publication.
              p.writeGate.complete();
              await editorFrames(t, 2);
              expectPending();
              expect(c.publicationBusy, isTrue);
              expect(p.requests.skip(before), ['apply']);
              p.applyGate.complete();
              await editorFrames(t);
              expect(queue.busy, isFalse);
              expect(queue.pending(id), isFalse);
              expect(queue.errors, isEmpty);
              expect(p.writes, 1);
              expect(p.submitted, hasLength(1));
              expect(p.requests.skip(before), ['apply']);
              final origin = source == 'pointer'
                  ? InteractionSource.pointer
                  : InteractionSource.keyboard;
              expect(p.writeSources, [origin]);
              expect(p.applySources, [origin]);
              expect(p.snapshot.settings!.toJson(), expected.toJson());
              expect(c.savedSettings!.toJson(), expected.toJson());
              expect(c.publicationView.state, 'applied');
              expect(c.publicationView.revision, saved.revision + 1);
              expect(c.dirty, isFalse);
              expect(
                find.descendant(
                  of: row,
                  matching: find.text(
                    AppStrings.of(t.element(row)).text('privacy.local.saving'),
                  ),
                ),
                findsNothing,
              );
              expect(t.takeException(), isNull);
            } finally {
              if (!p.writeGate.isCompleted) p.writeGate.complete();
              if (!p.applyGate.isCompleted) p.applyGate.complete();
              await editorFrames(t, 2);
              await t.pumpWidget(const SizedBox.shrink());
              await editorFrames(t, 2);
              c.dispose();
              sync.dispose();
              semantics.dispose();
            }
          },
          timeout: const Timeout(Duration(seconds: 45)),
        );
      }
    }
  }
}
