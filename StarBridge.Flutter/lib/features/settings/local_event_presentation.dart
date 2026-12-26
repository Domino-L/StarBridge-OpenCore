import 'package:flutter/material.dart' hide LocalHistoryEntry;

import '../../app/localization/app_strings.dart';
import '../../app/localization/contract_collaboration_strings.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../game_log/contract_records.dart';
import 'local_event_history.dart';

/// Existing host location presentation already supplies localized names before
/// parentheses. Historical aliases below match starbridge_location_catalog's
/// canonicalCode/nameZh (without its raw disambiguation suffix).
String readableEventName(String raw, Locale locale) {
  final zh = locale.languageCode == 'zh';
  final tw = locale.countryCode == 'TW' || locale.scriptCode == 'Hant';
  final name = raw
      .replaceFirst(RegExp(r'_\d+$'), '')
      .replaceFirst(
        RegExp(r'^(?:MISSION_|Location_|LOC_)', caseSensitive: false),
        '',
      )
      .replaceFirst(RegExp(r'^QT_', caseSensitive: false), '');
  switch (name.toLowerCase()) {
    case 'quantum_beacon':
      return zh ? (tw ? '量子信標' : '量子信标') : 'Quantum beacon';
    case 'microtech':
      return zh ? '微科星' : 'microTech';
  }
  final words = name
      .replaceAll('_', ' ')
      .replaceAllMapped(RegExp(r'([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}');
  if (!zh || RegExp(r'[\u3400-\u9fff]').hasMatch(words)) return words;
  return tw ? '未命名地點' : '未命名地点';
}

String eventDisplayText(String value, Locale locale) {
  var text = value;
  // Raw diagnostic evidence belongs in the row tooltip in every language.
  text = text.replaceAll(
    RegExp(r'原始(?:(?:地点|地點|舰船|艦船)(?:标识|標識)|导航目标|導航目標)[：:]?.*'),
    '',
  );
  if (locale.languageCode == 'zh') {
    final tw = locale.countryCode == 'TW' || locale.scriptCode == 'Hant';
    text = text.replaceAll(RegExp(r'\s*Star Citizen\s*'), tw ? '星際公民' : '星际公民');
    if (text == '检测到星际公民启动' || text == '检测到星際公民启动') {
      return tw ? '偵測到星際公民啟動' : '检测到星际公民启动';
    }
    if (text == '检测到星际公民退出' || text == '检测到星際公民退出') {
      return tw ? '偵測到星際公民結束' : '检测到星际公民退出';
    }
    // The host's LocationNameLocalizer supplies Chinese (English) labels.
    text = text.replaceAll(RegExp(r'\s*[（(][A-Za-z][A-Za-z0-9 _.-]*[）)]'), '');
    text = text.replaceAll(
      RegExp(r'原始(?:地点|地點|舰船|艦船)标识[：:]?.*|原始(?:地點|艦船)標識[：:]?.*'),
      '',
    );
    text = text.replaceAllMapped(
      RegExp(r'\bmicroTech\b', caseSensitive: false),
      (m) => readableEventName(m[0]!, locale),
    );
  } else if (text == '检测到星际公民启动' || text == '检测到 Star Citizen 启动') {
    return 'Star Citizen started';
  } else if (text == '检测到星际公民退出' || text == '检测到 Star Citizen 退出') {
    return 'Star Citizen stopped';
  }
  return text
      .replaceAllMapped(
        RegExp(
          r'\b(?:MISSION_|QT_|Location_|LOC_)[A-Za-z0-9_]+|\b[A-Za-z][A-Za-z0-9_]*_\d+\b',
          caseSensitive: false,
        ),
        (m) => readableEventName(m[0]!, locale),
      )
      .trim();
}

String? _reason(LocalHistoryEntry entry, AppStrings strings) {
  final code = entry.reasonCode;
  if (code == null) return null;
  final key = switch ((code, entry.reasonKind)) {
    (30028, 'inactive') => 'gameLog.disconnectInactive',
    (30016, 'menu') => 'gameLog.disconnectMenu',
    (30016, 'requested') => 'gameLog.disconnectRequested',
    _ => 'gameLog.disconnectUnknown',
  };
  return strings.text(key).replaceAll('{code}', '$code');
}

String eventTitleText(LocalHistoryEntry entry, AppStrings strings) {
  final reason = entry.eventType == 'ServerLeft' ? _reason(entry, strings) : null;
  return reason ?? eventDisplayText(entry.title, strings.locale);
}

String eventDetailText(
  LocalHistoryEntry entry,
  AppStrings strings, {
  String extra = '',
}) {
  if (entry.category != 'server' || entry.eventType != 'ServerJoined') {
    if (entry.eventType == 'ServerLeft' && entry.reasonCode != null) return '';
    final detail = eventDisplayText(
      [entry.detail, extra].where((s) => s.isNotEmpty).join(' · '),
      strings.locale,
    );
    if (entry.eventType == 'GameStopped') {
      final reason = _reason(entry, strings);
      if (reason != null) return detail.isEmpty ? reason : '$detail\n$reason';
    }
    return detail;
  }
  // collapseEventRows keeps each stored detail on its own line.
  return entry.detail
      .split('\n')
      .map((line) {
        final parts = line.split('/');
        final code = parts.length == 2 ? parts.first.trim().toUpperCase() : '';
        final shard = _publicShard.firstMatch(parts.last.trim().toLowerCase());
        final region = switch (code) {
          'US' || 'EU' || 'AU' || 'ASIA' => code,
          _ => _shardRegion(shard?[1]),
        };
        if (region == null) return strings.text('gameLog.regionUnknown');
        final label = strings.text('gameLog.region$region');
        final number = shard?[2];
        return number != null ? '$label #$number' : label;
      })
      .join('\n');
}

// PublicShardId: pub_<region>_<instance>_<tail>. Keep the region even
// without a numeric tail. Capture the tail as text to preserve leading zeros.
final _publicShard = RegExp(r'^pub_([a-z0-9-]+)(?:_[a-z0-9-]+)+?(?:_(\d+))?$');

// GameServerRegionPresentation checks Australian AP regions before Asia.
String? _shardRegion(String? token) {
  if (token == null) return null;
  if (token.startsWith('us')) return 'US';
  if (token.startsWith('eu')) return 'EU';
  if (token == 'aps' ||
      RegExp(r'^(au|oce|apse[246]|ap-southeast-[246])').hasMatch(token)) {
    return 'AU';
  }
  if (token.startsWith('ap') || token.startsWith('asia')) return 'ASIA';
  return null;
}

Color localEventCategoryColor(StarBridgeTokens tokens, String category) =>
    switch (category) {
      'session' => tokens.colors.success,
      'identity' || 'server' => tokens.domainColors.recon.foreground,
      'ship' => tokens.domainColors.ship.foreground,
      'location' => tokens.colors.warning,
      'life' => tokens.colors.danger,
      'contract' => tokens.domainColors.logistics.foreground,
      _ => tokens.colors.textSecondary,
    };

/// Collapse only equal stored titles in the same second and category. Do not
/// infer that target selection and route calculation are the same event.
List<(LocalHistoryEntry, int)> collapseEventRows(List<LocalHistoryEntry> rows) {
  final groups = <(int, String, String, int?, String?), (LocalHistoryEntry, int)>{};
  for (final row in rows) {
    final key = (
      row.at.millisecondsSinceEpoch ~/ 1000,
      row.category,
      row.title,
      row.reasonCode,
      row.reasonKind,
    );
    final old = groups[key];
    final first = old?.$1 ?? row;
    final detail = {
      first.detail,
      row.detail,
    }.where((s) => s.isNotEmpty).join('\n');
    groups[key] = (
      LocalHistoryEntry(
        id: first.id,
        at: first.at,
        category: first.category,
        eventType: first.eventType,
        title: first.title,
        detail: detail,
        reasonCode: first.reasonCode,
        reasonKind: first.reasonKind,
      ),
      (old?.$2 ?? 0) + 1,
    );
  }
  return groups.values.toList();
}

String contractEventDetail(
  LocalHistoryEntry entry,
  List<ContractLogRecord> records,
  AppStrings strings,
) {
  if (entry.category != 'contract') return '';
  final matches = records.where((row) {
    final shared =
        row.kind == 'ContractShareAccepted' || row.kind == 'ContractShareLeft';
    if (shared &&
        entry.eventType == 'ContractAccepted' &&
        row.contractTitle != null) {
      // Shared-member notices have no separate persisted event in older logs.
      // Attach them to the latest known acceptance of this named contract.
      // Never infer a run from a title alone or revive a cleared acceptance.
      final acceptances =
          records
              .where(
                (candidate) =>
                    candidate.kind == 'ContractOwnAccepted' &&
                    candidate.contractTitle != null &&
                    _contractName(candidate.contractTitle!) ==
                        _contractName(row.contractTitle!) &&
                    !candidate.createdAt.isAfter(row.createdAt),
              )
              .toList()
            ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return acceptances.isNotEmpty &&
          acceptances.first.createdAt
                  .difference(entry.at)
                  .inMilliseconds
                  .abs() <=
              1000 &&
          _contractName(entry.title)
              .contains(_contractName(row.contractTitle!));
    }
    final type = switch (row.kind) {
      'ContractCompleted' ||
      'ContractFailed' ||
      'ContractAbandoned' ||
      'ContractClosed' => 'ContractEnded',
      'ContractOwnAccepted' => 'ContractAccepted',
      'ContractShareAccepted' => 'ContractPlayerJoined',
      'ContractShareLeft' => 'ContractPlayerLeft',
      _ => row.kind,
    };
    return (type == entry.eventType || row.kind == entry.eventType) &&
        row.createdAt.difference(entry.at).inMilliseconds.abs() <= 1000 &&
        (row.contractTitle == null ||
            _contractName(entry.title)
                .contains(_contractName(row.contractTitle!)));
  });
  return matches
      .map((row) {
        final copy = contractCollaborationCopy(
          strings,
          kind: row.kind,
          count: row.count,
          contract: row.contractTitle,
          displayName: row.displayName,
          elapsedSeconds: row.elapsedSeconds,
          joined: row.joined,
          previousSeconds: row.previousSeconds,
        );
        if (row.kind == 'ContractShareAccepted' ||
            row.kind == 'ContractShareLeft') {
          return [copy.$1, copy.$2].where((s) => s.isNotEmpty).join(' · ');
        }
        return [
          if (row.previousSeconds != null)
            strings.text('contractCollaboration.record'),
          copy.$2,
        ].where((s) => s.isNotEmpty).join(' · ');
      })
      .where((text) => text.isNotEmpty)
      .toSet()
      .join(' · ');
}

String _contractName(String text) => text.replaceAll(RegExp(r'[\s#《》]'), '');

/// The records describe events, not live contract state. Only summarize an
/// acceptance still present in the log, never a cleared or already ended run.
String? currentContractSummary(
  List<LocalHistoryEntry> entries,
  List<ContractLogRecord> records,
) {
  ContractLogRecord? latest;
  for (final record in records) {
    if (record.kind == 'ContractOwnAccepted' &&
        (latest == null || record.createdAt.isAfter(latest.createdAt))) {
      latest = record;
    }
  }
  final name = latest?.contractTitle;
  if (latest == null || name == null || name.trim().isEmpty) return null;
  final at = latest.createdAt;
  final title = _contractName(name);
  if (title.isEmpty) return null;
  final accepted = entries.any(
    (entry) =>
        entry.category == 'contract' &&
        (entry.eventType == 'ContractAccepted' ||
            entry.eventType == 'ContractOwnAccepted') &&
        entry.at.difference(at).inMilliseconds.abs() <= 1000 &&
        _contractName(entry.title).contains(title),
  );
  if (!accepted) return null;
  const endings = {
    'ContractCompleted',
    'ContractFailed',
    'ContractAbandoned',
    'ContractClosed',
  };
  if (records.any(
    (record) =>
        endings.contains(record.kind) &&
        !record.createdAt.isBefore(at) &&
        (record.contractTitle == null ||
            _contractName(record.contractTitle!) == title),
  )) {
    return null;
  }
  if (entries.any(
    (entry) =>
        entry.category == 'contract' &&
        !entry.at.isBefore(at) &&
        (entry.eventType == 'ContractEnded' ||
            endings.contains(entry.eventType)) &&
        _contractName(entry.title).contains(title),
  )) {
    return null;
  }
  return name;
}
