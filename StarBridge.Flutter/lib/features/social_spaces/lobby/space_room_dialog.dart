import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../common/dialog_fixed_feedback.dart';
import '../../../app/localization/app_strings.dart';
import '../../../design_system/interaction/starbridge_action_button.dart';
import '../../../design_system/interaction/starbridge_dialog.dart';
import '../../../design_system/interaction/starbridge_interaction_theme.dart';
import '../../../design_system/interaction/starbridge_select_form_field.dart';
import '../../../design_system/interaction/starbridge_switch.dart';
import '../../party_rooms/party_rooms_module.dart' show RoomTag;
import '../../party_rooms/room_action_dialogs.dart' show roomActionText;
import '../../party_rooms/room_selected_tags.dart';
import '../../party_rooms/room_tag_catalog.dart';
import '../../party_rooms/room_tag_picker.dart';
import '../bridge_social_spaces.dart';
import '../social_spaces_controller.dart';
import 'bridge_room_lobby.dart';
import 'lobby_room_card.dart' show lobbyText;
import 'space_room_dialog_feedback.dart';
import 'space_room_dialog_identity_fields.dart';

/// D434/D435 (user 11-29 "复刻目前的画面"): the old create-room dialog, field
/// for field and in the same order, over SCM Core and the Hong Kong lobby.
/// The room itself (name, goal, capacity, joining, auto-disband) is Core's;
/// public, who can join, voice, language, recruitment and tags are the lobby
/// listing. Fields with no 0.7.4 backend stay in place, greyed with a reason.
/// Save Core first and keep the listing draft available for retry.
Future<void> showSpaceRoomDialog(
  BuildContext context,
  SocialSpacesController model, {
  SocialSpace? existing,
  InteractionSource? source,
}) {
  final scope = model.scope;
  final generation = model.bridge.session.activeGeneration;
  return showStarBridgeDialog<void>(
    context,
    source: source,
    useRootNavigator: false,
    barrierDismissible: false,
    builder: (_) => _SpaceRoomDialog(
      model: model,
      existing: existing,
      scope: scope,
      generation: generation,
    ),
  );
}

class _SpaceRoomDialog extends StatefulWidget {
  const _SpaceRoomDialog({
    required this.model,
    required this.existing,
    required this.scope,
    required this.generation,
  });
  final SocialSpacesController model;
  final SocialSpace? existing;
  final int scope, generation;

  @override
  State<_SpaceRoomDialog> createState() => _SpaceRoomDialogState();
}

class _SpaceRoomDialogState extends State<_SpaceRoomDialog> {
  static const _hourChoices = [1, 2, 4, 6, 12, 24];
  static const _closedRecruitment = -1;
  static const _minuteChoices = [0, 30, 60, 120, 240];
  static const _voices = ['none', 'suggested', 'required'];

  final _form = GlobalKey<FormState>();
  late final _lobby = BridgeRoomLobby(widget.model.bridge.session);
  late final _title = TextEditingController(text: widget.existing?.name);
  late final _goal = TextEditingController(text: widget.existing?.description);
  final _tagsFocus = FocusNode(debugLabel: 'space-room-tags');
  InteractionSource _tagSource = InteractionSource.programmatic;
  final _tags = <String>{};
  Set<String> _originalTags = const {};
  RoomListing? _originalListing;
  late ({
    bool public,
    String admission,
    String eligibility,
    String voice,
    String language,
    int minutes,
  })
  _initialLobby;
  ({String key, RoomListing? listing})? _pendingListing;
  bool _confirmListing = false;
  late int _capacity = (widget.existing?.capacity ?? 6).clamp(2, 16);
  late final int _initialHours = _closest(_hourChoices, _remainingHours());
  late int _hours = _initialHours;
  int _minutes = 0;
  late String _admission = widget.existing?.joinMode == 'APPROVAL'
      ? 'approval'
      : 'direct';
  String _eligibility = 'everyone', _voice = 'suggested', _language = 'zh-CN';
  bool _public = true, _submitting = false;
  bool _scopeLost = false, _listingLoading = false, _listingFailed = false;
  String? _error;

