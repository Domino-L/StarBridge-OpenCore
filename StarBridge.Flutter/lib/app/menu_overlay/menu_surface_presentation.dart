import 'menu_friends_view.dart';
import 'menu_comms_view.dart';

import 'dart:convert';

import 'package:flutter/services.dart';

import '../../platform/window/menu_attention.dart';
import '../../platform/window/menu_live_presentation_feeds.dart';
import '../../platform/window/menu_interaction_presentation.dart';
import '../../platform/window/menu_notice.dart';
import '../runtime/frame_governor.dart';

final class MenuSurfacePresentation {
  final interaction = MenuInteractionReceiver();
  List<String>? contextValues;
  MenuAttention attention = const MenuAttention();
  MenuNotice? notice;
  int _contextRevision = -1;
  int _attentionRevision = -1;
  int _noticeRevision = -1, _servicesRevision = -1;

  void reset() {
    contextValues = null;
    _contextRevision = -1;
    attention = const MenuAttention();
    _attentionRevision = -1;
    _servicesRevision = -1;
    notice = null;
    _noticeRevision = -1;
  }

  void accept(
    MethodCall call, {
    required int opening,
    required bool wanted,
    required bool liveFriends,
    required void Function(void Function()) update,
    required void Function() preferencesFailed,
    void Function(String)? websiteRoot,
    void Function(Map)? services,
  }) {
    if (call.method == 'interactionPresentation' &&
        interaction.accept(call.arguments)) {
      performanceModePreference.value = interaction.value.performanceMode;
      update(() {});
    }
    if (call.method == 'noticeView' && call.arguments is Map) {
      final args = call.arguments as Map;
      if (wanted &&
          liveFriends &&
          args['opening'] == opening &&
          args['revision'] is int &&
          (args['revision'] as int) > _noticeRevision) {
        final next = MenuNotice.parse(args['payload']);
        if (next != null) {
          update(() {
            notice = next.title.isEmpty ? null : next;
            _noticeRevision = args['revision'] as int;
          });
        }
      }
    }
    if (call.method == 'attentionView' && call.arguments is Map) {
      final args = call.arguments as Map;
      if (wanted &&
          liveFriends &&
          args['opening'] == opening &&
          args['revision'] is int &&
          (args['revision'] as int) > _attentionRevision) {
        final next = MenuAttention.parse(args['payload']);
        if (next != null) {
          update(() {
            attention = next;
            _attentionRevision = args['revision'] as int;
          });
        }
      }
    }
    if ((call.method == 'preferencesState' || call.method == 'contextView') &&
        call.arguments is Map) {
      final args = call.arguments as Map;
      if (wanted && args['opening'] == opening && args['payload'] is String) {
        try {
          final data = jsonDecode(args['payload'] as String);
          if (call.method == 'preferencesState' &&
              data is Map &&
              data['serviceModes'] is Map &&
              args['revision'] is int &&
              (args['revision'] as int) > _servicesRevision) {
            _servicesRevision = args['revision'] as int;
            update(() => services?.call(data));
          }
          if (call.method == 'preferencesState' &&
              data is Map &&
              data['scmWebsiteRoot'] is String) {
            update(() => websiteRoot?.call(data['scmWebsiteRoot'] as String));
          }
          if (call.method == 'preferencesState' &&
              data is Map &&
              data['failed'] == true) {
            update(() => preferencesFailed());
          }
          if (call.method == 'contextView' &&
              args['revision'] is int &&
              (args['revision'] as int) > _contextRevision &&
              data is List &&
              data.length >= 5 &&
              (data.length == 5 ||
                  const {
                    'presence.online',
                    'presence.inGame',
                    'presence.invisible',
                    'presence.away',
                    'presence.offline',
                    'presence.unknown',
                  }.contains(data[5]))) {
            final row = MenuLivePresentationFeeds.contextRow(data);
            if (row == null) return;
            update(() {
              _contextRevision = args['revision'] as int;
              contextValues = row;
            });
          }
        } on Object {
          /* Invalid presentation is ignored. */
        }
      }
    }
  }

  void acceptSocial(
    MethodCall call, {
    required int opening,
    required bool wanted,
    required bool liveComms,
    required bool liveFriends,
    required void Function(void Function()) update,
    required void Function() acknowledgeFriends,
  }) {
    if (call.method == 'commsView') {
      final data = call.arguments;
      if (data is Map &&
          wanted &&
          liveComms &&
          data['opening'] == opening &&
          data['revision'] is int &&
          (data['revision'] as int) > _commsRevision) {
        update(() {
          _commsRevision = data['revision'] as int;
          commsDisconnected = false;
          comms = MenuCommsView.parse(data['payload']);
        });
      }
    }
    if (call.method == 'friendsView') {
      final data = call.arguments;
      if (data is Map &&
          wanted &&
          liveFriends &&
          data['opening'] == opening &&
          data['revision'] is int &&
          (data['revision'] as int) > _friendsRevision) {
        update(() {
          acknowledgeFriends();
          _friendsRevision = data['revision'] as int;
          friends = MenuFriendsView.parse(data['payload']);
        });
      }
    }
  }

  MenuFriendsView friends = const MenuFriendsView('idle');
  int _friendsRevision = -1;
  MenuCommsView comms = const MenuCommsView('idle');
  int _commsRevision = -1;
  bool commsDisconnected = false;

  void resetSocial() {
    _friendsRevision = -1;
    friends = const MenuFriendsView('idle');
    _commsRevision = -1;
    commsDisconnected = false;
    comms = const MenuCommsView('idle');
  }
}
