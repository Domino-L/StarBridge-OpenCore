import 'package:flutter_test/flutter_test.dart';
import 'package:starbridge_flutter/platform/window/menu_bridge_relay.dart';

void main() {
  test('event method allowlists enumerate all scoped writes and reject unknown methods', () {
    const methods = {
      'organizationActivities.createEvent',
      'organizationActivities.signupEvent',
      'organizationActivities.updateEvent',
      'organizationActivities.cancelEvent',
      'organizationActivities.deleteEvent',
    };
    expect(MenuBridgeRelay.fleetRequests, containsAll(methods));
    expect(MenuBridgeRelay.requests, containsAll(methods));
    expect(
      MenuBridgeRelay.requests,
      isNot(contains('organizationActivities.replaceEvents')),
    );
  });
}
