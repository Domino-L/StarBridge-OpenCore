import 'personal_profile_auto_import_validation.dart';
import 'personal_profile_collaboration.dart';
import 'personal_profile_edit_groups.dart';
import 'personal_profile_layout.dart';
import 'personal_profile_models.dart';
import 'personal_profile_presentation.dart';
import 'personal_profile_showcases.dart';
import 'profile_showcase_extensions.dart';

// A group read from the linked old page is shown to its owner only, and the
// server stores a group as a whole. An automatic save must therefore not
// publish an old value the owner never changed, and a save by the owner
// publishes the group exactly as it was on screen.

/// Whether an automatic save of [edit] could also publish something from the
/// old page.
///
/// [local] is the raw local file: what a projection filled in from the page
/// is not a choice the owner made here.
bool keepsInheritedValues(
  String group,
  Map<String, Object?> edit,
  PersonalProfilePresentation page,
  Map<String, Object?> local,
) {
  if (page.origins[group] != 'linkedLegacy') return false;
  final content = page.content;
  switch (group) {
    case 'playStyle':
      final style = local['playStyle'] as Map?;
      final cleared = local['fieldStates'] as Map?;
      bool chosen(String field) => switch (style?[field]) {
        final List tags => tags.isNotEmpty || cleared?[field] == true,
        _ => false,
      };
      // An edit can carry the old main role in a new spelling, so compare the
      // result with the local file rather than look for the field.
      String role(Object? value) => value is String && value.trim().isNotEmpty
          ? ProfileCollaboration.canonicalId(value.trim(), 'roles')
          : '';
      final main = role(
        edit.containsKey('mainRole') ? edit['mainRole'] : content['mainRole'],
      );
      return main.isNotEmpty && main != role(local['mainRole']) ||
          const {
            'skilledRoles': 'roles',
            'participationInterests': 'interests',
            'supportCapabilities': 'support',
          }.entries.any(
            (field) =>
                _hasValue(content[field.key]) &&
                !(edit.containsKey(field.key) && chosen(field.value)),
          );
    case 'schedule':
      return _hasValue(content['availabilityTimeZoneId']) &&
          (local['schedule'] as Map?)?['timeZoneId'] == null;
    case 'layout':
      // Once projected, nobody can tell which showcase a ship or an
      // achievement came from. Any old one keeps the group here.
      return _ships(content).isNotEmpty ||
          _hasValue(content['achievementShowcase']) ||
          _hasValue(content['achievementShowcaseExtras']) ||
          _hasValue(content['showcases']) && !_hasValue(local['showcases']) ||
          _hasValue(content['modules']) && !hasSavedProfileLayout(local);
    default:
      // The other groups hold one value, which the edit replaces.
      return false;
  }
}

/// The complete [groups] as the owner sees them, for the ones read from the
/// old page. Every field is named, so nothing of the page the save lands on
/// can come along unseen. Groups with a single value need no completion.
Map<String, Map<String, Object?>> shownInheritedGroups(
  PersonalProfileSnapshot displayed,
  PersonalProfileEdit edit,
  Iterable<String> groups,
) {
  final page = displayed.presentation;
  return {
    for (final group in groups)
      if (page?.origins[group] == 'linkedLegacy')
        if (group == 'playStyle')
          group: _shownPlayStyle(displayed, edit.playStyle)
        else if (group == 'schedule')
          group: profileScheduleFields(
            edit.schedule ??
                PersonalProfileSchedule(
                  timeZoneId: displayed.timeZoneLabel,
                  rhythm: displayed.activityRhythm,
                  windows: displayed.availabilityWindows,
                ),
          )
        else if (group == 'layout')
          group: _shownLayout(displayed, edit),
  };
}

/// Whether [group] can no longer be saved the way it was opened: it has become
/// the linked old page, or the server holds other fields for it than before.
/// A group of one value is replaced as a whole: confirming the conflict is enough.
bool inheritedGroupOutdated(
  String group,
  PersonalProfilePresentation opened,
  PersonalProfilePresentation latest,
) {
  if (opened.origins[group] != 'linkedLegacy') {
    return const {'playStyle', 'schedule', 'layout'}.contains(group) &&
        latest.origins[group] == 'linkedLegacy';
  }
  bool changed(bool Function(Map<String, Object?> content) holds) =>
      holds(opened.content) != holds(latest.content);
  return switch (group) {
    'playStyle' => changed((content) => content['mainRole'] is String),
    'layout' =>
      changed(PersonalProfileFavoriteExtra.serverHolds) ||
          changed(PersonalProfileFavoriteExtra.serverHoldsEach),
    _ => false,
  };
}

