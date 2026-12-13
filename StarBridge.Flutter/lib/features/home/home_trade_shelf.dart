import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'home_live_data.dart';
import 'home_shelf_data.dart';

/// 交易: my visible listings, the ones with a trade in progress first
/// (marked blue). The title says how many people need you, from the trading
/// hall's existing attention count, not split per card (user D128 甲). No
/// "收货单" in this version (user D127). Null leaves the row out: no trading
/// hall, local mode, no SCM sign-in, or the listings were never read.
HomeShelfData? homeTradeShelf(
  BuildContext context, {
  required HomeLiveData data,
  required bool compact,
}) {
  final listings = data.listings;
  final kind = data.accountKind();
  if (listings == null ||
      !listings.available ||
      kind == HomeAccountKind.local ||
      kind == HomeAccountKind.legacy) {
    return null;
  }
  final rows = listings.rows;
  if (rows == null) return null;
  final strings = AppStrings.of(context);
  String count(String key, int n) =>
      strings.text(key).replaceFirst('{n}', '$n');
  final buying = rows.where((row) => row.buying).length;
  final swaps = rows.where((row) => row.swap).length;
  final selling = rows.length - buying - swaps;
  final contacts = data.marketAttention?.value ?? 0;
  return HomeShelfData(
    id: HomeShelfId.trade,
    cardWidth: 300,
    countTotal: false,
    countImportant: false,
    headline: contacts > 0 ? count('home.trade.contacts', contacts) : null,
    countDetail: rows.isEmpty
        ? null
        : [
            if (selling > 0) count('home.trade.sellingCount', selling),
            if (buying > 0) count('home.trade.buyingCount', buying),
            if (swaps > 0) count('home.trade.swapCount', swaps),
          ].join(' · '),
    emptyText: strings.text('home.trade.empty'),
    onOpenAll: () => listings.open(context),
    cards: [
      for (final row in rows)
        HomeShelfCard(
          id: 'listing-${row.id}',
          important: row.ongoing,
          onOpen: () => listings.open(context),
          builder: (_) => HomeListingCard(listing: row, compact: compact),
        ),
    ],
  );
}

class HomeListingCard extends StatelessWidget {
  const HomeListingCard({
    required this.listing,
    required this.compact,
    super.key,
  });

  final HomeListing listing;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final colors = context.tokens.colors;
    final small = TextStyle(
      fontSize: compact ? 12 : 13,
      color: colors.textSecondary,
    );
    return Padding(
      padding: EdgeInsets.all(compact ? 14 : 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: strings.text(
                    listing.swap
                        ? 'home.trade.swap'
                        : listing.buying
                        ? 'home.trade.buy'
                        : 'home.trade.sell',
                  ),
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    color: listing.swap
                        ? colors.success
                        : listing.buying
                        ? colors.info
                        : colors.warning,
                  ),
                ),
                TextSpan(text: '  ${strings.text('home.trade.mine')}'),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: small,
          ),
          SizedBox(height: compact ? 10 : 14),
          Text(
            listing.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: compact ? 14 : 16,
              fontWeight: FontWeight.w800,
              color: colors.textPrimary,
            ),
          ),
          SizedBox(height: compact ? 6 : 10),
          if (!listing.swap)
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: listing.price(context),
                    style: TextStyle(
                      fontSize: compact ? 24 : 28,
                      fontWeight: FontWeight.w800,
                      color: colors.textPrimary,
                    ),
                  ),
                  TextSpan(text: ' aUEC', style: small),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          const Spacer(),
          Text(
            strings.text(
              listing.ongoing ? 'home.trade.ongoing' : 'home.trade.idle',
            ),
            key: Key('home-listing-status-${listing.id}'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: small.copyWith(
              color: listing.ongoing ? colors.info : colors.textSecondary,
              fontWeight: listing.ongoing ? FontWeight.w700 : null,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${strings.text('home.trade.open')} ›',
            maxLines: 1,
            style: small.copyWith(color: colors.info),
          ),
        ],
      ),
    );
  }
}
