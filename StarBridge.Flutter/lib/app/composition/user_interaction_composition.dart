import 'package:flutter/foundation.dart';

import '../../features/account/account_models.dart';
import '../../features/common/bridge_user_interaction.dart';
import '../../platform/bridge/bridge_client_session.dart';

/// Profile lookups go public only while no account is signed in (D537).
BridgeUserInteraction composeUserInteractions(
  BridgeClientSession session,
  ValueListenable<AccountProjection> account,
) => BridgeUserInteraction(
  session,
  allowPublicLookup: () {
    final current = account.value;
    return !current.isSignedIn && !current.isLegacyAccount;
  },
);
