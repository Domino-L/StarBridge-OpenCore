import 'package:flutter/material.dart';

import '../../design_system/tokens/geometry_tokens.dart';
import '../../design_system/tokens/starbridge_tokens.dart';

/// Centres a shared page state in a fixed-size home card. That state is
/// spaced for whole pages: here it gets a card heading, a smaller icon and
/// tighter gaps, so its words and button keep their real size. Scaling down
/// is only the last resort for long translations in the compact shelf.
class HomeCardState extends StatelessWidget {
  const HomeCardState({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = context.tokens;
    final space = tokens.space;
    return Theme(
      data: theme.copyWith(
        textTheme: theme.textTheme.copyWith(
          headlineSmall: theme.textTheme.titleMedium,
        ),
        extensions: [
          ...theme.extensions.values.where((e) => e is! StarBridgeTokens),
          tokens.copyWith(
            space: SpaceTokens(
              xxs: space.xxs,
              xs: space.xs,
              sm: space.sm,
              md: space.sm,
              lg: space.sm,
              xl: space.md,
              xxl: space.lg,
            ),
            icons: tokens.icons.scaled(
              tokens.icons.medium / tokens.icons.large,
            ),
          ),
        ],
      ),
      child: LayoutBuilder(
        builder: (_, bounds) => Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: SizedBox(width: bounds.maxWidth, child: child),
          ),
        ),
      ),
    );
  }
}
