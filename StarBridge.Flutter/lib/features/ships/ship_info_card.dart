import 'package:flutter/material.dart';

import '../../design_system/tokens/starbridge_tokens.dart';
import 'ship_info_card_parts.dart';
import 'ship_info_view.dart';

/// 0.7.4: the card grows with the window, from today's 760 up to about two
/// thirds of it. The floor is 760 or the window less the 16 + 16 inset,
/// whichever is smaller, so a narrow window never gets a card wider than it.
double shipInfoCardWidth(double window) {
  final room = (window - 2 * shipInfoCardInset).clamp(0.0, double.infinity);
  final width = (window * shipInfoCardWindowShare).clamp(
    760.0,
    shipInfoCardMaxWidth,
  );
  return width < room ? width : room;
}

const shipInfoCardInset = 16.0;

/// The tallest the card may be: today's 760, or more of a taller window
/// (the art grows with the width). The card is never taller than its content.
double shipInfoCardMaxHeight(double window) =>
    (window * .86).clamp(760.0, double.infinity);

const shipInfoCardWindowShare = .65;
const shipInfoCardMaxWidth = 1280.0;

class ShipInfoDialog extends StatelessWidget {
  const ShipInfoDialog({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final window = MediaQuery.sizeOf(context);
    final maxHeight = shipInfoCardMaxHeight(window.height);
    return Dialog(
      // Anchored where a full-height card would be centered, not centered on
      // its own height: a live style change that resizes the footer buttons
      // then never moves the art (the dialog stays put while it is open).
      alignment: Alignment.topCenter,
      insetPadding: EdgeInsets.fromLTRB(
        shipInfoCardInset,
        ((window.height - maxHeight) / 2).clamp(24.0, double.infinity),
        shipInfoCardInset,
        24,
      ),
      backgroundColor: context.tokens.surfaces.panel.fill,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: context.tokens.shape.medium,
        side: BorderSide(color: context.tokens.surfaces.panel.border),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SizedBox(width: shipInfoCardWidth(window.width), child: child),
      ),
    );
  }
}

/// Draws the caller's authorized view. Data reads remain with each scene.
class ShipInfoCard extends StatelessWidget {
  const ShipInfoCard({required this.view, super.key});

  final ShipInfoView view;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Flexible(
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ShipInfoHero(view: view),
              if (view.specifications case final specifications?)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: ShipInfoSpecs(specifications: specifications),
                ),
              if (view.mine case final mine?)
                ShipInfoLocalHistory(
                  mine: mine,
                  formerlyOwned: view.formerlyOwned,
                ),
              if (view.sharer case final sharer?)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: sharer,
                ),
              for (final block in view.extra)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 6,
                  ),
                  child: block,
                ),
            ],
          ),
        ),
      ),
      if (view.priceCents != null || view.actions.isNotEmpty)
        ShipInfoFooter(priceCents: view.priceCents, actions: view.actions),
    ],
  );
}
