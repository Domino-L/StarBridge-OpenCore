import 'community_chat_controller.dart';

/// Per lapse: absent, renewing (the reread and its retry), or spent.
final _lapse = Expando<bool>();

extension CommunityChatReceiptRenewal on CommunityChatController {
  /// True when a read just renewed the references and the report should run
  /// again. Once per lapse: if it is refused after that, the notice shows.
  Future<bool> renewLapsedReceipt() async {
    if (receiptError != 'refreshRequired') {
      if (receiptError == null) _lapse[this] = null;
      return false;
    }
    if (_lapse[this] != null) {
      // The retry after the reread was refused too: give up on this lapse.
      _lapse[this] = false;
      return false;
    }
    if (loading) return false;
    _lapse[this] = true;
    // A plain read only fetches messages after the last one, so the lapsed
    // references on screen would stay. Take the latest page again instead.
    renewMessageReferences();
    final read = await refresh(silent: true);
    if (read == null) {
      _lapse[this] = false;
      return false;
    }
    // Fresh references: the next report (retry or the read the reload just
    // scheduled) may go out. A refusal after this ends the lapse above.
    if (receiptError == 'refreshRequired') receiptError = null;
    return true;
  }

  /// The user's own retry starts a fresh lapse: reread once more if needed.
  void forgetReceiptLapse() => _lapse[this] = null;

  /// A lapsed reference is first renewed and retried without a word; only
  /// a refusal after that, or any other failure, shows the notice.
  bool get receiptNoticeDue =>
      receiptError != null &&
      (receiptError != 'refreshRequired' || _lapse[this] == false);
}
