import 'package:flutter/material.dart';

import '../../design_system/interaction/starbridge_action_button.dart';
import '../../design_system/interaction/starbridge_checkbox_tile.dart';
import '../../design_system/interaction/starbridge_choice_chip.dart';
import '../../design_system/interaction/starbridge_dialog.dart';
import '../../design_system/interaction/starbridge_alert_dialog.dart';
import '../common/organization_member_controls.dart';
import 'community_sharing.dart';
import 'organization_privacy_default.dart';
import 'organization_privacy_widgets.dart';
import 'v2/settings_layout.dart';

/// UI accepts a membership list independently of the wire contract's 64 limit.
/// The real owner supplies the same scoped write delegate used by details.
class OrganizationPrivacyAllPage extends StatefulWidget {
  const OrganizationPrivacyAllPage({
    required this.targets,
    required this.defaults,
    required this.scopeFor,
    required this.onSetFields,
    required this.onOpen,
    this.enabled = true,
    this.onBack,
    super.key,
  });
  final List<CommunitySharingTarget> targets;
  final int defaults;
  final CommunitySharingScope Function(CommunitySharingTarget) scopeFor;
  final void Function(List<CommunitySharingTarget>, int) onSetFields;
  final ValueChanged<CommunitySharingTarget> onOpen;
  final bool enabled;
  final VoidCallback? onBack;
  @override
  State<OrganizationPrivacyAllPage> createState() => _AllState();
}

class _AllState extends State<OrganizationPrivacyAllPage> {
  final search = TextEditingController();
  final selected = <String>{};
  int page = 1, pageSize = 20, filter = 0;
  String query = '';
  String identity(CommunitySharingTarget t) =>
      '${t.code.toLowerCase()}\n${t.joinedAt}';
  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(OrganizationPrivacyAllPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    selected.retainAll(widget.targets.map(identity).toSet());
  }

  Future<void> batchDialog(List<CommunitySharingTarget> targets) async {
    var bits = widget.defaults;
    final result = await showStarBridgeDialog<int>(
      context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => StarBridgeAlertDialog(
          title: orgText(context, 'batch'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < 4; i++)
                StarBridgeCheckboxTile(
                  value: bits & orgFieldBits[i] != 0,
                  label: orgText(context, 'field.${orgFieldNames[i]}'),
                  onChanged: (value) => update(
                    () => bits = value
                        ? bits | orgFieldBits[i]
                        : bits & ~orgFieldBits[i],
                  ),
                ),
            ],
          ),
          actions: [
            StarBridgeDialogAction.close(label: orgText(context, 'cancel')),
            StarBridgeDialogAction(
              label: orgText(context, 'apply'),
              onActivate: (_) => Navigator.of(dialogContext).pop(bits),
            ),
          ],
        ),
      ),
    );
    if (result != null && mounted && widget.enabled) {
      widget.onSetFields(targets, result);
    }
  }

  @override
  Widget build(BuildContext context) {
    String t(String key, [int? count]) => orgText(context, key, count);
    final filtered = widget.targets.where((target) {
      final following = follows(widget.scopeFor(target), widget.defaults);
      return target.name.toLowerCase().contains(query.toLowerCase()) &&
          (filter == 0 || (filter == 1 ? following : !following));
    }).toList();
    final pages = (filtered.length / pageSize).ceil().clamp(1, 1000000);
    final currentPage = page.clamp(1, pages);
    final shown = filtered.skip((currentPage - 1) * pageSize).take(pageSize);
    final checked = widget.targets
        .where((t) => selected.contains(identity(t)))
        .toList();
    final pagination = OrganizationMemberPagination(
      page: currentPage,
      totalPages: pages,
      pageSize: pageSize,
      pageSizes: const [20, 50],
      showPrevious: currentPage > 1,
      onPrevious: currentPage > 1
          ? () => setState(() => page = currentPage - 1)
          : null,
      onNext: currentPage < pages
          ? () => setState(() => page = currentPage + 1)
          : null,
      onJump: (next) => setState(() => page = next),
      onPageSize: (next) => setState(() {
        pageSize = next;
        page = 1;
      }),
    );
    return SettingsPageLayout(
      title: t('allTitle', widget.targets.length),
      header: OrganizationPrivacyBack(label: t('back'), onBack: widget.onBack),
      description: t('allHint'),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OrganizationMemberToolbar(
              namespace: 'privacy-orgs',
              searchController: search,
              searchHint: t('searchHint'),
              searchButtonLabel: t('search'),
              onSearch: (value) => setState(() {
                query = value;
                page = 1;
              }),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (var i = 0; i < 3; i++)
                  StarBridgeChoiceChip(
                    controlKey: Key('privacy-orgs-filter-$i'),
                    label: t(['all', 'following', 'custom'][i]),
                    selected: filter == i,
                    onSelected: (_) => setState(() {
                      filter = i;
                      page = 1;
                    }),
                  ),
              ],
            ),
          ],
        ),
        if (checked.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(t('selected', checked.length)),
              StarBridgeActionButton(
                controlKey: const Key('privacy-orgs-batch-follow'),
                onActivate: !widget.enabled
                    ? null
                    : (_) => widget.onSetFields(checked, widget.defaults),
                child: Text(t('reset')),
              ),
              StarBridgeActionButton(
                onActivate: !widget.enabled
                    ? null
                    : (_) => batchDialog(checked),
                child: Text(t('batch')),
              ),
              StarBridgeActionButton(
                onActivate: (_) => setState(selected.clear),
                child: Text(t('clear')),
              ),
            ],
          ),
        SettingsGroup(
          rows: [
            for (final target in shown)
              Row(
                children: [
                  Padding(
                    padding: const EdgeInsetsDirectional.only(start: 16),
                    child: SizedBox(
                      width: 32,
                      child: StarBridgeCheckboxTile(
                        controlKey: Key('privacy-orgs-select-${target.code}'),
                        value: selected.contains(identity(target)),
                        label: target.name,
                        rowBuilder: (control) => control,
                        onChanged: (value) => setState(
                          () => value
                              ? selected.add(identity(target))
                              : selected.remove(identity(target)),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: OrganizationPrivacyRow(
                      target: target,
                      scope: widget.scopeFor(target),
                      defaults: widget.defaults,
                      onOpen: () => widget.onOpen(target),
                    ),
                  ),
                ],
              ),
          ],
        ),
        if (filtered.isEmpty) Text(t('empty')),
        OrganizationMemberPaginationBar(
          namespace: 'privacy-orgs',
          pagination: pagination,
        ),
      ],
    );
  }
}