/// [groups] ready to be written on [latest]. Achievements another device added
/// since the editor opened were not on screen: they are written as empty.
Map<String, Map<String, Object?>> completeInheritedGroups(
  Map<String, Map<String, Object?>> groups,
  PersonalProfilePresentation opened,
  PersonalProfilePresentation latest,
) => {
  for (final MapEntry(key: group, value: fields) in groups.entries)
    group: {
      if (group == 'layout' && opened.origins[group] == 'linkedLegacy')
        for (final field in const [
          'achievementShowcase',
          'achievementShowcaseExtras',
        ])
          if (latest.content[field] is List) field: const <Object?>[],
      ...fields,
    },
};

Map<String, Object?> _shownPlayStyle(
  PersonalProfileSnapshot displayed,
  PersonalProfilePlayStyle? edit,
) {
  // An old local file may hold a tag with spaces around it or in two cases,
  // which the server refuses.
  List<String> clean(List<String> tags) {
    final seen = <String>{};
    return [
      for (final tag in tags.map((tag) => tag.trim()))
        if (tag.isNotEmpty && seen.add(tag.toLowerCase())) tag,
    ];
  }

  final roles = clean(
    edit?.roles ?? ProfileCollaboration.ids(displayed.roles, 'roles'),
  );
  final main =
      edit?.mainRole?.trim() ??
      displayed.roles
          .where((role) => role.isPrimary)
          .map((role) => ProfileCollaboration.idOf(role, 'roles').trim())
          .firstOrNull;
  return {
    'skilledRoles': roles,
    'participationInterests': clean(
      edit?.interests ??
          ProfileCollaboration.ids(
            displayed.participationInterests,
            'interests',
          ),
    ),
    'supportCapabilities': clean(
      edit?.support ??
          ProfileCollaboration.ids(displayed.supportCapabilities, 'support'),
    ),
    // Only a page whose server returned the field can hold it (11-05).
    if (displayed.presentation!.content.containsKey('mainRole'))
      'mainRole':
          roles
              .where((role) => role.toLowerCase() == main?.toLowerCase())
              .firstOrNull ??
          '',
  };
}

Map<String, Object?> _shownLayout(
  PersonalProfileSnapshot displayed,
  PersonalProfileEdit edit,
) {
  final content = displayed.presentation!.content;
  final arranged = PersonalProfileLayout.normalize(
    editedProfileLayout(displayed, edit),
  );
  // What a hidden showcase holds was never on screen. Only the owner's own
  // choices in the local file are kept; the rest came from the old page.
  final own = _OwnPicks(displayed.local?.savedLayout ?? const {});
  final main = displayed.showcaseData.achievementShowcase;
  bool shows(Iterable<PersonalProfileModuleLayoutItem> layout, String id) =>
      layout.any((item) => item.moduleId == id && item.isVisible);
  const mainId = PersonalProfileShowcaseIds.achievements;
  final hiddenShips = {
    for (final item in displayed.moduleLayout)
      if (!item.isVisible)
        for (final id in [...?item.favoriteShipIds, ...?item.showcaseExtra])
          id.toLowerCase(),
  };
  final hiddenAchievements = {
    for (final item in displayed.moduleLayout)
      if (!item.isVisible) ...?item.achievementIds,
    if (!shows(displayed.moduleLayout, mainId)) ...?main,
  };
  final chosen =
      PersonalProfileShowcases.parseAchievements(edit.achievementShowcase) ??
      main;
  final picks = shows(arranged, mainId)
      ? chosen
      : chosen
            ?.where(
              (id) =>
                  !hiddenAchievements.contains(id) ||
                  own.achievements.contains(id),
            )
            .toList();
  List<String>? kept(PersonalProfileModuleLayoutItem item, List<String>? ids) =>
      ids
          ?.where(
            (id) =>
                !hiddenShips.contains(id.toLowerCase()) ||
                own.ships(item.moduleId).contains(id.toLowerCase()),
          )
          .toList();
  final layout = ProfileAchievementSlots.uniqueLayout([
    for (final item in arranged)
      if (item.isVisible)
        item
      else
        PersonalProfileModuleLayoutItem(
          moduleId: item.moduleId,
          size: item.size,
          isVisible: false,
          position: item.position,
          favoriteShipIds: kept(item, item.favoriteShipIds),
          showcaseExtra: kept(item, item.showcaseExtra),
          achievementIds: item.achievementIds
              ?.where((id) => !hiddenAchievements.contains(id))
              .toList(),
        ),
  ], picks);
  final extras = ProfileAchievementSlots.groups(layout);
  final modules = _fitting(
    PersonalProfileShowcases.preserveSideRailEntry(
      profileModulesWire(PersonalProfileShowcases.modulesOf(layout)),
      content['modules'],
      modules: true,
    ),
    content['modules'],
    PersonalProfileLayout.maxModules,
  );
  return {
    'modules': modules,
    'showcases': _fitting(
      PersonalProfileShowcases.preserveSideRailEntry(
        PersonalProfileShowcases.wire(layout),
        content['showcases'],
        modules: false,
      ),
      content['showcases'],
      PersonalProfileShowcases.maximum,
      modules: modules,
    ),
    if (picks != null || _hasValue(content['achievementShowcase']))
      'achievementShowcase': picks ?? const <String>[],
    if (extras.isNotEmpty || content['achievementShowcaseExtras'] is List)
      'achievementShowcaseExtras': extras,
    if (PersonalProfileFavoriteExtra.serverHoldsEach(content))
      'favoriteShowcaseExtras': PersonalProfileFavoriteExtra.eachOf(
        PersonalProfileFavoriteExtra.attachEach(
          layout,
          PersonalProfileFavoriteExtra.eachOf(layout),
        ),
      )
    else if (PersonalProfileFavoriteExtra.serverHolds(content))
      'favoriteShowcaseExtra':
          PersonalProfileFavoriteExtra.of(
            PersonalProfileFavoriteExtra.attach(
              layout,
              PersonalProfileFavoriteExtra.of(layout),
            ),
          ) ??
          const <String>[],
  };
}

