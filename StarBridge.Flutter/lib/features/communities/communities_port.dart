import '../common/sanction.dart';
import 'community_directory_models.dart';

final class CommunityFailure implements Exception {
  const CommunityFailure(this.code) : beforeDispatch = false, reason = null;
  const CommunityFailure.beforeDispatch(this.code, {this.reason})
    : beforeDispatch = true;

  final bool beforeDispatch;
  final String code;
  final String? reason;
}

/// Optional detail for clients that can return a structured refusal.
abstract interface class CommunityCommandDetails {
  Future<(String, Sanction?)> executeDetailed(String action, String targetRef);
}

Future<(String, Sanction?)> executeCommunityCommand(
  CommunitiesPort port,
  String action,
  String targetRef,
) async {
  try {
    if (port case CommunityCommandDetails commands) {
      return await commands.executeDetailed(action, targetRef);
    }
    return (await port.execute(action, targetRef), null);
  } catch (_) {
    return ('unknown', null);
  }
}

abstract interface class CommunitiesPort {
  Stream<void> get invalidations;
  Future<CommunityDirectory> read({
    required String view,
    required String query,
    String? after,
    String? filters,
  });

  /// `accepted`, `rejected` or `unknown`; or a definite relay refusal the page
  /// explains instead: `identityRequired` (game identity not verified),
  /// `identityAmbiguous` (a name maps to several accounts), or
  /// `ownerTransferRequired` (leave only).
  Future<String> execute(String action, String targetRef);
  Future<void> close();
}

final class UnavailableCommunities implements CommunitiesPort {
  @override
  Stream<void> get invalidations => const Stream.empty();
  @override
  Future<CommunityDirectory> read({
    required String view,
    required String query,
    String? after,
    String? filters,
  }) async => throw const CommunityFailure('unavailable');
  @override
  Future<String> execute(String action, String targetRef) async => 'rejected';
  @override
  Future<void> close() async {}
}
