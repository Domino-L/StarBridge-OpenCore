import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';

import '../../design_system/components/starbridge_expandable_text.dart';

import '../../app/feature_registry.dart';
import '../../design_system/interaction/starbridge_segmented_control.dart';
import '../../design_system/surfaces/starbridge_surface.dart';
import '../../design_system/tokens/color_tokens.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../../platform/bridge/bridge_client_session.dart';
import '../../platform/window/native_viewport_visibility.dart';
import 'bridge_social_spaces.dart';
import 'lobby/bridge_room_lobby.dart';
import 'lobby/lobby_room_card.dart' show lobbyText;
import 'lobby/room_lobby_controller.dart';
import 'lobby/room_lobby_view.dart';
import 'lobby/space_room_dialog.dart';
import 'social_space_controls.dart';
import 'social_space_conversation.dart';
import 'social_space_dialogs.dart';
import 'social_spaces_controller.dart';

FeatureDescriptor createCoreSocialSpacesFeature(BridgeClientSession session) =>
    FeatureDescriptor(
      id: 'party-rooms',
      route: '/rooms',
      labelKey: 'spaces.navigation',
      descriptionKey: 'spaces.navigation.description',
      icon: StarBridgeIconSemantic.room,
      navigationRegion: NavigationRegion.primary,
      order: 30,
      buildDestination: (_) => SocialSpacesPage(session: session),
    );

class SocialSpacesPage extends StatefulWidget {
  const SocialSpacesPage({
    required this.session,
    this.controller,
    this.menuVisible,
    super.key,
  });

  final BridgeClientSession session;
  final SocialSpacesController? controller;
  final ValueListenable<bool>? menuVisible;

  @override
  State<SocialSpacesPage> createState() => _SocialSpacesPageState();
}

