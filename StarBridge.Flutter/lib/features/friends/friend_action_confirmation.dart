/// Removing or blocking a friend requires explicit confirmation.
bool friendActionNeedsConfirm(String action) =>
    action == 'remove' || action == 'block';
