import '../../features/account/account_module.dart';
import '../../shared/draft_flush.dart';
import '../social_windows/window_draft_authority.dart';
import '../preferences/app_preferences_port.dart';

// Host reconnects replace compositions, not the runtime's draft writer.
final _writers = Expando<WindowDraftAuthority>();
final _leases = Expando<int>();
final _accountWriters = Expando<WindowDraftAuthority>();
void bindConversationDrafts(
  AccountModule account,
  AppPreferencesPort lifetime,
) {
  final authority = _writers[lifetime] ??= WindowDraftAuthority();
  _leases[authority] = (_leases[authority] ?? 0) + 1;
  _accountWriters[account] = authority;
  DraftFlushRegistry.stores.add(authority.flush);
}

WindowDraftAuthority conversationDraftAuthority(AccountModule account) =>
    _accountWriters[account]!;

void retireConversationDrafts(AccountModule account) {
  final authority = conversationDraftAuthority(account);
  final leases = _leases[authority] ?? 0;
  if (leases > 1) {
    _leases[authority] = leases - 1;
    return;
  }
  _leases[authority] = 0;
  try {
    authority.flush();
    DraftFlushRegistry.stores.remove(authority.flush);
  } catch (_) {
    // A replaced composition's dirty store still participates in full exit.
  }
}
