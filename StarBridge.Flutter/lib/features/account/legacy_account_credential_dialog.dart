import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/icons/icon_semantic.dart';
import '../../design_system/icons/starbridge_icon.dart';
import '../../design_system/surfaces/starbridge_surface.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import 'account_port.dart';
import 'account_view_components.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_icon_action.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_dialog_owner.dart';
import '../../design_system/interaction/starbridge_field_frame.dart';

import 'package:starbridge_interaction/starbridge_interaction.dart';

Future<LegacyAccountCredential?> showLegacyAccountCredentialDialog(
  BuildContext context, {
  bool forMigration = false,
  InteractionSource? source,
  bool Function()? isCurrent,
  bool Function()? canSubmit,
  Listenable? ownerChanges,
  ValueChanged<InteractionSource>? onSubmitSource,
}) {
  final current = isCurrent ?? () => context.mounted;
  return showStarBridgeDialog<LegacyAccountCredential>(
    context,
    source: source,
    builder: (_) {
      Widget editor() => _LegacyAccountCredentialDialog(
        forMigration: forMigration,
        isCurrent: current,
        canSubmit: canSubmit ?? current,
        onSubmitSource: onSubmitSource,
      );
      return StarBridgeDialogOwnerGuard(
        isCurrent: current,
        child: ownerChanges == null
            ? editor()
            : AnimatedBuilder(
                animation: ownerChanges,
                builder: (_, _) => editor(),
              ),
      );
    },
  );
}

class _LegacyAccountCredentialDialog extends StatefulWidget {
  const _LegacyAccountCredentialDialog({
    this.forMigration = false,
    required this.isCurrent,
    required this.canSubmit,
    this.onSubmitSource,
  });
  final bool forMigration;
  final bool Function() isCurrent;
  final bool Function() canSubmit;
  final ValueChanged<InteractionSource>? onSubmitSource;

  @override
  State<_LegacyAccountCredentialDialog> createState() =>
      _LegacyAccountCredentialDialogState();
}

class _LegacyAccountCredentialDialogState
    extends State<_LegacyAccountCredentialDialog> {
  final _formKey = GlobalKey<FormState>();
  final _accountNameController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _submitted = false, _invalid = false;

  @override
  void dispose() {
    _passwordController.clear();
    _passwordController.dispose();
    _accountNameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final tokens = context.tokens;
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: StarBridgeSurface(
          role: SurfaceRole.floating,
          child: Form(
            key: _formKey,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          strings.text(
                            widget.forMigration
                                ? 'migration.dialogTitle'
                                : 'account.compatibility.dialog.title',
                          ),
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                      ),
                      StarBridgeIconAction(
                        controlKey: const Key('account-legacy-dialog-close'),
                        label: strings.text(
                          'account.compatibility.dialog.close',
                        ),
                        onActivate: _close,
                        icon: const StarBridgeIcon(
                          StarBridgeIconSemantic.windowClose,
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: tokens.space.sm),
                  Text(
                    strings.text(
                      widget.forMigration
                          ? 'migration.dialogBody'
                          : 'account.compatibility.dialog.body',
                    ),
                    style: Theme.of(context).textTheme.bodyMedium
                        ?.copyWith(color: tokens.colors.textSecondary),
                  ),
                  SizedBox(height: tokens.space.lg),
                  StarBridgeFieldFrame(
                    error:
                        _invalid && _accountNameController.text.trim().isEmpty,
                    builder: (_, focus) => TextFormField(
                      key: const Key('account-legacy-name'),
                      controller: _accountNameController,
                      focusNode: focus,
                      autofocus: true,
                      textInputAction: TextInputAction.next,
                      decoration: InputDecoration(
                        labelText: strings.text(
                          'account.compatibility.dialog.accountName',
                        ),
                      ),
                      validator: (value) => value?.trim().isNotEmpty == true
                          ? null
                          : strings.text(
                              'account.compatibility.dialog.required',
                            ),
                      contextMenuBuilder: starBridgeTextContextMenu,
                    ),
                  ),
                  SizedBox(height: tokens.space.md),
                  StarBridgeFieldFrame(
                    error: _invalid && _passwordController.text.isEmpty,
                    builder: (_, focus) => TextFormField(
                      key: const Key('account-legacy-password'),
                      controller: _passwordController,
                      focusNode: focus,
                      obscureText: true,
                      enableSuggestions: false,
                      autocorrect: false,
                      textInputAction: TextInputAction.done,
                      onFieldSubmitted: (_) =>
                          _submit(InteractionSource.keyboard),
                      decoration: InputDecoration(
                        labelText: strings.text(
                          'account.compatibility.dialog.password',
                        ),
                      ),
                      validator: (value) => value?.isNotEmpty == true
                          ? null
                          : strings.text(
                              'account.compatibility.dialog.required',
                            ),
                      contextMenuBuilder: starBridgeTextContextMenu,
                    ),
                  ),
                  SizedBox(height: tokens.space.md),
                  AccountInlineNotice(
                    icon: StarBridgeIconSemantic.account,
                    textKey: widget.forMigration
                        ? 'migration.passwordNotice'
                        : 'account.compatibility.dialog.security',
                    color: tokens.colors.accent,
                    background: tokens.colors.accentSoft,
                  ),
                  SizedBox(height: tokens.space.lg),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      StarBridgeActionButton(
                        kind: StarBridgeActionKind.secondary,
                        controlKey: const Key('account-legacy-dialog-cancel'),
                        onActivate: _close,
                        child: Text(
                          strings.text('account.compatibility.dialog.cancel'),
                        ),
                      ),
                      SizedBox(width: tokens.space.sm),
                      StarBridgeActionButton(
                        kind: StarBridgeActionKind.primary,
                        controlKey: const Key('account-legacy-submit'),
                        onActivate: widget.canSubmit() ? _submit : null,
                        child: Text(
                          strings.text(
                            widget.forMigration
                                ? 'migration.verifyPreview'
                                : 'account.compatibility.dialog.submit',
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _close(InteractionSource source) {
    if (!mounted || _submitted || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _submitted = true;
    _passwordController.clear();
    dismissStarBridgeDialog<LegacyAccountCredential>(context, source: source);
  }

  void _submit(InteractionSource source) {
    if (!mounted ||
        _submitted ||
        !widget.isCurrent() ||
        !widget.canSubmit() ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    if (_formKey.currentState?.validate() != true) {
      setState(() => _invalid = true);
      return;
    }
    final credential = LegacyAccountCredential(
      accountName: _accountNameController.text.trim(),
      password: _passwordController.text,
    );
    _passwordController.clear();
    _submitted = true;
    widget.onSubmitSource?.call(source);
    dismissStarBridgeDialog(context, result: credential, source: source);
  }
}
