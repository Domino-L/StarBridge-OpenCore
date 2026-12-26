import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'personal_profile_collaboration.dart';
import 'personal_profile_favorite_modules.dart';
import 'profile_showcase_extensions.dart';
import 'personal_profile_layout.dart';
import 'personal_profile_models.dart';
import 'personal_profile_showcases.dart';

/// Compare with what the editor actually displayed, not with raw server data:
/// rendering defaults and local projections are not proof of user edits.
Map<String, Map<String, Object?>> personalProfileEditGroups(
  PersonalProfileSnapshot displayed,
  PersonalProfileEdit edit, {
  bool fromEditor = true,
}) {
  final groups = <String, Map<String, Object?>>{};
  if (edit.about.trim() != displayed.about.trim()) {
    groups['introduction'] = {'introduction': edit.about.trim()};
  }
  if (edit.avatarStyle != displayed.avatarStyle) {
    groups['avatarStyle'] = {'avatarStyle': edit.avatarStyle};
  }
  if (edit.wallpaperId.trim() != displayed.wallpaperId.trim()) {
    groups['wallpaper'] = {'wallpaperId': edit.wallpaperId};
  }
  List<String> strings(Object? value) => [
    for (final item in (value as List? ?? const []).whereType<String>())
      item.trim(),
  ];
  final content = displayed.presentation?.content;
  final favoriteCodes = edit.favoriteShipCodes;
  if (favoriteCodes != null &&
      !listEquals(
        strings(favoriteCodes).map((code) => code.toLowerCase()).toList(),
        strings(content?['favoriteShipCodes'])
            .map((code) => code.toLowerCase())
            .toList(),
      )) {
    groups['favorites'] = {'favoriteShipCodes': favoriteCodes};
  }
  final wishlist = edit.shipWishlist;
  if (wishlist != null &&
      !listEquals(strings(wishlist), strings(content?['shipWishlist']))) {
    groups['wishlist'] = {'shipWishlist': wishlist};
  }
  // R1 P1-2: the "show on profile" switch alone changes only the
  // skilled-roles bit; nothing else in the stored layout is rewritten.
  // R2 P1-1: a stored layout that is not valid already takes the ordinary
  // path, which lays the page out again.
  final switched =
      fromEditor &&
          content?['modules'] is List &&
          changedLocalProfileFavoriteIds(displayed, edit) == null
      ? PersonalProfileShowcases.skilledRolesToggle(
          displayed.moduleLayout,
          edit.moduleLayout,
        )
      : null;
  final next = switched == null
      ? null
      : PersonalProfileShowcases.toggleSkilledRoles(
          content?['modules'],
          content?['showcases'],
          visible: switched,
          fallbackPosition: edit.moduleLayout
              .where(
                (item) =>
                    item.moduleId == PersonalProfileModuleIds.skilledRoles,
              )
              .firstOrNull
              ?.position,
        );
  final toggled = next == null ? null : switched;
  if (next != null) {
    groups['layout'] = {'modules': next.modules, 'showcases': ?next.showcases};
  }
  final layout = editedProfileLayout(displayed, edit);
  // `modules` keeps only what released clients know; the single-column order
  // and the showcase-only entries go in `showcases` (2026-11-03).
  final baseline = fromEditor
      ? PersonalProfileLayout.normalize(displayed.moduleLayout)
      : displayed.moduleLayout;
  final comparedLayout = fromEditor
      ? PersonalProfileLayout.normalize(layout)
      : layout;
  final modules = profileModulesWire(
    PersonalProfileShowcases.modulesOf(layout),
  );
  final layoutGroup = <String, Object?>{
    if (jsonEncode(
          profileModulesWire(
            PersonalProfileShowcases.modulesOf(comparedLayout),
            compare: true,
          ),
        ) !=
        jsonEncode(
          profileModulesWire(
            PersonalProfileShowcases.modulesOf(baseline),
            compare: true,
          ),
        ))
      'modules': fromEditor
          ? PersonalProfileShowcases.preserveSideRailEntry(
              modules,
              content?['modules'],
              modules: true,
            )
          : modules,
  };
  final showcases = PersonalProfileShowcases.wire(
    PersonalProfileLayout.normalize(layout),
  );
  if (jsonEncode(showcases) !=
      jsonEncode(
        PersonalProfileShowcases.wire(
          PersonalProfileLayout.normalize(displayed.moduleLayout),
        ),
      )) {
    final next = fromEditor
        ? PersonalProfileShowcases.preserveSideRailEntry(
            showcases,
            content?['showcases'],
            modules: false,
          )
        : showcases;
    final saved = content?['showcases'];
    if (jsonEncode(next) != jsonEncode(saved)) {
      layoutGroup['showcases'] = next;
    }
  }
  final picks = PersonalProfileShowcases.parseAchievements(
    edit.achievementShowcase,
  );
  if (picks != null &&
      !listEquals(
        strings(picks),
        strings(displayed.showcaseData.achievementShowcase),
      )) {
    layoutGroup['achievementShowcase'] = picks;
  }
  final extraGroups = ProfileAchievementSlots.groups(
    ProfileAchievementSlots.uniqueLayout(
      comparedLayout,
      picks ?? displayed.showcaseData.achievementShowcase,
    ),
  );
  final beforeGroups = ProfileAchievementSlots.groups(baseline);
  if (jsonEncode(extraGroups) != jsonEncode(beforeGroups) ||
      extraGroups.isNotEmpty && layoutGroup.isNotEmpty && toggled == null) {
    layoutGroup['achievementShowcaseExtras'] = extraGroups;
  }
  // The 4th showcase ship: only when it changed (2026-11-05). A server with
  // the per-module map (user 11-06) gets the whole map, `{}` to clear; the
  // server keeps the old single field in step itself.
  // A 4th ship hidden on read as a model repeat (user 11-07) is still saved
  // on the server: once the user saves other layout changes, the save also
  // sends the 4th ships as shown, so the hidden copy is cleared. A save that
  // leaves the layout untouched still writes nothing to it.
  final layoutSaved = layoutGroup.isNotEmpty;
  if (PersonalProfileFavoriteExtra.serverHoldsEach(content)) {
    var extras = PersonalProfileFavoriteExtra.editEach(
      baseline,
      comparedLayout,
    );
    if (extras == null && layoutSaved) {
      final next = PersonalProfileFavoriteExtra.eachOf(
        PersonalProfileFavoriteExtra.attachEach(
          layout,
          PersonalProfileFavoriteExtra.eachOf(layout),
        ),
      );
      final saved =
          PersonalProfileFavoriteExtra.parseEach(
            content!['favoriteShowcaseExtras'],
          ) ??
          const <String, String>{};
      final same =
          next.length == saved.length &&
          next.entries.every((e) => saved[e.key] == e.value);
      if (!same) extras = next;
    }
    if (extras != null) layoutGroup['favoriteShowcaseExtras'] = extras;
  } else {
    var extra = PersonalProfileFavoriteExtra.edit(baseline, comparedLayout);
    if (extra == null && layoutSaved) {
      final next = PersonalProfileFavoriteExtra.of(
        PersonalProfileFavoriteExtra.attach(
          layout,
          PersonalProfileFavoriteExtra.of(layout),
        ),
      );
      final saved = PersonalProfileFavoriteExtra.parse(
        content?['favoriteShowcaseExtra'],
      );
      if (next != null && saved != null && next.join(',') != saved.join(',')) {
        extra = next;
      }
    }
    if (extra != null) layoutGroup['favoriteShowcaseExtra'] = extra;
  }
  if (toggled != null && layoutGroup.containsKey('achievementShowcase')) {
    groups['layout']!['achievementShowcase'] =
        layoutGroup['achievementShowcase'];
  }
  if (toggled == null && layoutGroup.isNotEmpty) {
    // A layout write that does not change the showcases still sends the
    // server's saved list, minus entries this client never shows (a showcase
    // without its module, retired ids), in their saved order and switches
    // (TODO 43, R1). It can only shrink, so it stays within the server limit.
    final saved = content?['showcases'];
    if (!layoutGroup.containsKey('showcases') && saved is List) {
      final shownIds = {for (final item in layout) item.moduleId};
      final kept = [
        for (final entry in saved)
          if (entry is Map &&
              entry['id'] is String &&
              (PersonalProfileShowcaseIds.isShowcaseOnly(
                    entry['id'] as String,
                  ) ||
                  shownIds.contains(entry['id'])))
            entry,
      ];
      if (kept.length != saved.length) layoutGroup['showcases'] = kept;
    }
    groups['layout'] = layoutGroup;
  }
  final style = changedPersonalProfilePlayStyle(displayed, edit.playStyle);
  if (style != null) {
    final changed = <String, Object?>{
      if (style.roles != null) 'skilledRoles': style.roles,
      if (style.interests != null) 'participationInterests': style.interests,
      if (style.support != null) 'supportCapabilities': style.support,
      // Only a page whose server returned the field can hold it (11-05).
      if (style.mainRole != null &&
          displayed.presentation?.content.containsKey('mainRole') == true)
        'mainRole': style.mainRole,
    };
    // A server main role stored as a localized name: a role list now sent
    // as ids carries its id too, so the server does not clear it (TODO 43).
    final storedMainRole = content?['mainRole'];
    final roles = changed['skilledRoles'];
    if (!changed.containsKey('mainRole') &&
        roles is List &&
        storedMainRole is String) {
      final mainId = ProfileCollaboration.canonicalId(storedMainRole, 'roles');
      if (mainId != storedMainRole && roles.contains(mainId)) {
        changed['mainRole'] = mainId;
      }
    }
    if (changed.isNotEmpty) groups['playStyle'] = changed;
  }
  final schedule = edit.schedule;
  if (schedule != null &&
      jsonEncode(profileScheduleFields(schedule)) !=
          jsonEncode(
            profileScheduleFields(
              PersonalProfileSchedule(
                timeZoneId: displayed.timeZoneLabel,
                rhythm: displayed.activityRhythm,
                windows: displayed.availabilityWindows,
              ),
            ),
          )) {
    groups['schedule'] = profileScheduleFields(schedule);
  }
  // Callsign and visibility are separate explicit authorities, never page groups.
  return groups;
}

