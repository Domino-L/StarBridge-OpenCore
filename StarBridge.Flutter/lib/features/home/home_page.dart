import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;

import '../../app/localization/app_strings.dart';
import '../../app/appearance/holiday_boundary_clock.dart';
import '../../app/presence/manual_presence.dart';
import '../../app/presence/manual_presence_widgets.dart';
import '../../app/shell/chrome/presence_label.dart';
import '../../app/shell/chrome/shell_chrome_port.dart';
import '../../app/shell/chrome/shell_chrome_projection.dart';
import '../../design_system/appearance/appearance_scope.dart';
import '../../design_system/styles/home_scene_palette.dart';
import '../../design_system/tokens/starbridge_tokens.dart';
import '../party_rooms/party_rooms_module.dart';
import '../tools/mission_records_controller.dart';
import '../../platform/window/native_viewport_visibility.dart';
import 'home_live_data.dart';
import 'home_live_session.dart';
import 'home_news.dart';
import 'home_official_status.dart';
import 'home_today_shelf.dart';
import 'home_scroll_cues.dart';
import 'home_shelf_data.dart';
import 'home_shelf_preferences.dart';
import 'home_shelves.dart';
import 'home_tools_shelf.dart';
import 'home_personal_shelf.dart';
import 'home_social_shelf.dart';
import 'home_trade_shelf.dart';
import 'home_scene_video.dart';
import 'home_scene.dart';
import '../../shared/diagnostics/loading_content_probe.dart';
import '../../shared/diagnostics/loading_metrics.dart';

class HomePage extends StatefulWidget {
  const HomePage({
    required this.chrome,
    required this.rooms,
    this.scene,
    this.backdrop,
    this.now,
    this.presence,
    this.additionalShelves = const [],
    this.shelfContributions,
    this.shelfStore,
    this.shelfOwner,
    this.gameInForeground,
    this.liveData,
    this.dailySign,
    this.coreSpaces = false,
    this.notice,
    super.key,
  });