  bool get _editing => widget.existing != null;
  bool get _lobbyOffered => _lobby.available;

  /// Lobby fields can be saved: offered, and (editing) the listing was read.
  bool get _lobbyWritable =>
      _lobbyOffered && !_listingLoading && !_listingFailed;
  bool get _inviteOnly => _eligibility == 'invite';
  bool get _publishes => _public && !_inviteOnly;
  bool get _fieldsEnabled =>
      !_submitting && !_scopeLost && _pendingListing == null;
  bool get _scopeMatches =>
      widget.model.scope == widget.scope &&
      widget.model.bridge.session.activeGeneration == widget.generation;
  bool get _tagsChanged => !setEquals(_tags, _originalTags);

  ({
    bool public,
    String admission,
    String eligibility,
    String voice,
    String language,
    int minutes,
  })
  get _lobbyFields => (
    public: _public,
    admission: _admission,
    eligibility: _eligibility,
    voice: _voice,
    language: _language,
    minutes: _minutes,
  );

  bool get _listingNeedsWrite =>
      _lobbyWritable &&
      (_publishes || _originalListing?.public == true) &&
      (!_editing || _lobbyFields != _initialLobby || _tagsChanged);
  List<RoomTag> get _options => RoomTagCatalog.exampleOptions;

  int _remainingHours() {
    final expires = widget.existing?.expiresAt;
    if (expires == null) return 6;
    return (expires.difference(DateTime.now()).inSeconds / 3600).ceil().clamp(
      1,
      24,
    );
  }

  static int _closest(List<int> options, int requested) => options.reduce(
    (a, b) => (a - requested).abs() <= (b - requested).abs() ? a : b,
  );

  @override
  void initState() {
    super.initState();
    widget.model.addListener(_observeScope);
    if (_editing || !_lobbyOffered) _public = false;
    _initialLobby = _lobbyFields;
    if (!_scopeMatches) {
      _scopeLost = true;
      _error = 'spaces.lobby.accountChanged';
    } else if (_editing && _lobbyOffered) {
      unawaited(_readListing());
    }
  }

  void _observeScope() {
    if (!mounted || _scopeLost || _scopeMatches) return;
    setState(() {
      _scopeLost = true;
      _submitting = false;
      _listingLoading = false;
      _error = 'spaces.lobby.accountChanged';
    });
  }

  bool _current() {
    _observeScope();
    return mounted && !_scopeLost && _scopeMatches;
  }

  Future<void> _readListing() async {
    if (!_current()) return;
    setState(() {
      _listingLoading = true;
      _listingFailed = false;
    });
    try {
      final listing = await _lobby.readListing(
        widget.existing!.ref.key,
        current: _current,
      );
      if (!_current()) return;
      setState(() {
        _originalListing = listing;
        _public = listing?.public ?? false;
        if (listing != null) _apply(listing);
        _initialLobby = _lobbyFields;
      });
    } on LobbyFailure {
      if (_current()) setState(() => _listingFailed = true);
    } finally {
      if (mounted && !_scopeLost) setState(() => _listingLoading = false);
    }
  }

  void _apply(RoomListing listing) {
    _admission = listing.admission;
    _eligibility = listing.eligibility;
    // 0.7.4 early listings said "optional" for the old "suggested voice".
    _voice = listing.voice == 'optional' ? 'suggested' : listing.voice;
    _language = listing.language;
    final known = {
      for (final tag in _options) RoomTagCatalog.normalize(tag.id),
    };
    _originalTags = [
      ...listing.gameplayTagIds,
      ...listing.contextTagIds,
    ].map(RoomTagCatalog.normalize).where(known.contains).toSet();
    _tags
      ..clear()
      ..addAll(_originalTags);
    final closes = listing.recruitmentClosesAt;
    final now = DateTime.now();
    _minutes = closes == null
        ? 0
        : !closes.isAfter(now)
        ? _closedRecruitment
        : _closest(
            _minuteChoices.skip(1).toList(),
            closes.difference(now).inMinutes,
          );
  }

