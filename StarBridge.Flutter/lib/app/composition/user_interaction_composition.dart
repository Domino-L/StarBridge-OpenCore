import 'package:flutter/foundation.dart';

import '../../features/account/account_models.dart';
import '../../features/common/bridge_user_interaction.dart';
import '../../platform/bridge/bridge_client_session.dart';

BridgeUserInteraction composeUserInteractions(
  BridgeClientSession session,
  ValueListenable<AccountProjection> account,
) => BridgeUserInteraction(session);