class _SocialSpacesPageState extends State<SocialSpacesPage>
    with WidgetsBindingObserver {
  late final _model =
      widget.controller ??
      SocialSpacesController(BridgeSocialSpaces(widget.session));
  // D434: the public lobby beside "my rooms" (Hong Kong Java).
  late final _lobby = RoomLobbyController(BridgeRoomLobby(widget.session));
  bool _showLobby = false;
  Timer? _refresh;
  bool _inViewport = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.menuVisible?.addListener(_updateVisibility);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _inViewport = NativeViewportScope.isActive(context);
    scheduleMicrotask(_updateVisibility);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _updateVisibility();
  }

  void _updateVisibility() {
    if (!mounted) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final active =
        _inViewport &&
        widget.menuVisible?.value != false &&
        (lifecycle == null ||
            lifecycle == AppLifecycleState.resumed ||
            lifecycle == AppLifecycleState.inactive);
    _model.setActive(active);
    _lobby.setActive(active && _showLobby && _lobby.available);
    if (active) {
      _refresh ??= Timer.periodic(const Duration(seconds: 15), (_) {
        if (_model.selected != null) {
          unawaited(_model.refreshHistory(quiet: true));
        }
      });
    } else {
      _refresh?.cancel();
      _refresh = null;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.menuVisible?.removeListener(_updateVisibility);
    _refresh?.cancel();
    if (widget.controller == null) {
      _model.dispose();
    } else {
      _model.setActive(false);
    }
    _lobby.dispose();
    super.dispose();
  }

  void _switchView(bool lobby) {
    if (_showLobby == lobby) return;
    setState(() => _showLobby = lobby);
    _updateVisibility();
  }

  void _openJoined(SocialSpace space) {
    _switchView(false);
    _model.showSpace(space);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_model, _lobby]),
    builder: (context, _) {
      final selected = _model.selected;
      final lobby = _showLobby && _lobby.available;
      return Padding(
        padding: EdgeInsets.all(context.tokens.space.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                // User 11-29: this page keeps party rooms only; ordinary
                // groups move into the chat window.
                if (_lobby.available)
                  StarBridgeSegmentedControl<bool>(
                    controlKey: const Key('social-spaces-view'),
                    segments: [
                      StarBridgeSegment(
                        value: false,
                        label: lobbyText(context, 'tab.mine'),
                      ),
                      StarBridgeSegment(
                        value: true,
                        label: lobbyText(context, 'tab.lobby'),
                      ),
                    ],
                    value: lobby,
                    onChanged: _switchView,
                  ),
                SpaceAction(
                  id: 'create',
                  primary: true,
                  // D435: the old create-room dialog over Core + the lobby.
                  action: _model.usable
                      ? () => showSpaceRoomDialog(context, _model)
                      : null,
                ),
                SpaceAction(
                  id: 'invitations',
                  action: _model.usable
                      ? () => showSpaceInvitations(context, _model)
                      : null,
                ),
                if (_model.kind == SocialSpaceKind.party)
                  SpaceAction(
                    id: 'apply',
                    action: _model.usable
                        ? () => showSpaceApplication(context, _model)
                        : null,
                  ),
                SpaceAction(
                  id: 'refresh',
                  action: _model.listing || !_model.usable
                      ? null
                      : () {
                          unawaited(_model.refreshList());
                          unawaited(_model.refreshHistory());
                          unawaited(_model.refreshMembers());
                        },
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (lobby)
              Expanded(
                child: RoomLobbyView(
                  lobby: _lobby,
                  spaces: _model,
                  onOpen: _openJoined,
                ),
              ),
            if (!lobby) ...[
              Text(spaceText(context, '${_model.kind.label}.hint')),
              if (_model.listError ?? _model.accessError case final error?) ...[
                const SizedBox(height: 6),
                SpaceNotice(error),
              ],
              const SizedBox(height: 12),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final list = _SpaceList(model: _model);
                    final detail = selected == null
                        ? StarBridgeSurface(
                            role: SurfaceRole.panel,
                            child: Center(
                              child: Text(spaceText(context, 'select')),
                            ),
                          )
                        : SpaceConversation(
                            key: ValueKey((_model.scope, selected.ref)),
                            model: _model,
                            space: selected,
                            showBack: constraints.maxWidth < 760,
                          );
                    if (constraints.maxWidth < 760) {
                      return selected == null ? list : detail;
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(width: 254, child: list),
                        const SizedBox(width: 12),
                        Expanded(child: detail),
                      ],
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      );
    },
  );
}

class _SpaceList extends StatelessWidget {
  const _SpaceList({required this.model});
  final SocialSpacesController model;

  @override
  Widget build(BuildContext context) {
    final spaces = model.spaces;
    return StarBridgeSurface(
      role: SurfaceRole.panel,
      child: Material(
        type: MaterialType.transparency,
        child: CustomScrollView(
          primary: false,
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  spaceText(context, '${model.kind.label}.list'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ),
            if (model.listing)
              const SliverToBoxAdapter(child: LinearProgressIndicator()),
            if (spaces == null || spaces.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Text(
                    spaceText(
                      context,
                      spaces == null
                          ? (model.listError == null ? 'loading' : 'noList')
                          : '${model.kind.label}.empty',
                    ),
                  ),
                ),
              )
            else
              SliverList.builder(
                itemCount: spaces.length,
                itemBuilder: (context, index) {
                  final space = spaces[index];
                  return ListTile(
                    key: ValueKey(('social-space-row', space.ref)),
                    title: Text(space.name),
                    subtitle: space.description.isEmpty
                        ? null
                        : StarBridgeExpandableText(
                            space.description,
                            collapsedLines: 2,
                          ),
                    selected: model.selected?.ref == space.ref,
                    onTap: () => model.showSpace(space),
                  );
                },
              ),
            if (model.next != null)
              SliverToBoxAdapter(
                child: SpaceAction(
                  id: 'more',
                  action: model.listing
                      ? null
                      : () => model.refreshList(more: true),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
