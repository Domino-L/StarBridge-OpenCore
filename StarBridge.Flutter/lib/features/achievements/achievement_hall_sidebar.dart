import 'package:flutter/material.dart';

/// The hall's category column. The leaderboard entry stays in place while only
/// the category cards scroll beneath it, so a long note (a second line in
/// English) can never push the entry's top edge out of view.
class AchievementHallSidebar extends StatelessWidget {
  const AchievementHallSidebar({required this.cards, this.entry, super.key});

  final Widget? entry;
  final List<Widget> cards;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ?entry,
      Expanded(
        child: SingleChildScrollView(
          key: const Key('achievement-hall-sidebar'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: cards,
          ),
        ),
      ),
    ],
  );
}