  @override
  void dispose() {
    widget.model.removeListener(_observeScope);
    _title.dispose();
    _goal.dispose();
    _tagsFocus.dispose();
    super.dispose();
  }

  String? _validate() {
    if (_publishes &&
        _listingNeedsWrite &&
        (_originalListing?.public != true || _tagsChanged)) {
      final gameplay = _options.where(
        (tag) => tag.isGameplay && _tags.contains(tag.id),
      );
      final extra = _options.where(
        (tag) => !tag.isGameplay && _tags.contains(tag.id),
      );
      if (gameplay.isEmpty ||
          gameplay.length > 3 ||
          extra.length > 3 ||
          _tags.length > 5) {
        return 'tagsRequired';
      }
    }
    if (_publishes &&
        _listingNeedsWrite &&
        _minutes != _initialLobby.minutes &&
        _minutes > _hours * 60) {
      return 'durationInvalid';
    }
    return null;
  }

  List<String> _listingTags(List<String> original, {required bool gameplay}) =>
      [
        for (final id in original)
          if (!_originalTags.contains(RoomTagCatalog.normalize(id)) ||
              _tags.contains(RoomTagCatalog.normalize(id)))
            id,
        for (final tag in _options)
          if (tag.isGameplay == gameplay &&
              _tags.contains(tag.id) &&
              !_originalTags.contains(tag.id))
            tag.id,
      ];

  DateTime? _recruitmentClosesAt(DateTime? expires) {
    if (_editing && _minutes == _initialLobby.minutes) {
      return _originalListing?.recruitmentClosesAt;
    }
    if (_minutes <= 0) return null;
    final closes = DateTime.now().toUtc().add(Duration(minutes: _minutes));
    return expires != null && closes.isAfter(expires) ? expires : closes;
  }

  RoomListing _listing(DateTime? expires) => RoomListing(
    public: true,
    admission: _admission,
    eligibility: _eligibility,
    gameplayTagIds: _listingTags(
      _originalListing?.gameplayTagIds ?? [],
      gameplay: true,
    ),
    contextTagIds: _listingTags(
      _originalListing?.contextTagIds ?? [],
      gameplay: false,
    ),
    tagCatalogVersion: _originalListing?.tagCatalogVersion ?? 1,
    language: _language,
    voice: _voice,
    recruitmentClosesAt: _recruitmentClosesAt(expires),
  );

  Future<void> _submit(InteractionSource source) async {
    if (!_current() || !_fieldsEnabled || !_form.currentState!.validate()) {
      return;
    }
    final invalid = _validate();
    if (invalid != null) {
      setState(() => _error = 'rooms.action.$invalid');
      return;
    }
    final model = widget.model;
    final needsListing = _listingNeedsWrite;
    setState(() {
      _submitting = true;
      _error = null;
    });
    final existing = widget.existing;
    final SocialSpace room;
    try {
      room = await model.bridge.write(
        existing == null ? 'create' : 'update',
        (body) => SocialSpace.fromJson(body as Map),
        kind: SocialSpaceKind.party,
        ref: existing?.ref,
        current: _current,
        fields: {
          'name': _title.text.trim(),
          'description': _goal.text.trim(),
          'capacity': _capacity,
          // The Host requires joinMode on updates, even when A2 cannot be read.
          'joinMode': _listingFailed
              ? existing!.joinMode
              : !_inviteOnly && _admission == 'approval'
              ? 'APPROVAL'
              : 'INVITE_ONLY',
          // As the old dialog says: saving restarts auto-disband from now.
          'ttlHours': _hours,
        },
      );
    } on Object catch (failure) {
      if (_current()) {
        setState(() {
          _submitting = false;
          final reason = socialSpaceError(
            failure,
            write: true,
            admission: existing == null ? RoomAdmission.create : null,
          );
          _error = 'spaces.error.$reason';
        });
      }
      return;
    }
    if (!mounted || !_current()) return;
    if (existing == null) {
      model.showSpace(room);
      unawaited(model.refreshList());
    } else {
      model.updateSpace(room);
    }
    if (!_current()) return;
    if (!needsListing) {
      dismissStarBridgeDialog(context, source: source);
      return;
    }

    _pendingListing = (
      key: room.ref.key,
      listing: _publishes ? _listing(room.expiresAt) : null,
    );
    await _publish(source);
  }

