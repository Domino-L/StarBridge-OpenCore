import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/settings/event_scope_editor.dart';
import 'package:starbridge_flutter/features/settings/event_sharing_controller.dart';
import 'package:starbridge_flutter/features/settings/event_save_settlement.dart';

import 'event_sharing_workspace_fixture.dart';

/// A frozen wire intent for historical settlement regressions. It deliberately
/// exercises the controller's explicit-save contract, independently of UI timing.
/// Actual per-gesture behavior is covered by privacy_editors_instant_test.dart.
class FrozenEventIntentFixture {
  EventSharingController? _controller;
  String? _owner;
  int? _revision;
  final _memberships = <String, String>{};
  final _before = <String?, EventSharingChoice>{};
  final _edits = <String?, EventSharingChoice>{};
  final _revisions = <String?, int>{};

  void capture(WidgetTester t, String scope, EventSharingChoiceEdit apply) {
    final dynamic workspace = t.state(find.byType(EventSharingTestWorkspace));
    final c = _controller = workspace.controller as EventSharingController;
    c.changes.retire();
    final code = scope == 'room' ? null : scope;
    _owner ??= c.accountKey;
    _revision ??= c.snapshot!['revision'] as int;
    for (final target in c.targets!.communities) {
      _memberships.putIfAbsent(target.code, () => target.joinedAt);
    }
    for (final key in <String?>[
      null,
      ...c.targets!.communities.map((row) => row.code),
    ]) {
      if (!_edits.containsKey(key)) {
        _before[key] = c.choice(key);
        _revisions[key] = c.snapshot!['revision'] as int;
      }
    }
    _edits[code] = apply(_edits[code] ?? c.choice(code));
  }

  Future<bool> submit() async {
    final c = _controller!;
    if (c.accountKey != _owner) return false;
    final attempt = EventSaveAttempt();
    final outcome = await c.saveChoicesOutcome(
      Map.of(_edits),
      omitUnconfirmedCommunities: true,
      displayedCodes: _memberships.keys,
      basis: EventSaveBasis(
        revision: _revision!,
        memberships: _memberships,
        choices: _before,
        edits: _edits,
        revisions: _revisions,
      ),
      attempt: attempt,
    );
    if (outcome == EventSaveOutcome.conflict || attempt.conflict) {
      c.changes.report('settings.privacy.events.settlementConflict');
    }
    if (outcome == EventSaveOutcome.saved ||
        outcome == EventSaveOutcome.conflict ||
        attempt.conflict) {
      _owner = null;
      _revision = null;
      _memberships.clear();
      _before.clear();
      _edits.clear();
      _revisions.clear();
    }
    return outcome == EventSaveOutcome.saved && !attempt.conflict;
  }
}
