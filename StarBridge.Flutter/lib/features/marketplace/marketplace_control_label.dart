import 'package:flutter/widgets.dart';

/// Reserves the same space for every localized state without exposing hidden
/// labels to accessibility. The owning page supplies its existing copy.
class MarketControlLabel extends StatelessWidget {
  const MarketControlLabel(this.text, {required this.reserve, super.key});

  final String text;
  final List<String> reserve;

  @override
  Widget build(BuildContext context) => Stack(
    alignment: AlignmentDirectional.centerStart,
    children: [
      for (final value in reserve)
        ExcludeSemantics(
          child: IgnorePointer(
            child: Opacity(
              opacity: 0,
              // A standalone RichText reserves layout without introducing a
              // second Text widget for the visible label's default finder.
              child: RichText(
                text: TextSpan(
                  text: value,
                  style: DefaultTextStyle.of(context).style,
                ),
                textScaler: MediaQuery.textScalerOf(context),
                textDirection: Directionality.of(context),
              ),
            ),
          ),
        ),
      // Only the reserved labels determine the bounds. A visible Text may
      // inherit different paragraph metrics from RichText (especially with
      // scaling), and must not grow the Stack when the state changes.
      if (text.isNotEmpty)
        Positioned.fill(
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(text),
          ),
        ),
    ],
  );
}
