import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../app/localization/app_strings.dart';
import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_text_context_menu.dart';
import '../../design_system/tokens/starbridge_tokens.dart';

class AccountLoginBrowserFallback extends StatefulWidget {
  const AccountLoginBrowserFallback({
    required this.link,
    required this.signingIn,
    super.key,
  });
  final ValueListenable<String?> link;
  final bool signingIn;
  @override
  State<AccountLoginBrowserFallback> createState() =>
      _AccountLoginBrowserFallbackState();
}

class _AccountLoginBrowserFallbackState
    extends State<AccountLoginBrowserFallback> {
  bool _copied = false;
  Timer? _confirmation;

  @override
  void didUpdateWidget(AccountLoginBrowserFallback oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.signingIn || oldWidget.link != widget.link) {
      _confirmation?.cancel();
      _copied = false;
    }
  }

  @override
  void dispose() {
    _confirmation?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<String?>(
    valueListenable: widget.link,
    builder: (context, url, _) {
      if (!widget.signingIn || url == null) return const SizedBox.shrink();
      final strings = AppStrings.of(context);
      final tokens = context.tokens;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(height: tokens.space.md),
          Text(strings.text('account.login.browserFallback')),
          SizedBox(height: tokens.space.sm),
          SelectionArea(
            contextMenuBuilder: starBridgeSelectionContextMenu,
            child: Text(
              url,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              key: const Key('account-login-browser-link'),
            ),
          ),
          SizedBox(height: tokens.space.sm),
          Row(
            children: [
              StarBridgeActionButton(
                controlKey: const Key('account-login-copy-link'),
                onActivate: (_) async {
                  await Clipboard.setData(ClipboardData(text: url));
                  if (mounted && widget.signingIn && widget.link.value == url) {
                    _confirmation?.cancel();
                    setState(() => _copied = true);
                    _confirmation = Timer(const Duration(seconds: 2), () {
                      if (mounted) setState(() => _copied = false);
                    });
                  }
                },
                child: Text(strings.text('account.login.copyLink')),
              ),
              if (_copied) ...[
                SizedBox(width: tokens.space.sm),
                Text(strings.text('account.login.linkCopied')),
              ],
            ],
          ),
        ],
      );
    },
  );
}
