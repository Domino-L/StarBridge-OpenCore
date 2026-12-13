import 'package:flutter/services.dart';

import '../../features/direct_messages/direct_messages_module.dart';

Future<Object?> receiveSocialWindowRpc(
  Future<Object?> Function() handle,
) async {
  try {
    return await handle();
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
