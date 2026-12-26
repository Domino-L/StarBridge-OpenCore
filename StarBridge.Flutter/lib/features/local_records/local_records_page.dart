import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../design_system/components/starbridge_page_state.dart';
import '../../app/localization/app_strings.dart';
import '../../app/routing/local_records_entry.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/surfaces/starbridge_surface.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../shared/date_field.dart';
import 'journal/view/journal_parts.dart';
import 'local_records_controller.dart';
import 'local_records_port.dart';

typedef LocalRecordsSectionBuilder = Widget Function({
  required String title,
  required Widget child,
});

final class LocalRecordsPage extends StatefulWidget {
  const LocalRecordsPage({
    required this.port,
    required this.sectionBuilder,
    this.embedded = false,
    super.key,
  });

  /// Inside the journal: cards only, under its own heading, without a page.
  final bool embedded;

  final LocalRecordsPort port;
  final LocalRecordsSectionBuilder sectionBuilder;

  @override
  State<LocalRecordsPage> createState() => _LocalRecordsPageState();
}

class _LocalRecordsPageState extends State<LocalRecordsPage> {
  late LocalRecordsController _controller;
  bool _picking = false;
  // Inside the journal the old tools stay folded until asked for.
  bool _open = false;

  @override
  void initState() {
    super.initState();
    _bind();
  }

