import 'dart:async';

import 'package:flutter/foundation.dart';

import 'community_join_offer.dart';
import 'community_sharing.dart';
import 'local_privacy_controller.dart';
import 'local_privacy_port.dart';
import 'local_privacy_scoped_save.dart';
import 'organization_privacy_default.dart';
import 'privacy_change_queue.dart';

final _queues = Expando<PrivacyChangeQueue>();
PrivacyChangeQueue privacyQueueFor(LocalPrivacyController c) =>
    _queues[c] ??= PrivacyChangeQueue();

/// Shared by both routes. Writes retain scoped save/publication and epoch guards.
class OrganizationPrivacyEditor extends ChangeNotifier {
  OrganizationPrivacyEditor(this.controller, LocalPrivacyPort port)
    : _store = port is OrganizationPrivacyDefaultPort
          ? port as OrganizationPrivacyDefaultPort
          : null {
    controller.addListener(_changed);
  }
  final LocalPrivacyController controller;
  final OrganizationPrivacyDefaultPort? _store;
  int? _fields;
  int _epoch = -1;
  int _sequence = 0;
  bool _reading = false, writing = false;

  /// After a choice of his was saved here.
  void Function(CommunitySharingTarget)? onChosen;
  String? error;
  int get fields => _fields ?? 0;
  Future<void> get settled => privacyQueueFor(controller).settled;
  bool get ready => _fields != null && _epoch == controller.scopeEpoch;
  bool get canEdit =>
      ready &&
      controller.canEdit &&
      !controller.communityTargetsFailed &&
      controller.savedSettings?.publicationEnabled != false;

  /// The organizations he has chosen for. Any other shares nothing, and a new
  /// default does not reach it.
  List<CommunitySharingScope> get scopes => [
    for (final target
        in controller.communityTargets?.communities ??
            const <CommunitySharingTarget>[])
      ?controller.savedSettings?.communities?.where(target.matches).firstOrNull,
  ];

  void _changed() {
    if (_epoch != controller.scopeEpoch) {
      _epoch = controller.scopeEpoch;
      _fields = null;
      _reading = false;
      error = null;
      privacyQueueFor(controller).retire();
    }
    if (!ready &&
        !_reading &&
        controller.canEdit &&
        controller.communityTargets != null &&
        !controller.communityTargetsFailed) {
      _reading = true;
      unawaited(_load(_epoch));
    }
  }

  void initialize() => _changed();
  Future<void> _load(int epoch) async {
    try {
      final stored = await _store?.readOrganizationDefault();
      if (epoch != controller.scopeEpoch) return;
      final initial =
          stored ??
          majorityDefault(
            (controller.savedSettings?.communities ?? []).where(
              (scope) => controller.communityTargets!.communities.any(
                (t) => t.matches(scope),
              ),
            ),
          );
      if (stored == null) await _store?.writeOrganizationDefault(initial);
      if (epoch != controller.scopeEpoch) return;
      _fields = initial;
      _changed();
    } catch (_) {
      if (epoch == controller.scopeEpoch) {
        error = 'settings.v2.privacy.saveFailed';
      }
    } finally {
      if (epoch == controller.scopeEpoch) {
        _reading = false;
        notifyListeners();
      }
    }
  }

  CommunitySharingScope choice(CommunitySharingTarget target) =>
      (controller.savedSettings?.communities ?? [])
          .where(target.matches)
          .firstOrNull ??
      controller.joinOffer(target)?.copyWith(retireGroups: true) ??
      target.choice();

  /// The parent privacy page must not submit these same edits a second time.
  Future<bool> save(CommunitySharingScope scope) async {
    if (!canEdit ||
        !(controller.communityTargets?.communities.any(
              (t) => t.matches(scope),
            ) ??
            false)) {
      return false;
    }
    writing = true;
    try {
      if (!scopes.any((row) => row.code == scope.code)) {
        final epoch = controller.scopeEpoch;
        final first = await controller.withCurrentLimits(scope);
        if (first == null || epoch != controller.scopeEpoch) return false;
        scope = first;
      }
      if (controller.draft?.communities == null) {
        controller.openCommunityChoices();
      }
      if (!controller.editCommunity(scope)) return false;
      final ok = await controller.saveOrganization(scope.code);
      if (!ok) {
        controller.discardOrganization(scope.code);
      } else if (controller.communityTargets?.communities
              .where((target) => target.matches(scope))
              .firstOrNull
          case final target?) {
        onChosen?.call(target);
      }
      return ok;
    } finally {
      writing = false;
    }
  }

  void change(String id, Future<bool> Function() submit) {
    final epoch = controller.scopeEpoch;
    privacyQueueFor(controller).change(
      field: 'org-$id-${_sequence++}',
      group: 'organizations',
      value: true,
      confirmed: () => false,
      submit: (_) =>
          epoch == controller.scopeEpoch ? submit() : Future.value(false),
      failure: () => controller.errorKey ?? 'settings.v2.privacy.saveFailed',
    );
  }

  Future<bool> setDefault(int next) async {
    if (!canEdit) return false;
    final epoch = controller.scopeEpoch;
    final changed = applyDefault(fields, next, scopes);
    for (final scope in changed) {
      final target = controller.communityTargets!.communities
          .where((t) => t.matches(scope))
          .first;
      final saved = (controller.savedSettings?.communities ?? [])
          .where(target.matches)
          .firstOrNull;
      if (saved?.fields != scope.fields && !await save(scope)) return false;
      if (epoch != controller.scopeEpoch) return false;
    }
    try {
      await _store?.writeOrganizationDefault(next);
      if (epoch != controller.scopeEpoch) return false;
      _fields = next;
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> setSelection(
    Iterable<CommunitySharingTarget> targets,
    int bits,
  ) async {
    final epoch = controller.scopeEpoch;
    for (final target in targets) {
      if (epoch != controller.scopeEpoch ||
          !await save(choice(target).copyWith(fields: bits))) {
        return false;
      }
    }
    return true;
  }

  @override
  void dispose() {
    controller.removeListener(_changed);
    super.dispose();
  }
}