/// The layout of [edit] with a changed flat favourite list laid out in it.
List<PersonalProfileModuleLayoutItem> editedProfileLayout(
  PersonalProfileSnapshot displayed,
  PersonalProfileEdit edit,
) {
  final ids = changedLocalProfileFavoriteIds(displayed, edit);
  return ids == null
      ? edit.moduleLayout
      : ProfileFavoriteModules.materialize([
          for (final module in edit.moduleLayout)
            PersonalProfileModuleLayoutItem(
              moduleId: module.moduleId,
              achievementIds: module.achievementIds,
              size: module.size,
              isVisible: module.isVisible,
              position: module.position,
            ),
        ], ids);
}

List<Map<String, Object?>> profileModulesWire(
  List<PersonalProfileModuleLayoutItem> value, {
  bool compare = false,
}) => [
  for (var index = 0; index < value.length; index++)
    {
      'id': value[index].moduleId,
      'span': value[index].size.span,
      'isVisible': value[index].isVisible,
      'order': index,
      'position': value[index].position,
      if (compare)
        'favoriteShipIds': [
          for (final id in value[index].favoriteShipIds ?? const <String>[])
            id.toLowerCase(),
        ]
      else if (value[index].favoriteShipIds != null)
        'favoriteShipIds': value[index].favoriteShipIds,
    },
];

