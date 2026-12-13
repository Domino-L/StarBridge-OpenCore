import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/bridge/bridge_envelope.dart';
import 'account_payload_decoder.dart';
import 'bridge_account_events.dart';

/// Validate the Host's sign-out reply and adopt its control generation.
Future<void> executeHostLogout(
  BridgeClientSession session,
  BridgeAccountContext context,
) async {
  final response = await session.request(
    'account.logout',
    payload: const {'schemaVersion': 1},
    accountContext: context,
  );
  AccountPayloadDecoder.requireSchema(response.payload);
  if (response.payload['state'] == 'signedIn' ||
      response.payload['state'] == 'legacySignedIn') {
    throw const BridgeRemoteException('account.logout_incomplete');
  }
  if (response.payload['state'] != 'signedOut') {
    throw const BridgeFormatException('Logout confirmation is missing.');
  }
  adoptAccountControlGeneration(session, response);
}
