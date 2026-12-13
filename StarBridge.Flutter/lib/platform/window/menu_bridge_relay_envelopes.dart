import '../bridge/bridge_envelope.dart';

// The menu relay's answers (split out of menu_bridge_relay.dart; unchanged).

BridgeEnvelope menuRelayError(
  BridgeEnvelope request,
  String id,
  String code, {
  bool retryable = false,
  Map<String, Object?> payload = const {},
}) => BridgeEnvelope(
  protocolVersion: request.protocolVersion,
  messageType: 'response',
  name: request.name,
  correlationId: id,
  sessionGeneration: request.sessionGeneration,
  payload: payload,
  status: 'error',
  error: BridgeErrorBody(code: code, message: code, retryable: retryable),
);

BridgeEnvelope menuRelayAnswer(
  BridgeEnvelope request,
  String id, {
  required String status,
  int? generation,
  Map<String, Object?> payload = const {},
  BridgeAccountContext? owner,
}) => BridgeEnvelope(
  protocolVersion: request.protocolVersion,
  messageType: 'response',
  name: request.name,
  correlationId: id,
  sessionGeneration: generation ?? request.sessionGeneration,
  accountContext: owner,
  payload: payload,
  status: status,
);
