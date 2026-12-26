import 'package:flutter/widgets.dart';

import '../../features/account/account_login_dialog.dart';
import '../../features/account/account_module.dart';
import '../../features/account/sign_in_verification.dart';
import '../shell/chrome/shell_chrome_projection.dart';

/// Decides whether the shell repeats a connection issue in its banner. A
/// sign-in waiting for the game identity is reported where it can be acted
/// on: the sign-in dialog, the account page and the account menu. Any other
/// refused sign-in is left to the dialog only while that is open.
class AccountConnectionNotice extends StatelessWidget {
  const AccountConnectionNotice({
    required this.account,
    required this.issue,
    required this.child,
    super.key,
  });

  final AccountModule account;
  final ConnectionIssueProjection issue;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final code = issue.detailSource?.code;
    if (signInAwaitsVerification(code)) return const SizedBox.shrink();
    // One shape for every issue: the notice keeps its retry in progress when
    // the issue changes underneath it.
    return ValueListenableBuilder(
      valueListenable: accountLoginDialogOpen(account),
      builder: (_, loginOpen, notice) =>
          loginOpen && code != null ? const SizedBox.shrink() : notice!,
      child: child,
    );
  }
}
