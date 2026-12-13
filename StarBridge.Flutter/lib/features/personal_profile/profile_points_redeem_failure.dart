/// 0.7.4: the message for a citizen points redemption the server refused,
/// where the profile has one to show. The points shop page is not built yet;
/// it uses this mapping so the wording stays in one place.
///
/// `backfill_pending` (V35 R2 P1-2): a favorite showcase is not sold while the
/// owner's existing showcases are still being counted; nothing was charged.
String? pointsRedeemFailureKey(String? code) => switch (code) {
  'backfill_pending' => 'points.redeem.backfillPending',
  _ => null,
};
