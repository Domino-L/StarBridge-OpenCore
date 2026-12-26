import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../composition/account_connection_notice.dart';
import '../../composition/app_composition.dart';
import '../../composition/handle_mismatch_banner.dart';
import '../../runtime/example_scene_control.dart';
import '../../runtime/service_version_notice_surface.dart';
import '../../runtime/silent_update_notice_surface.dart';
import '../chrome/shell_chrome_projection.dart';
import 'connection_status_notice.dart';
import 'sharing_status_notice.dart';
import 'example_scene_notice.dart';

/// Original runtime summaries only; retry and navigation keep their owners.
List<Widget> shellRuntimeNotices({
  required AppComposition composition,
  required ShellChromeProjection projection,
  required ExampleSceneControl exampleSceneControl,
  required VoidCallback onOpenPrivacy,
  Future<void> Function()? onRetryConnection,
  Future<void> Function()? onHandleMismatch,
}) => [
  if (!exampleSceneControl.active)
    SilentUpdateNoticeSurface(
      key: const ValueKey('silent-update-notice'),
      session: composition.firstUseSession,
    ),
  if (!exampleSceneControl.active)
    ServiceVersionNoticeSurface(
      key: const ValueKey('service-version-notice'),
      session: composition.firstUseSession,
    ),
  if (exampleSceneControl.active)
    ExampleSceneNotice(control: exampleSceneControl),
  if (projection.connectionIssue case final issue?)
    AccountConnectionNotice(
      account: composition.account,
      issue: issue,
      child: ConnectionStatusNotice(
        issue: issue,
        retrying:
            projection.connectionIssueUsesAccountAction &&
            projection.accountBusy,
        onRetry: projection.connectionIssueUsesAccountAction
            ? () async {
                await composition.resolveAccountIssue();
              }
            : onRetryConnection,
      ),
    ),
  if (!exampleSceneControl.active &&
      projection.connectionIssue == null &&
      composition.localPrivacy != null)
    SharingStatusNotice(
      status: composition.shellIndicators.sharingStatus!,
      onRetry: () => composition.shellIndicators.sharingStatus!.canRetry
          ? () => unawaited(composition.shellIndicators.sharingStatus!.retry())
          : null,
      onOpenSettings: onOpenPrivacy,
      unconfirmedNames: () =>
          composition.shellIndicators.sharingStatus!.unconfirmedNames,
      onReviewOrganizations: () {
        final review = composition.localPrivacy?.requestCommunityConfirmation;
        if (review == null) {
          onOpenPrivacy();
        } else {
          review();
        }
      },
    ),
  if (!exampleSceneControl.active)
    HandleMismatchBanner(
      module: composition.handleMismatch,
      onOpen: onHandleMismatch == null
          ? null
          : () => unawaited(onHandleMismatch()),
    ),
];
