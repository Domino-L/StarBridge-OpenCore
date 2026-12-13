/// A step in the hall's navigation, including the original catalog query.
typedef MarketPlace = ({
  int mainTab,
  int? itemId,
  int itemTab,
  int? categoryId,
  String keyword,
  String relation,
  int relatedId,
});

class MarketNavigationHistory {
  final _steps = <MarketPlace>[];

  MarketPlace? get target => _steps.lastOrNull;

  void remember(MarketPlace place) {
    if (target == place) return;
    _steps.add(place);
    if (_steps.length > 20) _steps.removeAt(0);
  }

  MarketPlace? back() => _steps.isEmpty ? null : _steps.removeLast();

  void clear() => _steps.clear();
}
