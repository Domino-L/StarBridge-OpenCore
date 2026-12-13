import 'package:flutter/services.dart';

import '../../shared/draft_flush.dart';
import 'window_draft_authority.dart';
import 'window_generation.dart';

/// Keep the secondary's latest failed writes ahead of the primary disk flush.
WindowDraftFlushBinding? bindWindowDraftFlush(
  String kind,
  MethodChannel channel,
  WindowDraftAuthority authority,
  WindowGeneration generation,
) => kind == 'messages'
    ? WindowDraftFlushBinding(channel, authority, generation)
    : null;

final class WindowDraftFlushBinding {
  WindowDraftFlushBinding(this.channel, this.authority, this.generation) {
    DraftFlushRegistry.stores.add(flush);
  }
  final MethodChannel channel;
  final WindowDraftAuthority authority;
  final WindowGeneration generation;
  Future<void> flush() => flushDraftStores([
    () async {
      if (await generation.guarded(
            () => channel.invokeMethod<bool>('flushDrafts'),
          ) !=
          true) {
        throw StateError('draft.secondary_flush_failed');
      }
    },
    authority.flush,
  ]);
  void dispose() => DraftFlushRegistry.stores.remove(flush);
}
