import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_listing_copy.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_copy.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_copy.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_contracts_copy.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_profile_copy.dart';

void main() {
  test('hall disabled reasons retain all three locale entries', () {
    final copy = <List<String>?>[
      listingCopy['batchProcessing'],
      listingCopy['copyOneListing'],
      listingCopy['deleteTradeInProgress'],
      tradeCopy['confirmInvalidFee'],
      tradeCopy['confirmAccountChanged'],
      tradeCopy['tradeAlreadyBlocked'],
      tradeCopy['tradeMenuSubmitting'],
      chatCopy['attachmentInvalidOrder'],
      chatCopy['attachmentOrderUnavailable'],
      chatCopy['olderLoading'],
      contractCopy['publishing'],
      contractCopy['processing'],
      contractCopy['lastPage'],
      contractCopy['requiredField'],
      tradeProfileCopy['reopenProfile'],
    ];
    for (final values in copy) {
      expect(values, isNotNull);
      expect(values, hasLength(3));
      for (final text in values!) {
        expect(text.trim(), isNotEmpty);
        expect(text, isNot(contains('�')));
      }
      expect(RegExp(r'[一-鿿]').hasMatch(values[2]), isFalse);
    }
  });
}
