import '../../features/communities/communities_module.dart';
import 'menu_directory_logos.dart';
import 'menu_organization_shell.dart';

/// Chat-only comms channels after a lapsed reference (TODO 77 follow-up).
///
/// When the relay comes back, the open channel's old reference fails with
/// `refreshRequired`; the failed read clears the channel list and the next
/// read fetches the directory page again anyway. Without this, the channel
/// stayed on the old reference and failed on every read until the user picked
/// it again. This keeps the open channel's card across the failure and, in
/// that same directory read, moves the channel to the reference the directory
/// issued for the same organization. No extra request and no new pipe.
///
/// The scope does not change, so the composer's text in the menu panel stays.
final class MenuChannelRenewal {
  CommunityCard? _lapsed;

  /// Before a failed read clears [cards], remember the open channel's card.
  /// Only a lapsed reference (`refreshRequired`) counts: that failure closes
  /// the channel's chat, so no local delivery is left on the old controller.
  void remember(Object error, String? selected, List<CommunityCard> cards) {
    if (selected == null ||
        error is! CommunityFailure ||
        error.code != 'refreshRequired') {
      return;
    }
    _lapsed =
        cards.where((c) => c.targetRef == selected).firstOrNull ?? _lapsed;
  }

  void clear() => _lapsed = null;

  /// Reads the channel page: [page] gets it before its logos load, the logos
  /// go to [channelLogos]. Returns the open channel's new reference when this
  /// page issued one for the same organization, once.
  Future<String?> readChannels(
    MenuDirectoryLogos logos,
    String? selected,
    String? after,
    Future<String?> Function(CommunityCard) logo,
    Map<String, String?> channelLogos,
    void Function(CommunityDirectory) page,
    void Function() checkCurrent,
  ) async {
    final directory = await logos.readDirectory(
      view: 'mine',
      query: '',
      after: after,
    );
    checkCurrent();
    page(directory);
    final images = await Future.wait(directory.items.map(logo));
    checkCurrent();
    for (var i = 0; i < directory.items.length; i++) {
      channelLogos[directory.items[i].targetRef] = images[i];
    }
    return renewed(selected, directory.items);
  }

  /// The new reference for the remembered channel in [cards]; null when the
  /// user picked another channel, the reference is unchanged or the match is
  /// not unique.
  ///
  /// The remembered card stays until a unique new reference is applied or the
  /// user picks another channel: a page without a unique match (the
  /// organization briefly missing, or two cards for it) does not lose it.
  String? renewed(String? selected, List<CommunityCard> cards) {
    final lapsed = _lapsed;
    if (lapsed == null) return null;
    if (lapsed.targetRef != selected) return _lapsed = null;
    final matches = cards.where((c) => sameMenuOrganization(lapsed, c));
    if (matches.length != 1) return null;
    final next = matches.single.targetRef;
    if (next == lapsed.targetRef) return null;
    _lapsed = null;
    return next;
  }
}
