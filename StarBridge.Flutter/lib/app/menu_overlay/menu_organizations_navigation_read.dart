import '../../features/communities/communities_module.dart';
import 'menu_directory_logos.dart';
import 'menu_feature_session.dart';
import 'menu_organization_chat_session.dart';
import 'menu_organization_images.dart';
import 'menu_organization_previews.dart';
import 'menu_organization_shell.dart';
import 'menu_overlay_text.dart';

Future<void> readMenuOrganizationNavigation({
  required MenuFeatureSession session,
  required int epoch,
  required MenuOrganizationShell shell,
  required MenuDirectoryLogos directoryLogos,
  required Map<String, String?> channelLogos,
  required List<CommunityCard> Function() channelCards,
  required MenuOrganizationChatSession Function() chatData,
  required MenuOrganizationPreviews? Function() previews,
  required String? Function() selected,
  required void Function(String?) select,
  required void Function() clearSelection,
  required void Function(List<CommunityCard>) replaceCards,
  required void Function(String, bool) switchOrganization,
  required void Function(List<Map<String, Object?>>, List<CommunityCard>)
  storeNavigation,
}) async {
  void requireCurrent() {
    if (!session.current(epoch)) throw StateError('retired');
  }

  final imageEpoch = directoryLogos.imageEpoch;
  final cards = await shell.readCards(
    (cursor) =>
        directoryLogos.readDirectory(view: 'mine', query: '', after: cursor),
    requireCurrent,
  );
  for (final previous in channelCards()) {
    final matches = cards.where((c) => sameMenuOrganization(previous, c));
    if (matches.length != 1 ||
        currentMenuOrganization(channelCards(), previous) == null) {
      continue;
    }
    final renewed = matches.single;
    if (previous.targetRef == renewed.targetRef) continue;
    previews()?.rebind(previous.targetRef, renewed.targetRef);
    final chat = chatData();
    chat.rebind(previous.targetRef, renewed.targetRef);
    if (selected() != previous.targetRef) continue;
    shell.rebind(previous.targetRef, renewed);
    chat.portraits.rebind(previous.targetRef, renewed.targetRef);
    chat.clearProfiles();
    select(renewed.targetRef);
  }
  final chat = chatData();
  for (final target in chat.targets.toList()) {
    if (!cards.any((c) => c.targetRef == target)) {
      chat.remove(target);
      chat.views.remove(target);
      chat.portraits.remove(target);
    }
  }
  final target = selected();
  if (target != null && !cards.any((c) => c.targetRef == target)) {
    chat.remove(target);
    chat.active = null;
    clearSelection();
  }
  if (selected() == null) select(cards.firstOrNull?.targetRef);
  replaceCards(cards);
  directoryLogos.retain(cards);
  channelLogos.removeWhere((key, _) => !cards.any((c) => c.targetRef == key));
  final navigation = <Map<String, Object?>>[];
  for (final source in cards) {
    // First paint uses authorized metadata; previews never hold it hostage.
    final logo = await directoryLogos.read(source);
    final card = source.withoutDownloadedLogo();
    requireCurrent();
    channelLogos[card.targetRef] = logo;
    final action = session.button(
      MenuOverlayText('menu.overlay.organizations.switch'),
      (_) async {
        final active = currentMenuOrganization(channelCards(), card);
        if (active == null || selected() == active.targetRef) return;
        final unread = previews()?.value(active.targetRef)['unread'] as int?;
        switchOrganization(active.targetRef, (unread ?? 0) > 0);
      },
      role: 'switchOrganization',
    );
    navigation.add(<String, Object?>{
      'name': card.name,
      ...?previews()?.value(card.targetRef),
      'avatar': channelLogos[card.targetRef] ?? logo,
      'selected': card.targetRef == selected(),
      'key': action['key'],
    });
  }
  requireCurrent();
  storeNavigation(
    directoryLogos.imagesCurrent(imageEpoch)
        ? navigation
        : MenuOrganizationImages.navigation(navigation),
    cards,
  );
}