  Future<void> _retryPublish(InteractionSource source) async {
    if (!_current() || _submitting) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    await _publish(source);
  }

  bool _sameListing(RoomListing? actual, RoomListing? expected) {
    if (expected == null) return actual == null || !actual.public;
    if (actual == null) return false;
    return actual.public == expected.public &&
        actual.admission == expected.admission &&
        actual.eligibility == expected.eligibility &&
        actual.language == expected.language &&
        actual.voice == expected.voice &&
        actual.recruitmentClosesAt == expected.recruitmentClosesAt &&
        actual.tagCatalogVersion == expected.tagCatalogVersion &&
        setEquals(
          actual.gameplayTagIds.toSet(),
          expected.gameplayTagIds.toSet(),
        ) &&
        setEquals(actual.contextTagIds.toSet(), expected.contextTagIds.toSet());
  }

  Future<void> _publish(InteractionSource source) async {
    if (!_current()) return;
    final pending = _pendingListing!;
    final listing = pending.listing;
    try {
      if (_confirmListing) {
        final actual = await _lobby.readListing(pending.key, current: _current);
        if (!mounted || !_current()) return;
        _confirmListing = false;
        if (_sameListing(actual, listing)) {
          dismissStarBridgeDialog(context, source: source);
          return;
        }
      }
      if (listing == null) {
        await _lobby.deleteListing(pending.key, current: _current);
      } else {
        await _lobby.putListing(pending.key, listing, current: _current);
      }
    } on LobbyFailure catch (failure) {
      if (!_current()) return;
      setState(() {
        _submitting = false;
        _confirmListing |= failure.code == 'outcome_unknown';
        final reason = switch (failure.code) {
          _ when _confirmListing => 'listing.unknown',
          'listing_limit' => 'error.listing_limit',
          'rate_limited' => 'error.rate_limited',
          // R2 P1-1: say whether it is the owner, the authorization or the data.
          'not_owner' => 'error.not_owner',
          'insufficient_scope' => 'error.insufficient_scope',
          'invalid_request' => 'error.invalid_request',
          _ when listing == null => 'listing.removeFailed',
          _ => 'listing.failed',
        };
        _error = 'spaces.lobby.$reason';
      });
      return;
    }
    if (mounted && _current()) dismissStarBridgeDialog(context, source: source);
  }

