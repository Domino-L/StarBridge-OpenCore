import 'menu_resolved_copy_test_support.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_channel_renewal.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_feature_view.dart';
import 'package:starbridge_flutter/app/menu_overlay/menu_organizations_session.dart';
import 'package:starbridge_flutter/features/communities/communities_module.dart';
import 'package:starbridge_flutter/features/communities/community_chat_port.dart';

import 'menu_organization_renewal_test.dart' show RenewingPort;

/// After the relay restarts, the old reference fails with `refreshRequired`
/// while the directory already hands out a new one for the same organization.
final class LapsingPort extends RenewingPort {
  final chatReads = <String>[];
  @override
  Future<CommunityChatPage> readChat(
    String targetRef, {
    int after = 0,
    int before = 0,
  }) async {
    chatReads.add(targetRef);
    if (targetRef != card.targetRef) {
      throw const CommunityFailure('refreshRequired');
    }
    return super.readChat(targetRef, after: after, before: before);
  }
}

/// TODO 77 follow-up: the chat-only comms channel in the overlay.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final lapsed = 'a' * 32, renewed = 'e' * 32;

  Future<MenuOrganizationsSession> openChannel(LapsingPort port) async {
    final session = MenuOrganizationsSession(port, (_) {}, chatOnly: true);
    session.show(true);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final directory = MenuFeatureView.parse(
      resolvedMenuCopy(session.currentView),
    );
    session.act(directory.rows.first.buttons.single.key, '');
    await Future<void>.delayed(const Duration(milliseconds: 150));
    final view = MenuFeatureView.parse(resolvedMenuCopy(session.currentView));
    expect(view.state, 'ready');
    expect(view.chat, isNotNull);
    expect(port.chatReads.last, lapsed);
    return session;
  }

  test('a lapsed reference moves to the renewed one in the directory read that '
      'follows, once, and the channel reads again', () async {
    final port = LapsingPort();
    final session = await openChannel(port);
    addTearDown(session.dispose);
    final scope = session.currentView['scope'];
    final directoryReads = port.directoryReads;
    port.renewal++;
    port.chatReads.clear();
    for (var i = 0; i < 4; i++) {
      await session.refresh(silent: true);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    // Before this fix every read went to the lapsed reference again.
    expect(
      port.chatReads.where((r) => r == lapsed),
      hasLength(1),
      reason: 'only the read that discovered the lapse used the old one',
    );
    expect(port.chatReads.last, renewed);
    final view = MenuFeatureView.parse(resolvedMenuCopy(session.currentView));
    expect(view.state, 'ready');
    expect(view.chat, isNotNull);
    // No extra request: the directory is read once, as the failed read
    // already required; the scope stays, so the panel keeps its draft.
    expect(port.directoryReads - directoryReads, 1);
    expect(session.currentView['scope'], scope);
  });

  test(
    'a first directory page without a unique match does not lose the '
    'channel: the old reference fails again, then the next page renews it',
    () async {
      final port = LapsingPort();
      final session = await openChannel(port);
      addTearDown(session.dispose);
      final scope = session.currentView['scope'];
      port.renewal++;
      port.organization = null; // the organization is briefly unmatched
      port.chatReads.clear();
      for (var i = 0; i < 2; i++) {
        await session.refresh(silent: true);
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(port.chatReads, everyElement(lapsed));
      port.organization = 'f' * 32;
      for (var i = 0; i < 3; i++) {
        await session.refresh(silent: true);
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(port.chatReads.last, renewed);
      final view = MenuFeatureView.parse(resolvedMenuCopy(session.currentView));
      expect(view.state, 'ready');
      expect(view.chat, isNotNull);
      expect(session.currentView['scope'], scope);
    },
  );

  test('renewal follows only a lapsed reference of the remembered channel, '
      'once', () {
    const lapse = CommunityFailure('refreshRequired');
    CommunityCard card(String target, [String? org = 'org']) => CommunityCard(
      targetRef: target,
      organizationRef: org,
      relationship: 'member',
      name: 'Org',
    );
    MenuChannelRenewal remembered([List<CommunityCard>? cards]) =>
        MenuChannelRenewal()..remember(lapse, 'a', cards ?? [card('a')]);

    final once = remembered();
    expect(once.renewed('a', [card('e')]), 'e');
    expect(once.renewed('a', [card('e')]), isNull, reason: 'once');

    final switched = remembered();
    expect(
      switched.renewed('b', [card('e')]),
      isNull,
      reason: 'the user picked another channel',
    );
    expect(switched.renewed('a', [card('e')]), isNull, reason: 'forgotten');

    expect(remembered().renewed('a', [card('a')]), isNull, reason: 'unchanged');
    expect(
      remembered([card('a', null)]).renewed('a', [card('e', null)]),
      isNull,
      reason: 'no organization to match',
    );

    // R1 P1: a page without a unique match keeps the card for a later page.
    final waiting = remembered();
    expect(waiting.renewed('a', [card('e'), card('f')]), isNull);
    expect(waiting.renewed('a', const []), isNull);
    waiting.remember(lapse, 'a', [card('x', 'other')]);
    expect(waiting.renewed('a', [card('e')]), 'e');

    // R1 P2: other read failures (not a lapsed reference) never renew.
    final other = MenuChannelRenewal()
      ..remember(const CommunityFailure('dataInvalid'), 'a', [card('a')])
      ..remember(StateError('restricted'), 'a', [card('a')]);
    expect(other.renewed('a', [card('e')]), isNull);
  });
}