List<String>? changedLocalProfileFavoriteIds(
  PersonalProfileSnapshot displayed,
  PersonalProfileEdit edit,
) {
  final ids = edit.favoriteShipIds;
  final baseline =
      displayed.local?.favoriteShipIds ??
      ProfileFavoriteModules.selections(displayed.moduleLayout);
  return ids == null ||
          listEquals(
            ids.map((id) => id.toLowerCase()).toList(),
            (baseline ?? const <String>[])
                .map((id) => id.toLowerCase())
                .toList(),
          )
      ? null
      : ids;
}

PersonalProfilePlayStyle? changedPersonalProfilePlayStyle(
  PersonalProfileSnapshot displayed,
  PersonalProfilePlayStyle? draft,
) {
  if (draft == null) return null;
  List<String>? changed(
    List<String>? ids,
    List<PersonalProfileTagValue> baseline,
    String field,
  ) {
    if (ids == null) return null;
    final before = {...ProfileCollaboration.ids(baseline, field)};
    final after = {for (final id in ids) id.trim()};
    if (setEquals(before, after)) return null;
    return [
      ...before.where(after.contains),
      ...after.where((id) => !before.contains(id)),
    ];
  }

  final main = displayed.roles.where((role) => role.isPrimary).firstOrNull;
  final mainId = main == null ? '' : ProfileCollaboration.idOf(main, 'roles');
  final mainChanged =
      draft.mainRole != null && draft.mainRole!.trim() != mainId;
  final roles =
      changed(draft.roles, displayed.roles, 'roles') ??
      (mainChanged && draft.roles != null
          ? ProfileCollaboration.ids(displayed.roles, 'roles')
          : null);
  final interests = changed(
    draft.interests,
    displayed.participationInterests,
    'interests',
  );
  final support = changed(
    draft.support,
    displayed.supportCapabilities,
    'support',
  );
  if (!mainChanged && roles == null && interests == null && support == null) {
    return null;
  }
  return PersonalProfilePlayStyle(
    roles: roles,
    interests: interests,
    support: support,
    mainRole: mainChanged ? draft.mainRole : null,
  );
}

