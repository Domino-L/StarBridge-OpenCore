import 'event_scope_editor.dart';

/// A host conflict terminates the old journal before any fallible readback.
Future<void> settleEventHostConflict({
  required void Function()? terminate,
  required Future<void> Function() refresh,
  required bool Function() current,
  required Map<String?, EventSharingChoice> edits,
  required bool Function(String?) exists,
  required EventSharingChoice Function(String?) choice,
  required Future<bool> Function(Map<String?, EventSharingChoice>) save,
}) async {
  terminate?.call();
  await refresh();
  if (!current()) return;
  final narrowed = <String?, EventSharingChoice>{};
  for (final entry in edits.entries) {
    if (!exists(entry.key)) continue;
    final server = choice(entry.key);
    final mask = entry.value.effectiveTypes & server.effectiveTypes;
    narrowed[entry.key] = mask == server.effectiveTypes
        ? server
        : EventSharingChoice(enabled: mask != 0, selectedTypes: mask);
  }
  if (narrowed.isNotEmpty) await save(narrowed);
}
