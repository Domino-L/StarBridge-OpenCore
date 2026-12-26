import '../../features/account/sign_in_verification.dart';
import '../../features/onboarding/bridge_online_review_adapter.dart';
import '../../platform/bridge/bridge_client_session.dart';

/// The Host keeps an authorized sign-in that failed the identity check. Its
/// revision, not an installed account, owns the verification.
PrepareSignInVerification? composeSignInVerification(
  BridgeClientSession? session,
) => session == null
    ? null
    : () async {
        final review = BridgeOnlineReviewAdapter(session);
        final snapshot = await review.read();
        return snapshot.revision == null
            ? null
            : (port: review.gameIdentity, handle: snapshot.localHandle);
      };
