import 'package:flutter/widgets.dart';

/// Two columns that stack on their own and end on the same line: the last
/// card of the shorter column grows to meet the other (D523: no black gap
/// beside a shorter card). Heights are measured after layout and settle in
/// one extra frame; nothing changes when both already match.
class AccountBalancedColumns extends StatefulWidget {
  const AccountBalancedColumns({
    required this.start,
    required this.end,
    required this.gap,
    this.startFlex = 1,
    this.endFlex = 1,
    super.key,
  });

  final List<Widget> start;
  final List<Widget> end;
  final double gap;
  final int startFlex;
  final int endFlex;

  @override
  State<AccountBalancedColumns> createState() => _AccountBalancedColumnsState();
}

class _AccountBalancedColumnsState extends State<AccountBalancedColumns> {
  final _columns = [GlobalKey(), GlobalKey()];
  final _lasts = [GlobalKey(), GlobalKey()];
  final _extra = [0.0, 0.0];
  final _lastNatural = [0.0, 0.0];

  double _height(GlobalKey key) {
    final box = key.currentContext?.findRenderObject();
    return box is RenderBox && box.hasSize ? box.size.height : 0;
  }

  double _minHeight(int i) => _extra[i] > 0.5 ? _lastNatural[i] + _extra[i] : 0;

  void _measure() {
    if (!mounted) return;
    final natural = [0.0, 0.0], lastNatural = [0.0, 0.0];
    for (var i = 0; i < 2; i++) {
      final actual = _height(_lasts[i]);
      final min = _minHeight(i);
      // Held at the minimum: the card's own height is not visible, so keep
      // the last one seen. Above it, the card shows its real height.
      final held = min > 0 && (actual - min).abs() <= 0.5;
      lastNatural[i] = held ? _lastNatural[i] : actual;
      natural[i] = _height(_columns[i]) - (actual - lastNatural[i]);
    }
    final target = natural[0] > natural[1] ? natural[0] : natural[1];
    final next = [for (var i = 0; i < 2; i++) target - natural[i]];
    final changed = [
      for (var i = 0; i < 2; i++)
        (next[i] - _extra[i]).abs() > 0.5 ||
            (lastNatural[i] - _lastNatural[i]).abs() > 0.5,
    ];
    if (!changed.contains(true)) return;
    setState(() {
      for (var i = 0; i < 2; i++) {
        _extra[i] = next[i];
        _lastNatural[i] = lastNatural[i];
      }
    });
  }

  @override
  void didUpdateWidget(AccountBalancedColumns old) {
    super.didUpdateWidget(old);
    // New content may be shorter than a held card: measure from scratch.
    _extra[0] = _extra[1] = 0;
  }

  List<Widget> _column(List<Widget> cards, int i) => [
    for (final (index, card) in cards.indexed) ...[
      if (index > 0) SizedBox(height: widget.gap),
      if (index == cards.length - 1)
        KeyedSubtree(
          key: _lasts[i],
          // Always wrapped, so growing never rebuilds the card's state.
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: _minHeight(i)),
            child: card,
          ),
        )
      else
        card,
    ],
  ];

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: widget.startFlex,
          child: Column(
            key: _columns[0],
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: _column(widget.start, 0),
          ),
        ),
        SizedBox(width: widget.gap),
        Expanded(
          flex: widget.endFlex,
          child: Column(
            key: _columns[1],
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: _column(widget.end, 1),
          ),
        ),
      ],
    );
  }
}