  @override
  void didUpdateWidget(LocalRecordsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.port != widget.port) {
      _controller.dispose();
      _bind();
    }
  }

  void _bind() {
    _controller = LocalRecordsController(widget.port)..load();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _pickDate({required bool start, required String label}) async {
    if (_picking) return;
    _picking = true;
    final controller = _controller;
    final generation = controller.port.generation;
    final today = DateUtils.dateOnly(DateTime.now());
    final selected = controller.range;
    try {
      final date = await showStarBridgeDatePicker(
        context,
        title: label,
        first: start ? DateTime(2000) : selected?.start ?? DateTime(2000),
        last: start ? selected?.end ?? today : today,
        initial: start ? selected?.start ?? today : selected?.end ?? today,
      );
      if (!mounted ||
          date == null ||
          controller != _controller ||
          controller.port.generation != generation ||
          controller.summary?.state != LocalRecordsState.ok) {
        return;
      }
      await controller.load(
        selection: start
            ? DateTimeRangeSelection(date, selected?.end ?? today)
            : DateTimeRangeSelection(selected?.start ?? date, date),
      );
    } finally {
      _picking = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final space = context.tokens.space;
    final copy = _RecordsCopy(context);
    if (widget.embedded) {
      return ListenableBuilder(
        listenable: _controller,
        builder: (context, _) => _embedded(context, copy),
      );
    }
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final sections = _sections(copy).toList();
        final title = Text(
          copy.text('title'),
          style: Theme.of(context).textTheme.headlineSmall,
        );
        if (sections.firstOrNull is StarBridgePageState) {
          return Column(
            key: const Key('local-records-scroll'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(padding: EdgeInsets.all(space.lg), child: title),
              Expanded(child: sections.single),
            ],
          );
        }
        return SingleChildScrollView(
          key: const Key('local-records-scroll'),
          padding: EdgeInsets.all(space.lg),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1040),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  title,
                  for (final section in sections) ...[
                    SizedBox(height: space.md),
                    section,
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _embedded(BuildContext context, _RecordsCopy copy) {
    final strings = AppStrings.of(context);
    final style = JournalStyle(context);
    // With nothing to hide, or something to explain, show the cards as they are.
    final folds = _controller.summary?.state == LocalRecordsState.ok;
    final open = !folds || _open || _controller.importStatus?.running == true;
    return Column(
      key: const Key('local-records-embedded'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (folds)
          Padding(
            padding: const EdgeInsets.only(top: 24),
            child: JournalCard(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                spacing: 12,
                children: [
                  Text(strings.text('journal.other'), style: style.head),
                  Expanded(
                    child: Text(
                      strings.text('journal.otherNote'),
                      style: style.note,
                    ),
                  ),
                  JournalButton(
                    strings.text(open ? 'journal.collapse' : 'journal.expand'),
                    key: const Key('journal-other-toggle'),
                    onPressed: () => setState(() => _open = !open),
                  ),
                ],
              ),
            ),
          ),
        if (open)
          for (final section in _sections(copy)) ...[
            const SizedBox(height: 12),
            section,
          ],
      ],
    );
  }

  Widget _card({String? title, required List<Widget> children}) {
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: context.tokens.space.sm,
      children: children,
    );
    if (widget.embedded) {
      return JournalCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            if (title != null)
              Builder(
                builder: (context) =>
                    Text(title, style: JournalStyle(context).head),
              ),
            content,
          ],
        ),
      );
    }
    return title == null
        ? StarBridgeSurface(role: SurfaceRole.panel, child: content)
        : widget.sectionBuilder(title: title, child: content);
  }

  Iterable<Widget> _sections(_RecordsCopy copy) sync* {
    final controller = _controller;
    final summary = controller.summary;
    final state = summary?.state;
    if (state == LocalRecordsState.off ||
        state == LocalRecordsState.confirmationRequired) {
      yield _card(
        children: [
          Text(
            copy.text(
              state == LocalRecordsState.off ? 'off' : 'confirmationRequired',
            ),
          ),
          _SettingsLink(copy),
        ],
      );
      return;
    }
    if (state == null || state == LocalRecordsState.unavailable) {
      final loading = state == null && !controller.failed;
      final size = widget.embedded
          ? StarBridgePageStateSize.inline
          : StarBridgePageStateSize.page;
      yield loading
          ? StarBridgePageState.loading(title: copy.text('loading'), size: size)
          : StarBridgePageState.failed(
              size: size,
              body: copy.text('unavailable'),
              actionLabel: copy.text('retry'),
              onAction: (_) => controller.load(),
            );
      return;
    }
    final data = summary!.data;
    if (state == LocalRecordsState.empty) {
      // The journal above the embedded records already says it is empty.
      if (!widget.embedded) {
        yield _emptyState(copy, summary.canImport);
        return;
      }
    } else {
      yield _playtime(copy, _map(data['playtime']));
      final month = _map(data['month']);
      final monthly = <Widget>[
        for (final key in const [
          'missions',
          'quantumJumps',
          'places',
          'ships',
          'downs',
          'deaths',
          'tradesBuy',
          'tradesSell',
          'ralliesStarted',
          'ralliesJoined',
          'roomsCreated',
          'roomsJoined',
          'roomSecondsEstimate',
          'overlaySeconds',
          'othersShipBoardings',
        ])
          if (month[key] case final int value)
            copy.metric(key, switch (key) {
              'roomSecondsEstimate' => copy.estimated(copy.duration(value)),
              'overlaySeconds' => copy.duration(value),
              _ => copy.number(value),
            }),
      ];
      if (monthly.isNotEmpty) {
        yield _card(
          title: copy.text('monthOverview'),
          children: [_Metrics(children: monthly)],
        );
      }
      final hangar = _map(data['hangar']);
      if (hangar.isNotEmpty) yield _hangar(copy, hangar);
      final offShips = _rows(data['offShipsTop'])
          .where((row) => row['model'] is String && row['boardings'] is int);
      final count = data['offShipsCount'];
      final others = month['othersShipBoardings'];
      if (count is int || offShips.isNotEmpty || others is int) {
        yield _card(
          title: copy.text('offShips'),
          children: [
            _Metrics(
              children: [
                if (count is int)
                  copy.metric('offShipsCount', copy.number(count)),
                if (others is int)
                  copy.metric('othersShipBoardings', copy.number(others)),
              ],
            ),
            if (offShips.isNotEmpty) ...[
              Text(copy.text('offShipsTop')),
              for (final row in offShips)
                Text(
                  copy.fill('boardings', {
                    'model': row['model'] as String,
                    'count': copy.number(row['boardings'] as int),
                  }),
                ),
            ],
          ],
        );
      }
    }
    if (summary.canImport) yield _importCard(copy);
  }

  Widget _playtime(_RecordsCopy copy, LocalRecordsData data) {
    if (data['available'] != true) {
      return _card(
        title: copy.text('playtime'),
        children: [Text(copy.text('dailyOff')), _SettingsLink(copy)],
      );
    }
    final days = _rows(data['last30'])
        .where((row) => row['date'] is String && row['seconds'] is int)
        .take(30)
        .toList();
    final range = _controller.range;
    final seconds = _map(data['range'])['seconds'];
    return _card(
      title: copy.text('playtime'),
      children: [
        _Metrics(
          children: [
            for (final (label, key) in const [
              ('week', 'weekSeconds'),
              ('month', 'monthSeconds'),
              ('year', 'yearSeconds'),
            ])
              if (data[key] case final int value)
                copy.metric(label, copy.duration(value)),
          ],
        ),
        if (days.isNotEmpty) ...[
          Text(copy.text('last30')),
          _PlaytimeChart(copy: copy, days: days),
        ],
        Wrap(
          spacing: context.tokens.space.sm,
          runSpacing: context.tokens.space.sm,
          children: [
            for (final (start, key, date) in [
              (true, 'from', range?.start),
              (false, 'to', range?.end),
            ])
              _RecordsButton(
                date == null
                    ? copy.text(key)
                    : '${copy.text(key)} · ${copy.formatDate(date)}',
                onPressed: _controller.busy
                    ? null
                    : () => _pickDate(start: start, label: copy.text(key)),
              ),
          ],
        ),
        if (range != null && !_controller.busy && seconds is int)
          copy.metric('range', copy.duration(seconds)),
        if (range != null && !_controller.busy && seconds == null)
          Text(copy.text('rangeEmpty')),
        if (data['since'] case final String date)
          Text(copy.dated('since', date)),
        if (data['backfilledBefore'] case final String date)
          Text(copy.dated('backfilled', date)),
      ],
    );
  }

  Widget _hangar(_RecordsCopy copy, LocalRecordsData data) {
    final added = _changes(data['added']);
    final removed = _changes(data['removed']);
    return _card(
      title: copy.text('hangar'),
      children: [
        _Metrics(
          children: [
            if (data['ships'] case final int value)
              copy.metric('hangarShips', copy.number(value)),
            if (data['models'] case final int value)
              copy.metric('models', copy.number(value)),
            if (data['valueEstimate'] case final num value)
              copy.metric(
                'valueEstimate',
                copy.estimated(
                  [
                    if (data['currency'] case final String currency) currency,
                    copy.decimal(value),
                  ].join(' '),
                ),
              ),
            if (data['deltaShips30d'] case final int value)
              copy.metric(
                'deltaShips30d',
                '${value > 0 ? '+' : ''}${copy.number(value)}',
              ),
          ],
        ),
        if (data['basis'] == 'inferred') Text(copy.text('inferred')),
        for (final (key, rows) in [('added', added), ('removed', removed)])
          if (rows.isNotEmpty) ...[
            Text(copy.text(key)),
            for (final row in rows.take(5))
              Text('${row['model']} · ${copy.wireDate(row['date'] as String)}'),
          ],
      ],
    );
  }

  /// The import, its progress and its result all stay with the empty state.
  Widget _emptyState(_RecordsCopy copy, bool canImport) {
    final status = _controller.importStatus;
    if (canImport && status?.running == true) {
      final total = status?.filesTotal ?? 0;
      final done = status?.filesDone ?? 0;
      // Polling stops after a failure, so the bar alone would look stuck.
      final failed = _controller.importFailed;
      Widget button(String label, LocalRecordsImportAction action) =>
          StarBridgeActionButton(
            onActivate: _controller.busy
                ? null
                : (_) => _controller.changeImport(action),
            child: Text(copy.text(label)),
          );
      return StarBridgePageState.empty(
        title: copy.text('importing'),
        body: failed ? copy.text('importError') : null,
        note: total > 0
            ? copy.fill('progress', {
                'done': copy.number(done),
                'total': copy.number(total),
              })
            : null,
        extra: SizedBox(
          width: 320,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              LinearProgressIndicator(
                value: total > 0 ? (done / total).clamp(0.0, 1.0) : null,
              ),
              SizedBox(height: context.tokens.space.lg),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: context.tokens.space.sm,
                runSpacing: context.tokens.space.xs,
                children: [
                  if (failed) button('retry', LocalRecordsImportAction.status),
                  button('cancel', LocalRecordsImportAction.cancel),
                ],
              ),
            ],
          ),
        ),
      );
    }
    final consent = status?.refused == 'consentMissing';
    final failed = _controller.importFailed || status?.refused != null;
    return StarBridgePageState.empty(
      title: copy.text('empty'),
      body: !canImport || !failed
          ? null
          : copy.text(consent ? 'importConsent' : 'importError'),
      note: switch (status?.lastFinished) {
        final String date when canImport => copy.dated('lastFinished', date),
        _ => null,
      },
      actionLabel: canImport ? copy.text('import') : null,
      actionDisabledReason: _controller.busy ? copy.text('loading') : null,
      onAction: canImport
          ? (_) => _controller.changeImport(LocalRecordsImportAction.start)
          : null,
      secondaryLabel: canImport && consent ? copy.text('settings') : null,
      onSecondary: canImport && consent
          ? (_) => openLocalRecordsDestination(context, '/settings/data')
          : null,
    );
  }

  Widget _importCard(_RecordsCopy copy) {
    final status = _controller.importStatus;
    final running = status?.running == true;
    final total = status?.filesTotal ?? 0;
    final done = status?.filesDone ?? 0;
    final refused = status?.refused;
    return _card(
      children: [
        if (running) ...[
          Text(copy.text('importing')),
          LinearProgressIndicator(
            value: total > 0 ? (done / total).clamp(0.0, 1.0) : null,
          ),
          if (total > 0)
            Text(
              copy.fill('progress', {
                'done': copy.number(done),
                'total': copy.number(total),
              }),
            ),
        ],
        if (status?.lastFinished case final String date when !running)
          Text(copy.dated('lastFinished', date)),
        if (_controller.importFailed || refused != null)
          Text(
            copy.text(
              refused == 'consentMissing' ? 'importConsent' : 'importError',
            ),
          ),
        if (refused == 'consentMissing') _SettingsLink(copy),
        _RecordsButton(
          copy.text(running ? 'cancel' : 'import'),
          onPressed: _controller.busy
              ? null
              : () => _controller.changeImport(
                  running
                      ? LocalRecordsImportAction.cancel
                      : LocalRecordsImportAction.start,
                ),
        ),
      ],
    );
  }
}

