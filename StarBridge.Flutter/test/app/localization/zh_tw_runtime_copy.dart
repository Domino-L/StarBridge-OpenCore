import 'dart:convert';

import 'package:starbridge_flutter/app/localization/achievement_scm_names.dart';
import 'package:starbridge_flutter/app/localization/app_strings.dart';
import 'package:starbridge_flutter/app/localization/global_quiet_strings.dart';
import 'package:starbridge_flutter/app/runtime/test_build_notice_copy.dart';
import 'package:starbridge_flutter/features/achievements/achievement_checklist_data.dart';
import 'package:starbridge_flutter/features/achievements/scm_achievement_key.dart';
import 'package:starbridge_flutter/features/common/chat_reply_widgets.dart';
import 'package:starbridge_flutter/features/common/last_online_days.dart';
import 'package:starbridge_flutter/features/common/organization_activity_copy.dart';
import 'package:starbridge_flutter/features/common/organization_governance_copy.dart';
import 'package:starbridge_flutter/features/communities/community_announcements_copy.dart';
import 'package:starbridge_flutter/features/communities/community_chat_copy.dart';
import 'package:starbridge_flutter/features/communities/community_creation_copy.dart';
import 'package:starbridge_flutter/features/communities/community_disband_copy.dart';
import 'package:starbridge_flutter/features/communities/community_invitation_send_copy.dart';
import 'package:starbridge_flutter/features/communities/community_invite_copy.dart';
import 'package:starbridge_flutter/features/communities/community_logs_copy.dart';
import 'package:starbridge_flutter/features/communities/community_management_copy.dart';
import 'package:starbridge_flutter/features/communities/community_member_removal_copy.dart';
import 'package:starbridge_flutter/features/communities/community_member_role_copy.dart';
import 'package:starbridge_flutter/features/communities/community_ownership_exit_copy.dart';
import 'package:starbridge_flutter/features/communities/community_ownership_transfer_copy.dart';
import 'package:starbridge_flutter/features/communities/community_profile_copy.dart';
import 'package:starbridge_flutter/features/communities/community_roles_copy.dart';
import 'package:starbridge_flutter/features/communities/community_ships_copy.dart';
import 'package:starbridge_flutter/features/communities/community_workspace_copy.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_bundle_copy.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_contracts_copy.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_listing_copy.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_listing_errors.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_records_copy.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_recovery.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_copy.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_chat_entry.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_copy.dart';
import 'package:starbridge_flutter/features/marketplace/marketplace_trade_profile_copy.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_copy.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_copy_behavior_prompt.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_copy_game_log.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_copy_nolog.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_copy_profile.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_copy_recovery.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_copy_setup.dart';
import 'package:starbridge_flutter/features/onboarding/onboarding_copy_verify.dart';
import 'package:starbridge_flutter/features/settings/application_update_strings.dart';
import 'package:starbridge_flutter/features/settings/service_version_notice.dart';
import 'package:starbridge_flutter/features/settings/settings_entry_catalog.dart';
import 'package:starbridge_flutter/features/tools/catalog_names.dart';
import 'package:starbridge_flutter/features/tools/key_bindings_caps.dart';
import 'package:starbridge_flutter/features/tools/key_bindings_names.dart';
import 'package:starbridge_flutter/features/tools/key_bindings_port.dart';
import 'package:starbridge_flutter/shared/guide/guide_copy_empty.dart';
import 'package:starbridge_flutter/shared/guide/guide_copy_notice.dart';
import 'package:starbridge_flutter/shared/guide/guide_copy_tips.dart';
import 'package:starbridge_flutter/shared/guide/guide_copy_tours.dart';
import 'package:starbridge_flutter/shared/ships/ship_reviewed_display.dart';

import 'zh_tw_source_copy.dart';