/// Keep even hidden windows, unrecognized rhythms and legacy summary times
/// exactly as read. Projecting these through the editor can lose data.
Map<String, Map<String, Object?>> personalProfileZoneGroup(
  PersonalProfileSnapshot current,
  String zone,
) {
  final content = current.presentation!.content;
  final fields = profileScheduleFields(
    PersonalProfileSchedule(
      windows: current.availabilityWindows,
      rhythm: current.activityRhythm,
      timeZoneId: zone,
    ),
  );
  return {
    'schedule': {
      for (final key in fields.keys)
        if (content.containsKey(key)) key: content[key],
      'availabilityTimeZoneId': fields['availabilityTimeZoneId'],
    },
  };
}

Map<String, Object?> profileScheduleFields(PersonalProfileSchedule schedule) {
  final windows = schedule.windows;
  final zone = schedule.timeZoneId.trim();
  return {
    'showOnlineTime': windows.isNotEmpty,
    'onlineTimeStart': windows.isEmpty ? '19:00' : windows.first.startTime,
    'onlineTimeEnd': windows.isEmpty ? '22:00' : windows.first.endTime,
    'availabilityTimeZoneId': zone.isEmpty ? null : zone,
    'availabilityWindows': [
      for (final window in windows)
        {
          ...window.toJson(),
          // Java's strict page contract orders Monday first, Sunday last.
          // Sort a copy: click order and the editor's draft remain untouched.
          'days': [...window.days]
            ..sort((a, b) => (a == 0 ? 7 : a).compareTo(b == 0 ? 7 : b)),
        },
    ],
    'activityRhythm': switch (schedule.rhythm) {
      PersonalProfileActivityRhythm.casual => '休闲',
      PersonalProfileActivityRhythm.regular => '稳定活跃',
      PersonalProfileActivityRhythm.intensive => '高频活跃',
      PersonalProfileActivityRhythm.weekends => '周末为主',
      PersonalProfileActivityRhythm.irregular => '不固定',
    },
  };
}