LocalRecordsData _map(Object? value) =>
    value is LocalRecordsData ? value : const {};

Iterable<LocalRecordsData> _rows(Object? value) =>
    value is List ? value.whereType<LocalRecordsData>() : const [];

List<LocalRecordsData> _changes(Object? value) =>
    _rows(value)
        .where((row) => row['model'] is String && row['date'] is String)
        .toList()
      ..sort((a, b) => (b['date'] as String).compareTo(a['date'] as String));

final class _RecordsCopy {
  _RecordsCopy(this.context);

  final BuildContext context;
  MaterialLocalizations get _labels => MaterialLocalizations.of(context);

  String text(String key) => AppStrings.of(context).text('localRecords.$key');
  String fill(String key, Map<String, String> values) {
    var result = text(key);
    for (final entry in values.entries) {
      result = result.replaceAll('{${entry.key}}', entry.value);
    }
    return result;
  }

  String duration(int seconds) => fill('duration', {
    'hours': number(seconds ~/ 3600),
    'minutes': number(seconds ~/ 60 % 60),
    'seconds': number(seconds % 60),
  });
  String number(int value) => _labels.formatDecimal(value);
  String decimal(num value) =>
      value == value.round() ? number(value.round()) : value.toStringAsFixed(2);
  String formatDate(DateTime value) => _labels.formatMediumDate(value);
  String wireDate(String value) {
    final date = DateTime.tryParse(value);
    return date == null ? value : formatDate(date);
  }

