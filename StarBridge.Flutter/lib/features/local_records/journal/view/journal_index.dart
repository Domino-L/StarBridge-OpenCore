import 'package:flutter/material.dart';

import 'journal_parts.dart';

typedef JournalAnchor = ({String id, String label, bool sub});

/// Section index on the right; earlier months and years sit under it.
class JournalIndex extends StatelessWidget {
  const JournalIndex({
    required this.anchors,
    required this.current,
    required this.onSelect,
    super.key,
  });

  final List<JournalAnchor> anchors;
  final String current;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final style = JournalStyle(context);
    return SingleChildScrollView(
      key: const Key('journal-index'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final anchor in anchors)
            Semantics(
              button: true,
              selected: anchor.id == current,
              child: InkWell(
                key: Key('journal-index-${anchor.id}'),
                onTap: () => onSelect(anchor.id),
                child: Container(
                  height: anchor.sub ? 28 : 36,
                  padding: EdgeInsets.only(left: anchor.sub ? 24 : 12),
                  alignment: Alignment.centerLeft,
                  decoration: BoxDecoration(
                    border: Border(
                      left: BorderSide(
                        color: anchor.id == current ? style.accent : style.line,
                        width: 2,
                      ),
                    ),
                  ),
                  child: Text(
                    anchor.label,
                    maxLines: 1,
                    style: anchor.sub
                        ? style.size(
                            13,
                            null,
                            anchor.id == current ? style.ink : style.soft,
                          )
                        : (anchor.id == current
                              ? style.strong
                              : style.size(14, null, style.soft)),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
