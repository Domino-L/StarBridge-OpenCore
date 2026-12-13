import 'package:flutter/services.dart';

import 'window_generation.dart';
import '../../features/direct_messages/direct_messages_contract.dart';
import 'social_window_codec.dart';

bool validWindowHistory(Map args) =>
    args['before'] is int &&
    args['after'] is int &&
    (args['before'] as int) >= 0 &&
    (args['after'] as int) >= 0;

Future<Map<String, Object?>> readWindowHistory(
  DirectMessagesPort port,
  String ref,
  Map args, {
  WindowGeneration? generation,
}) async => encodeDirectPage(
  await (generation ?? WindowGeneration()).guarded(
    () => port.history(
      ref,
      before: args['before'] as int,
      after: args['after'] as int,
    ),
  ),
);

Future<Object?> windowReadResponse(Future<Object?> Function() read) async {
  try {
    return await read();
  } on DirectReadFailure catch (failure) {
    const codes = {
      'forbidden',
      'identity_unavailable',
      'target_changed',
      'not_migrated',
      'data_invalid',
      'unavailable',
      'limit',
      'outcome_unknown',
    };
    throw PlatformException(
      code:
          'messages.read.${codes.contains(failure.code) ? failure.code : 'unavailable'}',
    );
  }
}