  String dated(String key, String value) =>
      fill(key, {'date': wireDate(value)});
  String estimated(String value) => fill('estimated', {'value': value});

  Widget metric(String key, String value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(text(key), style: Theme.of(context).textTheme.bodySmall),
      Text(value, style: Theme.of(context).textTheme.titleMedium),
    ],
  );
}

class _Metrics extends StatelessWidget {
  const _Metrics({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final gap = context.tokens.space.md;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final columns = width >= 600
            ? 3
            : width >= 340
            ? 2
            : 1;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final metric in children)
              SizedBox(
                width: (width - gap * (columns - 1)) / columns,
                child: metric,
              ),
          ],
        );
      },
    );
  }
}

class _RecordsButton extends StatelessWidget {
  const _RecordsButton(this.label, {required this.onPressed});
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.centerStart,
    child: StarBridgeActionButton(
      // The journal uses outlined buttons throughout.
      kind:
          context.findAncestorWidgetOfExactType<LocalRecordsPage>()?.embedded ??
              false
          ? StarBridgeActionKind.secondary
          : StarBridgeActionKind.quiet,
      onActivate: onPressed == null ? null : (_) => onPressed!(),
      child: Text(label),
    ),
  );
}

class _SettingsLink extends StatelessWidget {
  const _SettingsLink(this.copy);
  final _RecordsCopy copy;

  @override
  Widget build(BuildContext context) => _RecordsButton(
    copy.text('settings'),
    onPressed: () => openLocalRecordsDestination(context, '/settings/data'),
  );
}

class _PlaytimeChart extends StatelessWidget {
  const _PlaytimeChart({required this.copy, required this.days});
  final _RecordsCopy copy;
  final List<LocalRecordsData> days;

  @override
  Widget build(BuildContext context) {
    final maximum = days.fold<int>(
      1,
      (value, day) => math.max(value, day['seconds'] as int),
    );
    final colors = Theme.of(context).colorScheme;
    return Column(
      children: [
        SizedBox(
          height: 92,
          child: Row(
            key: const Key('local-records-day-bars'),
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final day in days)
                Expanded(
                  child: Tooltip(
                    message: copy.fill('dayBar', {
                      'date': copy.wireDate(day['date'] as String),
                      'duration': copy.duration(day['seconds'] as int),
                    }),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 1),
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: FractionallySizedBox(
                          widthFactor: 1,
                          heightFactor: math
                              .max(0.025, (day['seconds'] as int) / maximum)
                              .clamp(0.025, 1.0),
                          child: ColoredBox(
                            color: day['seconds'] == 0
                                ? colors.outlineVariant
                                : colors.primary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(child: Text(copy.wireDate(days.first['date'] as String))),
            if (days.length > 1)
              Flexible(
                child: Text(
                  copy.wireDate(days.last['date'] as String),
                  textAlign: TextAlign.end,
                ),
              ),
          ],
        ),
      ],
    );
  }
}
