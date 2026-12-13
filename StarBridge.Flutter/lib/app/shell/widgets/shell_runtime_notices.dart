import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../composition/app_composition.dart';
import '../../composition/handle_mismatch_banner.dart';
import '../../runtime/example_scene_control.dart';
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
  if (exampleSceneControl.active)
    ExampleSceneNotice(control: exampleSceneControl),
  if (projection.connectionIssue case final issue?)
    ConnectionStatusNotice(
      issue: issue,
      retrying:
          projection.connectionIssueUsesAccountAction && projection.accountBusy,
      onRetry: projection.connectionIssueUsesAccountAction
          ? () async {
              await composition.resolveAccountIssue();
            }
          : onRetryConnection,
    ),
  if (!exampleSceneControl.active &&
      projection.connectionIssue == null &&
      composition.localPrivacy != null)
    SharingStatusNotice(
      status: composition.sharingStatus!,
      onRetry: () => composition.sharingStatus!.canRetry
          ? () => unawaited(composition.sharingStatus!.retry())
          : null,
      onOpenSettings: onOpenPrivacy,
      unconfirmedNames: () => composition.sharingStatus!.unconfirmedNames,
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
