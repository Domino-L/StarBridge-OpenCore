import 'package:flutter/material.dart';

import '../../design_system/tokens/starbridge_tokens.dart';
import 'local_hangar_copy.dart';
import 'local_hangar_names.dart';
import 'local_hangar_port.dart';

class LocalHangarOfficialName extends StatelessWidget {
  const LocalHangarOfficialName({
    required this.title,
    required this.officialName,
    this.titleStyle,
    this.nameStyle,
    super.key,
  });

  final String title, officialName;
  final TextStyle? titleStyle, nameStyle;

  @override
  Widget build(BuildContext context) {
    final primary = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: titleStyle,
    );
    final defaultStyle = DefaultTextStyle.of(context).style;
    final locale = Localizations.maybeLocaleOf(context);
    final direction = Directionality.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    double widthOf(String text, TextStyle? style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: defaultStyle.merge(style)),
        textDirection: direction,
        locale: locale,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final width = painter.width.ceilToDouble();
      painter.dispose();
      return width;
    }

    const gap = 6.0;
    return LayoutBuilder(
      builder: (context, bounds) {
        final remaining = bounds.maxWidth - widthOf(title, titleStyle) - gap;
        // Measure two glyphs in the actual name's script and scaled style.
        final prefix = officialName.characters.take(2).toString();
        final minimum = prefix.characters.length < 2 ? '$prefix$prefix' : prefix;
        if (prefix.isEmpty || remaining < widthOf(minimum, nameStyle)) {
          return primary;
        }
        return Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            primary,
            const SizedBox(width: gap),
            Flexible(
              child: Text(
                officialName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: nameStyle,
              ),
            ),
          ],
        );
      },
    );
  }
}

List<Widget> localHangarOfficialNameFields(
  BuildContext context,
  LocalHangarShip ship, {
  required Widget Function(String label, String value) field,
}) {
  final name = ship.officialName;
  if (name == null || name.isEmpty) return const [];
  final theme = Theme.of(context).textTheme;
  return [
    Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Wrap(
        spacing: 6,
        runSpacing: 2,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            LocalHangarNames.model(Localizations.localeOf(context), ship),
            style: theme.bodyMedium,
          ),
          Text(
            name,
            style: theme.bodySmall?.copyWith(
              color: context.tokens.colors.textSecondary,
            ),
          ),
        ],
      ),
    ),
    field(LocalHangarCopy(context).officialName, name),
  ];
}
