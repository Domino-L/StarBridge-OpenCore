import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_text_context_menu.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'organization_activity_metrics.dart';
import 'organization_poll_compose_pickers.dart';

const _optionLimit = 40;

class PollComposeOptionDraft {
  final text = TextEditingController();
  DateTime? start;
  TimeOfDay? end;

  DateTime? get finish {
    final date = start;
    final time = end;
    if (date == null || time == null) return null;
    final result = DateTime.utc(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    return result.isBefore(date) ? result.add(const Duration(days: 1)) : result;
  }
}

Widget buildPollComposeOptionRow(
  BuildContext context,
  PollComposeOptionDraft option, {
  required String Function(String) copy,
  required double Function((double, double)) s,
  required TextStyle fieldStyle,
  required InputDecoration fieldDecoration,
  required bool disabled,
  required bool schedule,
  required DateTime Function() now,
  required String Function(DateTime) stamp,
  required bool Function() isMounted,
  required void Function(VoidCallback) update,
  required VoidCallback? remove,
}) {
  final colors = context.tokens.colors;
  return Padding(
    key: ObjectKey(option),
    padding: EdgeInsets.only(top: s(ActivityPx.optionRowGap)),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: schedule
              ? FormField<PollComposeOptionDraft>(
                  initialValue: option,
                  validator: (_) =>
                      option.start == null ||
                          option.finish == null ||
                          !option.finish!.isAfter(option.start!)
                      ? 'poll.timesRequired'
                      : null,
                  builder: (state) => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: StarBridgeActionButton(
                              onActivate: disabled
                                  ? null
                                  : (_) async {
                                      final picked = await pollPickDateTime(
                                        context,
                                        first: now(),
                                      );
                                      if (isMounted() && picked != null) {
                                        update(() {
                                          option.start = DateTime.utc(
                                            picked.year,
                                            picked.month,
                                            picked.day,
                                            picked.hour,
                                            picked.minute,
                                          );
                                        });
                                      }
                                    },
                              child: Text(
                                option.start == null
                                    ? copy('poll.startDateTime')
                                    : stamp(option.start!),
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: Text(copy('poll.to')),
                          ),
                          StarBridgeActionButton(
                            onActivate: disabled
                                ? null
                                : (_) async {
                                    final end = await pollPickTime(
                                      context,
                                      initial:
                                          option.end ??
                                          const TimeOfDay(hour: 22, minute: 0),
                                    );
                                    if (isMounted() && end != null) {
                                      update(() => option.end = end);
                                    }
                                  },
                            child: Text(
                              option.end?.format(context) ??
                                  copy('poll.endTime'),
                            ),
                          ),
                        ],
                      ),
                      if (state.hasError)
                        Text(
                          copy(state.errorText!),
                          style: TextStyle(color: colors.danger),
                        ),
                    ],
                  ),
                )
              : TextFormField(
                  controller: option.text,
                  enabled: !disabled,
                  maxLength: _optionLimit,
                  style: fieldStyle,
                  decoration: fieldDecoration,
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'poll.optionRequired'
                      : null,
                  errorBuilder: (context, error) =>
                      Text(copy(error), overflow: TextOverflow.ellipsis),
                  onChanged: (_) => update(() {}),
                  contextMenuBuilder: starBridgeTextContextMenu,
                ),
        ),
        StarBridgeActionButton(
          kind: StarBridgeActionKind.quiet,
          minHeight: s(ActivityPx.fieldHeight),
          nativeStyle: TextButton.styleFrom(
            foregroundColor: colors.textSecondary,
            disabledForegroundColor: colors.textDisabled,
            padding: EdgeInsets.zero,
            minimumSize: Size(
              s(ActivityPx.removeWidth),
              s(ActivityPx.fieldHeight),
            ),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            side: BorderSide.none,
            backgroundColor: Colors.transparent,
            disabledBackgroundColor: Colors.transparent,
          ),
          onActivate: remove == null ? null : (_) => remove(),
          child: Text(
            '×',
            semanticsLabel: copy('poll.deleteOption'),
            style: TextStyle(fontSize: s(ActivityPx.removeText)),
          ),
        ),
      ],
    ),
  );
}
