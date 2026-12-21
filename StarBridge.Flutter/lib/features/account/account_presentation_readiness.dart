import 'account_module.dart';

/// Optional: whether the shell's call sign and photo are final for this
/// session (read, failed, or not applicable). Notified through [projection].
abstract interface class AccountPresentationReadiness {
  bool get presentationSettled;
}

extension AccountPresentationSettled on AccountModule {
  bool get presentationSettled => switch (this) {
    final AccountPresentationReadiness readiness =>
      readiness.presentationSettled,
    _ => true,
  };
}