  @override
  Widget build(BuildContext context) {
    String t(String key) => roomActionText(context, key);
    String field(String key) => AppStrings.of(context).text('rooms.$key');
    final lobbyReason = !_lobbyOffered
        ? lobbyText(context, 'listing.offline')
        : _listingFailed
        ? lobbyText(context, 'listing.readFailed')
        : null;
    final lobbyEnabled = _fieldsEnabled && _lobbyWritable;
    final listingEnabled = lobbyEnabled && !_inviteOnly;
    final listingReason =
        lobbyReason ??
        (_inviteOnly ? lobbyText(context, 'inviteHidden') : null);
    String greyed(String label, String reason) => '$label · $reason';
    Widget choice<T>(
      String label,
      T value,
      List<(T, String, bool)> items,
      void Function(T) update, {
      bool enabled = true,
      String? reason,
    }) => StarBridgeSelectFormField<T>(
      identity: 'space-room-$label',
      controlKey: Key('space-room-$label'),
      initialValue: value,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: reason == null ? field(label) : greyed(field(label), reason),
      ),
      items: [
        for (final (item, text, on) in items)
          DropdownMenuItem(value: item, enabled: on, child: Text(text)),
      ],
      onChanged: !_fieldsEnabled || !enabled
          ? null
          : (next) {
              if (next != null) setState(() => update(next));
            },
    );
    final unsupported = lobbyText(context, 'unsupported');
    return PopScope(
      canPop: !_submitting,
      child: AlertDialog(
        title: Text(t(_editing ? 'edit' : 'create')),
        content: SizedBox(
          width: 560,
          child: DialogFormWithFeedback(
            form: Form(
              key: _form,
              child: AbsorbPointer(
                absorbing: !_fieldsEnabled,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_listingLoading) const LinearProgressIndicator(),
                    SpaceRoomDialogIdentityFields(
                      enabled: _fieldsEnabled,
                      titleController: _title,
                      goalController: _goal,
                      titleLabel: t('title'),
                      titleError: t('titleInvalid'),
                      goalLabel: t('goal'),
                      capacityLabel: t('capacity'),
                      capacity: _capacity,
                      onCapacitySet: (n) => setState(() => _capacity = n),
                    ),
                    choice(
                      'admission',
                      _inviteOnly ? 'invite' : _admission,
                      [
                        for (final v in ['direct', 'approval'])
                          (v, field('admission.$v'), true),
                        if (_inviteOnly)
                          ('invite', field('eligibility.invite'), false),
                      ],
                      (v) => _admission = v,
                      enabled:
                          !_listingLoading && !_listingFailed && !_inviteOnly,
                      reason: _listingFailed || _inviteOnly
                          ? listingReason
                          : null,
                    ),
                    const SizedBox(height: 12),
                    choice(
                      'eligibility',
                      _eligibility,
                      [
                        ('everyone', field('eligibility.everyone'), true),
                        ('friends', field('eligibility.friends'), true),
                        (
                          'fleet',
                          greyed(field('eligibility.fleet'), unsupported),
                          false,
                        ),
                        ('invite', field('eligibility.invite'), true),
                      ],
                      (v) => _eligibility = v,
                      enabled: lobbyEnabled,
                      reason: lobbyReason,
                    ),
                    const SizedBox(height: 12),
                    choice(
                      'voice',
                      _voices.contains(_voice) ? _voice : 'suggested',
                      [
                        for (final v in _voices)
                          (
                            v,
                            field(
                              'voice.${v == 'suggested' ? 'recommended' : v}',
                            ),
                            true,
                          ),
                      ],
                      (v) => _voice = v,
                      enabled: listingEnabled,
                      reason: listingReason,
                    ),
                    const SizedBox(height: 12),
                    choice(
                      'language',
                      _language,
                      [
                        ('zh-CN', field('language.zh'), true),
                        ('en', field('language.en'), true),
                        ('zh-en', field('language.bilingual'), true),
                        ('any', lobbyText(context, 'language.any'), true),
                      ],
                      (v) => _language = v,
                      enabled: listingEnabled,
                      reason: listingReason,
                    ),
                    StarBridgeSwitch.tile(
                      key: const Key('space-room-public'),
                      preserveNativeTile: true,
                      label: listingReason == null
                          ? field('public')
                          : greyed(field('public'), listingReason),
                      value: _publishes && _lobbyWritable,
                      onChanged: listingEnabled
                          ? (v) => setState(() => _public = v)
                          : null,
                    ),
                    StarBridgeSwitch.tile(
                      key: const Key('space-room-password'),
                      preserveNativeTile: true,
                      label: greyed(
                        t('passwordEnabled'),
                        lobbyText(context, 'passwordUnsupported'),
                      ),
                      value: false,
                    ),
                    if (_editing) Text(t('resetDurationHint')),
                    const SizedBox(height: 12),
                    StarBridgeSelectFormField<int>(
                      identity: 'space-room-disband',
                      controlKey: const Key('space-room-disband'),
                      initialValue: _hours,
                      decoration: InputDecoration(labelText: t('disband')),
                      items: [
                        for (final n in _hourChoices)
                          DropdownMenuItem(
                            value: n,
                            child: Text('$n ${t('hours')}'),
                          ),
                      ],
                      onChanged: !_fieldsEnabled
                          ? null
                          : (n) => setState(() => _hours = n!),
                    ),
                    const SizedBox(height: 12),
                    StarBridgeSelectFormField<int>(
                      identity: 'space-room-recruitment',
                      controlKey: const Key('space-room-recruitment'),
                      initialValue: _minutes,
                      decoration: InputDecoration(
                        labelText: listingReason == null
                            ? t('recruitmentDuration')
                            : greyed(t('recruitmentDuration'), listingReason),
                      ),
                      items: [
                        if (_initialLobby.minutes == _closedRecruitment)
                          DropdownMenuItem(
                            value: _closedRecruitment,
                            enabled: false,
                            child: Text(
                              lobbyText(context, 'recruitment.closed'),
                            ),
                          ),
                        for (final n in _minuteChoices)
                          DropdownMenuItem(
                            value: n,
                            child: Text(
                              n == 0 ? t('unlimited') : '$n ${t('minutes')}',
                            ),
                          ),
                      ],
                      onChanged: !listingEnabled
                          ? null
                          : (n) => setState(() => _minutes = n!),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            listingReason == null
                                ? t('tagsRequired')
                                : greyed(t('tagsRequired'), listingReason),
                          ),
                        ),
                        StarBridgeActionButton(
                          controlKey: const Key('space-room-tags'),
                          focusNode: _tagsFocus,
                          onActivate: !listingEnabled
                              ? null
                              : (source) async {
                                  var confirmed = source;
                                  final result = await showRoomTagPicker(
                                    context,
                                    options: _options,
                                    selected: _tags,
                                    source: source,
                                    onConfirmed: (source) => confirmed = source,
                                  );
                                  if (!_current() || result == null) {
                                    return;
                                  }
                                  setState(() {
                                    _tagSource = confirmed;
                                    _tags
                                      ..clear()
                                      ..addAll(result);
                                  });
                                },
                          child: Text(tagCopy(context, 'choose')),
                        ),
                      ],
                    ),
                    RoomSelectedTags(
                      tags: _options.where((tag) => _tags.contains(tag.id)),
                      changeSource: _tagSource,
                      removable: listingEnabled,
                      fallbackFocus: _tagsFocus,
                      onRemove: (id, source) => setState(() {
                        _tagSource = source;
                        _tags.remove(id);
                      }),
                    ),
                    if (lobbyReason != null && _editing && _listingFailed)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: StarBridgeActionButton(
                          controlKey: const Key('space-room-listing-retry'),
                          onActivate: !_fieldsEnabled || _listingLoading
                              ? null
                              : (_) => unawaited(_readListing()),
                          child: Text(lobbyText(context, 'retry')),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            feedback: _error == null
                ? null
                : SpaceRoomDialogFeedback(AppStrings.of(context).text(_error!)),
          ),
        ),
        actions: [
          StarBridgeActionButton(
            kind: StarBridgeActionKind.secondary,
            controlKey: const Key('space-room-cancel'),
            onActivate: _submitting
                ? null
                : (source) => dismissStarBridgeDialog(context, source: source),
            child: Text(t('cancel')),
          ),
          StarBridgeActionButton(
            kind: StarBridgeActionKind.primary,
            controlKey: const Key('space-room-submit'),
            onActivate:
                _submitting ||
                    _scopeLost ||
                    _listingLoading ||
                    !widget.model.usable
                ? null
                : _pendingListing == null
                ? _submit
                : _retryPublish,
            child: Text(
              _submitting
                  ? t('working')
                  : _pendingListing != null
                  ? lobbyText(
                      context,
                      _pendingListing!.listing == null
                          ? 'listing.retryRemove'
                          : 'listing.retryPublish',
                    )
                  : t(_editing ? 'save' : 'create'),
            ),
          ),
        ],
      ),
    );
  }
}
