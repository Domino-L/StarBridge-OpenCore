import 'package:flutter/material.dart';

import 'authoritative_privacy_setting.dart';
import 'direct_message_privacy_module.dart';

/// Set where SCM Core owns direct messages: the stranger-message setting is
/// changed on the SCM website, so the row says so instead of "unavailable".
class DirectMessagePrivacyOnWeb extends InheritedWidget {
  const DirectMessagePrivacyOnWeb({required super.child, super.key});
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DirectMessagePrivacyOnWeb>() !=
      null;
  @override
  bool updateShouldNotify(DirectMessagePrivacyOnWeb oldWidget) => false;
}

class DirectMessagePrivacySetting extends StatelessWidget {
  const DirectMessagePrivacySetting({this.module, super.key});

  final DirectMessagePrivacyModule? module;

  @override
  Widget build(BuildContext context) {
    final value = module;
    if (value == null) {
      return _setting(onWeb: DirectMessagePrivacyOnWeb.of(context));
    }
    return ValueListenableBuilder<DirectMessagePrivacyProjection>(
      valueListenable: value.projection,
      builder: (context, projection, _) => _setting(
        projection: projection,
        onChanged: value.save,
        onRetry: value.refresh,
      ),
    );
  }

  Widget _setting({
    DirectMessagePrivacyProjection? projection,
    Future<bool> Function(bool)? onChanged,
    Future<void> Function()? onRetry,
    bool onWeb = false,
  }) {
    final snapshot = projection?.snapshot;
    final availability = snapshot?.availability;
    return AuthoritativePrivacySetting(
      confirmedValue: () =>
          module?.projection.value.snapshot.allowStrangerDirectMessages ??
          false,
      failureKey: () => _failureText(false, module?.projection.value.failure),
      presentationChanges: module?.projection,
      settingKey: const Key('privacy-stranger-messages-authoritative'),
      titleKey: 'settings.privacy.social.strangerMessages',
      descriptionKey: 'settings.privacy.social.strangerMessagesDescription',
      value: availability == DirectMessagePrivacyAvailability.available
          ? snapshot?.allowStrangerDirectMessages
          : null,
      enabled: projection?.canEdit ?? false,
      loading: availability == DirectMessagePrivacyAvailability.loading,
      saving: projection?.operation == DirectMessagePrivacyOperation.saving,
      statusKey: projection == null
          ? onWeb
                ? 'settings.privacy.directMessages.onWeb'
                : 'settings.privacy.directMessages.unavailable'
          : _failureText(
              availability == DirectMessagePrivacyAvailability.signedOut,
              projection.failure ?? snapshot?.failure,
            ),
      loadingKey: const Key('direct-message-privacy-loading'),
      savingKey: const Key('direct-message-privacy-saving'),
      onChanged: onChanged ?? (_) async => false,
      onRetry: availability == DirectMessagePrivacyAvailability.unavailable
          ? onRetry
          : null,
    );
  }
}

String _failureText(bool signedOut, DirectMessagePrivacyFailure? failure) {
  if (signedOut) return 'settings.privacy.directMessages.signedOut';
  if (failure == null) return '';
  return switch (failure) {
    DirectMessagePrivacyFailure.identityUnavailable =>
      'settings.privacy.directMessages.identityUnavailable',
    DirectMessagePrivacyFailure.outcomeUnknown =>
      'settings.privacy.directMessages.outcomeUnknown',
    DirectMessagePrivacyFailure.invalidResponse =>
      'settings.privacy.directMessages.invalidResponse',
    DirectMessagePrivacyFailure.writeFailed =>
      'settings.privacy.directMessages.writeFailed',
    _ => 'settings.privacy.directMessages.unavailable',
  };
}