  final ShellChromePort chrome;
  final PartyRoomsModule rooms;
  final Widget? scene;
  final HomeScene? backdrop;
  final DateTime? now;
  final ManualPresenceController? presence;
  final List<HomeShelfData> additionalShelves;
  final ValueListenable<List<HomeShelfData>>? shelfContributions;
  final HomeShelfStore? shelfStore;
  final String? shelfOwner;
  final ValueListenable<bool>? gameInForeground;
  final HomeLiveData? liveData;
  final ValueListenable<HomeDailySign?>? dailySign;
  final bool coreSpaces;
  final Widget? notice;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  final _scroll = ScrollController(keepScrollOffset: false);
  final _metrics = ValueNotifier<ScrollMetrics?>(null);
  AppLifecycleState? _lifecycle;

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    _lifecycle = binding.lifecycleState;
    binding.addObserver(this);
    _scroll.addListener(_recordScroll);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    setState(() => _lifecycle = state);
  }

  void _recordScroll() {
    if (_scroll.offset > 0) homeScrolledThisRun.value = true;
    if (_scroll.position.haveDimensions) {
      _metrics.value = _scroll.position.copyWith();
    }
  }

  String? _owner(ShellChromeProjection chrome) {
    if (widget.shelfOwner case final owner?) return owner;
    // The existing Host presence projection carries (generation, environment,
    // authority, subject). The stable part scopes preferences across launches.
    final scope = widget.presence?.snapshot.scope;
    if (scope case (
      int _,
      String environment,
      String authority,
      String subject,
    )) {
      return jsonEncode([environment, authority, subject]);
    }
    return chrome.accountSignedIn || chrome.accountIdentityUnconfirmed
        ? null
        : 'local';
  }

  void _openShelves(double heroHeight, bool still) {
    final target = heroHeight.clamp(0.0, _scroll.position.maxScrollExtent);
    if (still) {
      _scroll.jumpTo(target);
    } else {
      unawaited(
        _scroll.animateTo(
          target,
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scroll.dispose();
    _metrics.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        widget.chrome.projection,
        widget.presence,
        widget.gameInForeground,
        widget.shelfContributions,
      ]),
      builder: (context, _) {
        final chrome = widget.chrome.projection.value;
        final backdrop = widget.backdrop ?? HomeScenes.forLaunch;
        final now = widget.now;
        // The desktop window loses focus when the game takes the foreground.
        final inactive = switch (_lifecycle) {
          AppLifecycleState.inactive ||
          AppLifecycleState.hidden ||
          AppLifecycleState.paused => true,
          _ => false,
        };
        final gameInForeground = widget.gameInForeground?.value == true;
        final still =
            gameInForeground ||
            inactive ||
            MediaQuery.disableAnimationsOf(context) ||
            context.tokens.motion.surfaceEnter == Duration.zero;
        // Shown: this page is on screen. Active: shown and in the foreground.
        final shown =
            NativeViewportScope.isActive(context) &&
            TickerMode.valuesOf(context).enabled &&
            ModalRoute.isCurrentOf(context) != false;
        final active =
            shown &&
            !inactive &&
            _lifecycle != AppLifecycleState.detached &&
            !gameInForeground;
        return LayoutBuilder(
          builder: (context, constraints) {
            final heroHeight = constraints.hasBoundedHeight
                ? constraints.maxHeight
                : MediaQuery.sizeOf(context).height;
            final width = constraints.maxWidth;
            final compact = width < 1300;
            final inset = width < 1000 ? 28.0 : (compact ? 48.0 : 70.0);
            final data = widget.liveData;
            Widget workspace([
              ValueListenable<int>? ticks,
              MissionRecordsController? records,
              VoidCallback? retryHangar,
              ValueListenable<bool>? live,
              HomeStatusController? status,
              HomeNewsController? news,
            ]) => Stack(
              fit: StackFit.expand,
              children: [
                NotificationListener<ScrollMetricsNotification>(
                  onNotification: (notice) {
                    if (notice.depth == 0 &&
                        notice.metrics.axis == Axis.vertical) {
                      _metrics.value = notice.metrics;
                    }
                    return false;
                  },
                  child: ScrollConfiguration(
                    behavior: ScrollConfiguration.of(context)
                        .copyWith(scrollbars: false),
                    child: ListView.builder(
                      key: const Key('home-page-scroll'),
                      controller: _scroll,
                      physics: const ClampingScrollPhysics(),
                      padding: EdgeInsets.zero,
                      scrollCacheExtent: const ScrollCacheExtent.pixels(0),
                      itemCount: 2,
                      itemBuilder: (context, index) {
                        if (index == 0) {
                          return _KeepHomePart(
                            child: SizedBox(
                              key: const Key('home-hero'),
                              height: heroHeight,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  _Hero(
                                    chrome: chrome,
                                    presence: widget.presence,
                                    now: now,
                                    inset: inset,
                                    greetingSize: width < 1000
                                        ? 26
                                        : (compact ? 30 : null),
                                    scene:
                                        widget.scene ??
                                        HomeSceneVideo(
                                          key: ValueKey(backdrop.id),
                                          scene: backdrop,
                                        ),
                                    sceneLocationKey: backdrop.locationKey,
                                  ),
                                  Align(
                                    alignment: Alignment.bottomCenter,
                                    child: ValueListenableBuilder<bool>(
                                      valueListenable: homeScrolledThisRun,
                                      builder: (context, scrolled, _) =>
                                          HomeScrollHint(
                                            key: const Key('home-scroll-hint'),
                                            // A timer drives the pulse, so TickerMode cannot
                                            // mute it: rest unless on screen and in front.
                                            still: still || !active || scrolled,
                                            onPressed: () =>
                                                _openShelves(heroHeight, still),
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }
                        final shelves = _KeepHomePart(
                          child: HomeLiveBuilder(
                            live: live,
                            listenable: Listenable.merge([
                              ticks,
                              data?.accountChanges,
                              data?.rally,
                              data?.hangar,
                              data?.tools,
                              data?.marketAttention,
                              data?.overlayChanges,
                              data?.totalHours,
                              data?.listings,
                              data?.favoriteShips,
                              data?.playtime,
                              data?.friends,
                              records,
                              if (data != null) widget.rooms,
                              widget.dailySign,
                            ]),
                            builder: (context) {
                              final hangar = homeHangarStatus(data?.hangar);
                              return HomeShelfMotion(
                                still: still,
                                readStill: () =>
                                    widget.gameInForeground?.value == true ||
                                    switch (_lifecycle) {
                                      AppLifecycleState.inactive ||
                                      AppLifecycleState.hidden ||
                                      AppLifecycleState.paused => true,
                                      _ => false,
                                    } ||
                                    MediaQuery.disableAnimationsOf(context) ||
                                    context.tokens.motion.surfaceEnter ==
                                        Duration.zero,
                                child: HomeShelves(
                                  owner: _owner(chrome),
                                  store: widget.shelfStore,
                                  inset: inset,
                                  compact: compact,
                                  reduceMotion: still,
                                  shelves: [
                                    ...widget.additionalShelves,
                                    ...?widget.shelfContributions?.value,
                                    homeTodayShelf(
                                      context,
                                      data: data,
                                      status: status,
                                      news: news,
                                      hangar: hangar,
                                      retryHangar: data?.hangar == null
                                          ? null
                                          : retryHangar,
                                      compact: compact,
                                    ),
                                    homeToolsShelf(
                                      context,
                                      widget.rooms,
                                      compact: compact,
                                      liveData: data,
                                      hangar: hangar,
                                      records: records,
                                      coreSpaces: widget.coreSpaces,
                                    ),
                                    if (data != null) ...[
                                      ?homeSocialShelf(
                                        context,
                                        data: data,
                                        rooms: widget.rooms,
                                        compact: compact,
                                        dailySign: widget.dailySign?.value,
                                      ),
                                      ?homeTradeShelf(
                                        context,
                                        data: data,
                                        compact: compact,
                                      ),
                                      ?homePersonalShelf(
                                        context,
                                        data: data,
                                        compact: compact,
                                      ),
                                    ],
                                  ],
                                ),
                              );
                            },
                          ),
                        );
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (widget.notice case final notice?)
                              Padding(
                                padding: EdgeInsets.fromLTRB(inset, 24, inset, 0),
                                child: notice,
                              ),
                            shelves,
                          ],
                        );
                      },
                    ),
                  ),
                ),
                HomeScrollCues(metrics: _metrics),
              ],
            );
            return LoadingContentProbe(
              route: '/',
              status: LoadingContentStatus.data,
              items: 1,
              child: data == null
                  ? workspace()
                  : HomeLiveSession(
                      key: ObjectKey(data),
                      data: data,
                      rooms: widget.rooms,
                      active: active,
                      shown: shown,
                      scrollMetrics: _metrics,
                      builder: workspace,
                    ),
            );
          },
        );
      },
    );
  }
}

class _KeepHomePart extends StatefulWidget {
  const _KeepHomePart({required this.child});

  final Widget child;

  @override
  State<_KeepHomePart> createState() => _KeepHomePartState();
}

class _KeepHomePartState extends State<_KeepHomePart>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class _Hero extends StatelessWidget {
  const _Hero({
    required this.chrome,
    required this.now,
    required this.scene,
    required this.sceneLocationKey,
    required this.presence,
    required this.inset,
    this.greetingSize,
  });

  final ShellChromeProjection chrome;
  final DateTime? now;
  final Widget scene;
  final String sceneLocationKey;
  final ManualPresenceController? presence;
  final double inset;
  final double? greetingSize;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final strings = AppStrings.of(context);
    // A holiday boundary can rebuild just this inherited-scope consumer.
    // Read the current civil date here instead of retaining the parent's date.
    final now = this.now ?? DateTime.now();
    final countdown = HolidayCountdownScope.of(context, this.now);
    final account = chrome.accountSignedIn ? chrome.accountLabel.trim() : '';
    final greeting = strings.text(_greetingKey(now.hour));
    final title = strings.text(_titleKey(account, now));
    final layers = AppearanceScope.of(context);
    final blessing = layers.holidayActive
        ? strings
              .text(layers.holiday!.blessingKey)
              .replaceAll('{year}', '${now.year}')
              // 生肖按这次春节所在的年份；下半年预览时指下一个春节。
              .replaceAll(
                '{zodiac}',
                strings.text(
                  'home.zodiac.${(now.year + (now.month > 6 ? 1 : 0) - 2020) % 12}',
                ),
              )
        : null;
    final english = Localizations.localeOf(context).languageCode == 'en';
    final opening = english
        ? '$greeting, ${account.isEmpty ? title : '$account · $title'}'
        : '$greeting，${account.isEmpty ? title : '$account $title'}';
    // 和顶栏账号菜单同一个来源、同一条判断。
    final manual = chrome.accountSignedIn || (presence?.isOffline ?? false)
        ? presence
        : null;
    final presenceKey = manual?.selfKey ?? chrome.displayPresenceKey;
    final presenceText =
        manual == null ||
            (presenceKey == 'presence.inGame' &&
                chrome.gamePresence == GamePresenceState.running)
        ? displayPresenceLabel(strings, chrome)
        : manualPresenceText(context, presenceKey);
    final statusColor = manualPresenceColor(tokens.colors, presenceKey);
    return Stack(
      fit: StackFit.expand,
      children: [
        scene,
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [
                HomeScenePalette.scrimStrong,
                HomeScenePalette.scrimSoft,
                HomeScenePalette.scrimClear,
              ],
              stops: [0, .46, .78],
            ),
          ),
        ),
        DecoratedBox(
          key: const Key('home-hero-bottom-fade'),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.transparent,
                tokens.surfaces.ground.fill.withValues(alpha: .12),
                tokens.surfaces.ground.fill,
              ],
              stops: const [.52, .78, 1],
            ),
          ),
        ),
        Positioned(
          left: inset,
          right: inset,
          bottom: tokens.space.xl,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                blessing == null
                    ? opening
                    : english
                    ? '$opening. $blessing'
                    : '$opening，$blessing',
                key: const Key('home-greeting'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: greetingSize ?? tokens.typography.display,
                  fontWeight: tokens.typography.displayWeight,
                  letterSpacing: tokens.typography.displayTracking,
                  // 系统回退会先碰到 Segoe UI Symbol，它的南瓜和圣诞树是单色的。
                  fontFamilyFallback: blessing == null
                      ? null
                      : [
                          'Segoe UI Emoji',
                          ...?DefaultTextStyle.of(context)
                              .style
                              .fontFamilyFallback,
                        ],
                  shadows: const [
                    Shadow(color: HomeScenePalette.textShadow, blurRadius: 16),
                  ],
                ),
              ),
              SizedBox(height: tokens.space.xs),
              Wrap(
                key: const Key('home-hero-status'),
                spacing: tokens.space.sm,
                runSpacing: tokens.space.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  // 状态没确认时不写状态，只留地点。
                  if (presenceKey != 'presence.unknown') ...[
                    _HeroMeta(
                      child: Container(
                        width: tokens.icons.statusDot,
                        height: tokens.icons.statusDot,
                        decoration: BoxDecoration(
                          color: statusColor,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: statusColor.withValues(alpha: .32),
                              blurRadius: 8,
                            ),
                          ],
                        ),
                      ),
                    ),
                    _HeroMeta(text: presenceText),
                    const _HeroDivider(key: Key('home-hero-divider')),
                  ],
                  _HeroMeta(
                    key: const Key('home-hero-location'),
                    text: strings.text(sceneLocationKey),
                  ),
                  if (countdown != null) ...[
                    const _HeroDivider(key: Key('home-hero-holiday-divider')),
                    _HeroMeta(
                      key: const Key('home-hero-holiday'),
                      text: strings
                          .text(
                            countdown.days == 1
                                ? 'home.countdown.one'
                                : 'home.countdown.days',
                          )
                          .replaceFirst(
                            '{holiday}',
                            strings.text('home.countdown.${countdown.id}'),
                          )
                          .replaceFirst('{n}', '${countdown.days}'),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _HeroMeta extends StatelessWidget {
  const _HeroMeta({this.text, this.child, super.key});
  final String? text;
  final Widget? child;
  @override
  // merge, not replace: a bare DefaultTextStyle drops the app font and its
  // CJK fallback, so this line fell back to the system font (tofu in tests).
  Widget build(BuildContext context) => DefaultTextStyle.merge(
    style: TextStyle(
      color: Colors.white.withValues(alpha: .84),
      fontSize: context.tokens.typography.body,
      fontWeight: context.tokens.typography.bodyWeight,
      shadows: const [
        Shadow(color: HomeScenePalette.textShadow, blurRadius: 8),
      ],
    ),
    child: child ?? Text(text!),
  );
}

class _HeroDivider extends StatelessWidget {
  const _HeroDivider({super.key});
  @override
  Widget build(BuildContext context) => Container(
    width: context.tokens.stroke.regular,
    height: 14,
    color: Colors.white.withValues(alpha: .38),
  );
}

String _greetingKey(int hour) {
  // 凌晨还算晚上。
  if (hour < 5) return 'home.greeting.evening';
  if (hour < 11) return 'home.greeting.morning';
  if (hour < 14) return 'home.greeting.noon';
  if (hour < 18) return 'home.greeting.afternoon';
  return 'home.greeting.evening';
}

String _titleKey(String account, DateTime now) {
  const keys = [
    'home.title.captain',
    'home.title.navigator',
    'home.title.pathfinder',
    'home.title.voyager',
  ];
  return keys[_dailySeed(account, now) % keys.length];
}

int _dailySeed(String value, DateTime now) {
  var hash = now.year * 10000 + now.month * 100 + now.day;
  for (final unit in value.codeUnits) {
    hash = ((hash * 31) ^ unit) & 0x7fffffff;
  }
  return hash;
}