Iterable<CopyRow> runtimeCopy(AppStrings strings) sync* {
  final english = strings.locale.languageCode == 'en';
  final records = <String, Map<String, (String, String, String)>>{
    'chatReplyCopy': chatReplyCopy,
    'organizationActivityCopy': organizationActivityCopy,
    'organizationGovernanceCopy': organizationGovernanceCopy,
    'communityAnnouncementsCopy': communityAnnouncementsCopy,
    'communityChatCopy': communityChatCopy,
    'communityCreationCopy': communityCreationCopy,
    'communityDisbandCopy': communityDisbandCopy,
    'invitationSendCopy': invitationSendCopy,
    'communityInviteCopy': communityInviteCopy,
    'communityLogsCopy': communityLogsCopy,
    'communityManagementCopy': communityManagementCopy,
    'communityMemberRemovalCopy': communityMemberRemovalCopy,
    'communityMemberRoleCopy': communityMemberRoleCopy,
    'communityOwnershipExitCopy': communityOwnershipExitCopy,
    'communityOwnershipTransferCopy': communityOwnershipTransferCopy,
    'communityProfileCopy': communityProfileCopy,
    'communityRolesCopy': communityRolesCopy,
    'communityShipsCopy': communityShipsCopy,
    'communityWorkspaceCopy': communityWorkspaceCopy,
    'onboardingBehaviorPromptWords': onboardingBehaviorPromptWords,
    'onboardingGameLogWords': onboardingGameLogWords,
    'onboardingNoLogWords': onboardingNoLogWords,
    'onboardingProfileWords': onboardingProfileWords,
    'onboardingRecoveryWords': onboardingRecoveryWords,
    'onboardingSetupWords': onboardingSetupWords,
    'onboardingVerifyWords': onboardingVerifyWords,
    'catalogBlueprintKindNames': catalogBlueprintKindNames,
    'guideEmptyWords': guideEmptyWords,
    'guideNoticeWords': guideNoticeWords,
    'guideTipWords': guideTipWords,
    'guideTourWords': guideTourWords,
    'shipCategoryLabels': shipCategoryLabels,
    'shipGroundSizeLabels': shipGroundSizeLabels,
  };
  for (final table in records.entries) {
    for (final entry in table.value.entries) {
      yield (
        '${table.key}:${entry.key}',
        english ? entry.value.$3 : entry.value.$2,
      );
    }
  }

  final lists = <String, Map<String, List<String>>>{
    'marketBundleCopy': marketBundleCopy,
    'contractCopy': contractCopy,
    'listingCopy': listingCopy,
    'listingErrors': listingErrors,
    'recordsCopy': recordsCopy,
    'marketplaceRecoveryCopy': marketplaceRecoveryCopy,
    'chatCopy': chatCopy,
    'tradeChatEntryCopy': tradeChatEntryCopy,
    'tradeCopy': tradeCopy,
    'tradeProfileCopy': tradeProfileCopy,
    'applicationUpdateStrings': applicationUpdateStrings,
    'serviceVersionNoticeStrings': serviceVersionNoticeStrings,
  };
  for (final table in lists.entries) {
    for (final entry in table.value.entries) {
      yield ('${table.key}:${entry.key}', entry.value[english ? 2 : 1]);
    }
  }
  if (!english) {
    for (final entry in catalogMissionTypeNames.entries) {
      yield ('catalogMissionTypeNames:${entry.key}', entry.value.$2);
    }
  }
  for (final checklist in achievementChecklists.entries) {
    for (final group in checklist.value) {
      final title = group.title;
      if (title != null) {
        yield ('${checklist.key}:title', english ? title.$3 : title.$2);
      }
      for (final (id, name) in group.items) {
        yield ('${checklist.key}:$id', english ? name.$3 : name.$2);
      }
    }
  }
  yield (
    'lastOnlineToday',
    english ? lastOnlineToday.en : lastOnlineToday.hant,
  );
  yield (
    'lastOnlineYesterday',
    english ? lastOnlineYesterday.en : lastOnlineYesterday.hant,
  );
  yield ('testBuildNoticeBody', testBuildNoticeBody(strings.locale));
}

// Enumerate private keys from source, but ask the product for the actual text.
Iterable<CopyRow> lookupCopy(
  AppStrings strings,
  String path,
  String name,
  String data,
) sync* {
  if (name == 'recordKey') {
    final value = switch (path.split('/').last) {
      'global_quiet_strings.dart' => GlobalQuietCopy(strings.locale).text(data),
      'settings_entry_catalog.dart' => settingsEntryText(strings, data),
      'onboarding_copy.dart' => OnboardingCopy(strings.locale).text(data),
      _ => null,
    };
    if (value != null) yield ('$path:$data', value);
    return;
  }
  if (name == '_table') {
    final language = strings.locale.languageCode == 'en' ? 'en' : 'zh-TW';
    for (final row in (jsonDecode(data) as List).cast<Map<String, dynamic>>()) {
      final title = row['title'] as String;
      final group = row['group'] as String;
      final key = scmAchievementKey(
        group == scmDailyGroup ? 'NORMAL' : group,
        title,
      );
      yield ('$path:$title:name', scmAchievementName(key, title, language));
      final condition = row['condition'] as Map<String, dynamic>?;
      if (condition != null) {
        yield (
          '$path:$title:condition',
          scmAchievementCondition(key, condition['source'] as String, language),
        );
      }
    }
    return;
  }
  for (final row in const LineSplitter().convert(data.trim())) {
    final id = row.split('|').first;
    final value = switch (name) {
      '_actionRows' => keyBindingOwnName(strings, id),
      '_mapRows' => keyBindingMapName(strings, KeyBindingMap(id, const [])),
      '_capRows' => keyBindingCapLabel(strings, id),
      _ => null,
    };
    if (value == null) throw StateError('Missing $path:$name:$id');
    yield ('$path:$name:$id', value);
  }
}
