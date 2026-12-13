import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/routing/open_destination_intent.dart';
import 'package:starbridge_flutter/features/points_shop/points_balance.dart';
import 'package:starbridge_flutter/features/points_shop/points_scope.dart';

final class _Source implements PointsBalanceSource {
  _Source(PointsBalanceState initial) : notifier = ValueNotifier(initial);
  final ValueNotifier<PointsBalanceState> notifier;
  @override
  ValueListenable<PointsBalanceState> get state => notifier;
}

void main() {
  late BuildContext probe;
  final opened = <String>[];

  Widget harness({PointsScope Function(Widget child)? scope}) {
    final child = Builder(
      builder: (context) {
        probe = context;
        return const SizedBox();
      },
    );
    return Actions(
      actions: {
        OpenDestinationIntent: CallbackAction<OpenDestinationIntent>(
          onInvoke: (intent) {
            opened.add(intent.route);
            return null;
          },
        ),
      },
      child: scope == null ? child : scope(child),
    );
  }

  setUp(opened.clear);

  testWidgets('without the points scope nothing is offered', (t) async {
    await t.pumpWidget(harness());
    expect(pointsShopAvailable(probe), isFalse);
    expect(
      openPointsShop(probe, focusItemId: 'slot.favorite-showcase'),
      isFalse,
    );
    expect(opened, isEmpty);
  });

  testWidgets('404: hidden, nothing opens', (t) async {
    final source = _Source(const PointsBalanceHidden());
    final focus = PointsShopFocus();
    addTearDown(source.notifier.dispose);
    addTearDown(focus.dispose);
    await t.pumpWidget(
      harness(
        scope: (child) =>
            PointsScope(balance: source, focus: focus, child: child),
      ),
    );
    expect(pointsShopAvailable(probe), isFalse);
    expect(
      openPointsShop(probe, focusItemId: 'slot.favorite-showcase'),
      isFalse,
    );
    expect(opened, isEmpty);
    expect(focus.value, isNull);
  });

  testWidgets('a read balance (even stale or unreadable) opens and focuses', (
    t,
  ) async {
    final source = _Source(const PointsBalanceKnown(800, stale: true));
    final focus = PointsShopFocus();
    addTearDown(source.notifier.dispose);
    addTearDown(focus.dispose);
    await t.pumpWidget(
      harness(
        scope: (child) =>
            PointsScope(balance: source, focus: focus, child: child),
      ),
    );
    expect(pointsShopAvailable(probe), isTrue);
    expect(
      openPointsShop(probe, focusItemId: 'slot.favorite-showcase'),
      isTrue,
    );
    expect(opened, [pointsShopRoute]);
    expect(focus.take(), 'slot.favorite-showcase');
    expect(focus.value, isNull, reason: 'taken once');

    source.notifier.value = const PointsBalanceUnreadable();
    expect(pointsShopAvailable(probe), isTrue);
  });

  testWidgets('signed out: unavailable, nothing opens', (t) async {
    final source = _Source(const PointsBalanceSignedOut());
    final focus = PointsShopFocus();
    addTearDown(source.notifier.dispose);
    addTearDown(focus.dispose);
    await t.pumpWidget(
      harness(
        scope: (child) =>
            PointsScope(balance: source, focus: focus, child: child),
      ),
    );
    expect(pointsShopAvailable(probe), isFalse);
    expect(
      openPointsShop(probe, focusItemId: 'slot.favorite-showcase'),
      isFalse,
    );
    expect(opened, isEmpty);
    expect(focus.value, isNull);
  });

  testWidgets('the availability builder follows the balance (P2-3)', (t) async {
    final source = _Source(const PointsBalanceHidden());
    final focus = PointsShopFocus();
    addTearDown(source.notifier.dispose);
    addTearDown(focus.dispose);
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: PointsScope(
          balance: source,
          focus: focus,
          child: PointsShopAvailabilityBuilder(
            builder: (context, available) => Text(available ? 'entry' : 'none'),
          ),
        ),
      ),
    );
    expect(find.text('none'), findsOne);
    source.notifier.value = const PointsBalanceKnown(10);
    await t.pump();
    expect(find.text('entry'), findsOne);
    source.notifier.value = const PointsBalanceSignedOut();
    await t.pump();
    expect(find.text('none'), findsOne);
    source.notifier.value = const PointsBalanceUnreadable();
    await t.pump();
    expect(find.text('entry'), findsOne);
    source.notifier.value = const PointsBalanceHidden();
    await t.pump();
    expect(find.text('none'), findsOne);
  });
}
