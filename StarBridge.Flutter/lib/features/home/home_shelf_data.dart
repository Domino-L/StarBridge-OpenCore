import 'package:flutter/widgets.dart';

enum HomeShelfId { today, tools, organizations, signs, social, trade, personal }

/// The activity feature owns the card and publishes its current draw state.
typedef HomeDailySign = ({HomeShelfCard card, bool drawn});

/// Providers supply stable IDs and order cards within each priority group.
class HomeShelfCard {
  const HomeShelfCard({
    required this.id,
    required this.builder,
    this.important = false,
    this.width,
    this.onOpen,
  });

  final String id;
  final WidgetBuilder builder;
  final bool important;
  final double? width;
  final VoidCallback? onOpen;
}

class HomeShelfData {
  const HomeShelfData({
    required this.id,
    required this.cards,
    required this.onOpenAll,
    this.emptyText,
    this.countDetail,
    this.headline,
    this.countTotal = true,
    this.countImportant = true,
    this.cardWidth = 220,
    this.cardHeight = 220,
    this.prioritize = true,
  });

  /// Fixed Today slots. A missing rally leaves the daily sign first.
  factory HomeShelfData.today({
    HomeShelfCard? rally,
    HomeShelfCard? dailySign,
    HomeShelfCard? hangar,
    HomeShelfCard? room,
    bool dailySignDrawn = false,
    VoidCallback? onOpenAll,
    double? cardHeight,
  }) => HomeShelfData(
    id: HomeShelfId.today,
    cards: [?rally, ?dailySign, ?hangar, ?room],
    onOpenAll: onOpenAll,
    cardWidth: 300,
    cardHeight:
        cardHeight ?? (dailySign != null && !dailySignDrawn ? 300 : 252),
    prioritize: false,
  );

  final HomeShelfId id;
  final List<HomeShelfCard> cards;
  final VoidCallback? onOpenAll;
  final String? emptyText;
  final String? countDetail;

  /// Blue words after the title in place of "N 件有事", e.g. "2 人联系你".
  final String? headline;

  /// Whether the grey count ends with "一共 N 件".
  final bool countTotal;

  /// Whether, without a [headline], the blue words say "N 件有事" from the
  /// important cards. The trade row counts only people (user D128 甲).
  final bool countImportant;
  final double cardWidth;
  final double cardHeight;
  final bool prioritize;

  int get importantCount => cards.where((card) => card.important).length;

  List<HomeShelfCard> get previewCards =>
      (prioritize
              ? [
                  ...cards.where((card) => card.important),
                  ...cards.where((card) => !card.important),
                ]
              : cards)
          .take(12)
          .toList(growable: false);
}

/// Read-only for shelf cards (the activity line's signs): true while the
/// home page plays no motion — the game is in front, the window is inactive,
/// reduced motion or light mode. Cards then show results without animation.
class HomeShelfMotion extends InheritedWidget {
  const HomeShelfMotion({
    required this.still,
    required super.child,
    this.readStill,
    super.key,
  });

  final bool still;

  // Lifecycle can change between the last frame and a tap or draw reply.
  // The home owns that live policy; standalone cards keep their supplied value.
  final bool Function()? readStill;

  static bool? liveStillOf(BuildContext context) => context
      .getInheritedWidgetOfExactType<HomeShelfMotion>()
      ?.readStill
      ?.call();

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<HomeShelfMotion>()?.still ??
      MediaQuery.disableAnimationsOf(context);

  @override
  bool updateShouldNotify(HomeShelfMotion oldWidget) =>
      still != oldWidget.still;
}