/// The layout choices in the owner's local file.
final class _OwnPicks {
  _OwnPicks(this._saved)
    : achievements = {
        for (final id in _saved['achievementShowcase'] as List? ?? const [])
          if (id is String) id,
      };

  final Map<String, Object?> _saved;
  final Set<String> achievements;

  Set<String> ships(String moduleId) {
    final modules = (_saved['modules'] as List? ?? const []).whereType<Map>();
    final assigned = modules.any((module) => module['favoriteShipIds'] is List);
    // Before every module had its own ships the file held one flat list.
    final own = assigned
        ? modules.where((module) => module['id'] == moduleId).firstOrNull
        : _saved;
    return {
      for (final id in own?['favoriteShipIds'] as List? ?? const [])
        if (id is String) id.toLowerCase(),
    };
  }
}

/// A full list has no room for everything the editor adds. Leaves out entries
/// that mean the same when absent: a default nobody stored, or a hidden showcase
/// that [modules] holds as hidden anyway. Whatever else is too much is refused
/// by the Host, never cut off here.
List<Map<String, Object?>> _fitting(
  List<Map<String, Object?>> entries,
  Object? saved,
  int limit, {
  List<Map<String, Object?>> modules = const [],
}) {
  var excess = entries.length - limit;
  if (excess <= 0) return entries;
  Set<Object?> ids(Object? list) => {
    for (final entry in list as List? ?? const [])
      if (entry is Map) entry['id'],
  };
  final stored = ids(saved), held = ids(modules);
  bool implied(Map<String, Object?> entry) {
    final id = entry['id'], visible = entry['isVisible'] == true;
    if (!visible && held.contains(id)) return true;
    return !stored.contains(id) &&
        visible == PersonalProfileShowcaseIds.visibleByDefault.contains(id) &&
        (entry['favoriteShipIds'] as List? ?? const []).isEmpty;
  }

  return [
    for (final entry in entries)
      if (!(excess > 0 && implied(entry) && excess-- > 0)) entry,
  ];
}

bool _hasValue(Object? value) => switch (value) {
  null => false,
  final String text => text.trim().isNotEmpty,
  final List items => items.any((item) => item is! List || item.isNotEmpty),
  final Map entries => entries.isNotEmpty,
  _ => true,
};

/// Every ship picked anywhere in the layout group of a page.
Set<String> _ships(Map<String, Object?> content) => {
  for (final list in [
    content['favoriteShowcaseExtra'],
    for (final module in content['modules'] as List? ?? const [])
      if (module is Map) module['favoriteShipIds'],
    if (content['favoriteShowcaseExtras'] case final Map extras)
      extras.values.toList(),
  ])
    if (list is List)
      for (final id in list)
        if (id is String && id.isNotEmpty) id.toLowerCase(),
};
