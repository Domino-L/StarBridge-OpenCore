import 'package:flutter/material.dart';

import '../../../design_system/appearance/frame_backing.dart';
import '../../../design_system/tokens/color_tokens.dart';

import '../../../design_system/tokens/starbridge_tokens.dart';
import '../../feature_registry.dart';
import '../../localization/app_strings.dart';

/// Personal pages stay in the sidebar, including when only icons are shown.
class NavigationPersonalSpace extends StatelessWidget {
  const NavigationPersonalSpace({
    required this.descriptors,
    required this.iconOnly,
    required this.item,
    super.key,
  });

  final List<FeatureDescriptor> descriptors;
  final bool iconOnly;
  final Widget Function(FeatureDescriptor descriptor) item;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      FrameBacking(
        role: SurfaceRole.navigation,
        child: _Heading(
          label: AppStrings.of(context).text('navigation.personal'),
          hidden: iconOnly,
        ),
      ),
      for (final descriptor in descriptors) item(descriptor),
    ],
  );
}

class _Heading extends StatelessWidget {
  const _Heading({required this.label, required this.hidden});

  final String label;
  final bool hidden;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return SizedBox(
      key: const Key('navigation-personal-heading'),
      height: tokens.space.xl,
      child: Padding(
        padding: EdgeInsetsDirectional.only(start: tokens.space.md),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: hidden
              ? const SizedBox.shrink()
              : Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.clip,
                  softWrap: false,
                  style: Theme.of(context).textTheme.labelMedium,
                ),
        ),
      ),
    );
  }
}
