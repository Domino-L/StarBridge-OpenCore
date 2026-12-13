import 'dart:async';

import 'package:flutter/services.dart';

import 'menu_browser_state.dart';
import 'menu_local_call.dart';

/// D163 甲: a visitor's public RSI citizen page, opened in the menu's own
/// browser instead of the desktop browser (the game is never left).
///
/// Only a public handle is accepted and the address is built here, with the
/// same rule as the client Host's `helpSupport.openRsiCitizen`: no arbitrary
/// URL, no account data. Returns whether the page was opened.
typedef MenuOpenRsiCitizen = Future<bool> Function(String handle);

final _citizenHandle = RegExp(r'^[A-Za-z0-9_-]{1,60}$');

/// `https://robertsspaceindustries.com/citizens/<handle>`, or null for anything
/// that is not a 1–60 character handle of letters, digits, `_` and `-`.
Uri? rsiCitizenPage(String handle) => _citizenHandle.hasMatch(handle)
    ? Uri.https(
        'robertsspaceindustries.com',
        '/citizens/${Uri.encodeComponent(handle)}',
      )
    : null;

/// The entry the profile window uses; null when the menu browser is not
/// available (no local tools, or safe mode), so the item is not shown.
///
/// The browser panel is shown and opens the page itself once it has started
/// (D163 R1); a native failure is shown in the panel like its other commands.
/// A request that is given up on (timeout, panel closed or hidden, safe mode)
/// is never opened later (R2).
MenuOpenRsiCitizen? menuOpenRsiCitizen({
  required MenuBrowserCitizenPages? pages,
  required bool safeMode,
  required bool Function() showBrowser,
}) {
  if (pages == null || safeMode) return null;
  return (handle) async {
    if (rsiCitizenPage(handle) == null || !showBrowser()) return false;
    final request = pages.request(handle);
    return request.timeout(
      const Duration(seconds: 45),
      onTimeout: () {
        pages.cancel();
        return false;
      },
    );
  };
}

/// The citizen page the browser panel is asked to open. One worker handles
/// requests one at a time, only while a started panel is attached, so a click
/// at any moment of startup is handled once (R2 P1) and a repeated click joins
/// the page already being opened (R2 P2).
final class MenuBrowserCitizenPages {
  _CitizenRequest? _pending;
  MenuLocalCall? _call;
  void Function(Object)? _failed;
  void Function()? _done;
  bool _working = false;

  /// Asks for [handle]'s page; false for anything that is not a handle.
  Future<bool> request(String handle) {
    final page = rsiCitizenPage(handle);
    if (page == null) return Future.value(false);
    final url = page.toString();
    final pending = _pending;
    if (pending != null && pending.url == url) return pending.done.future;
    pending?.finish(false);
    final next = _pending = _CitizenRequest(url);
    unawaited(_work());
    return next.done.future;
  }

  /// Gives up on the waiting request, if any; it is never opened later.
  void cancel() {
    final pending = _pending;
    _pending = null;
    pending?.finish(false);
  }

  /// A started panel takes requests: [failed] shows a native error and [done]
  /// refreshes its tabs after each request.
  void attach(
    MenuLocalCall call, {
    required void Function(Object) failed,
    required void Function() done,
  }) {
    _call = call;
    _failed = failed;
    _done = done;
    unawaited(_work());
  }

  /// The panel closed: nothing it was asked for is opened later.
  void detach(MenuLocalCall call) {
    if (!identical(_call, call)) return;
    _call = _failed = _done = null;
    cancel();
  }

  Future<void> _work() async {
    if (_working) return;
    _working = true;
    try {
      while (true) {
        final request = _pending, call = _call;
        if (request == null || call == null) return;
        bool wanted() => identical(_pending, request) && identical(_call, call);
        try {
          request.finish(await openCitizenTab(call, request.url, wanted));
        } on Object catch (failure) {
          if (wanted()) _failed?.call(failure);
          request.finish(false);
        }
        if (identical(_pending, request)) _pending = null;
        if (identical(_call, call)) _done?.call();
      }
    } finally {
      _working = false;
    }
  }

  void dispose() {
    _call = _failed = _done = null;
    cancel();
  }
}

final class _CitizenRequest {
  _CitizenRequest(this.url);
  final String url;
  final done = Completer<bool>();
  void finish(bool result) {
    if (!done.isCompleted) done.complete(result);
  }
}

/// A tab already on [url] is selected; otherwise a new tab opens; when the
/// tabs are full the current tab's page is replaced (user choice D163).
/// Other tabs are never touched. Nothing changes when the request is no
/// longer [wanted] once the tabs are known. Runs only on a started browser.
Future<bool> openCitizenTab(
  MenuLocalCall call,
  String url,
  bool Function() wanted,
) async {
  final state = MenuBrowserState.parse(
    await call('browserState', const {}).timeout(_quick),
  );
  if (!wanted()) return false;
  final same = state.tabs.where((tab) => tab.url == url).firstOrNull;
  if (same != null) {
    if (same.id != state.activeId) {
      await call('browserSelectTab', {'tabId': same.id}).timeout(_quick);
    }
  } else if (state.tabs.length < state.limit) {
    await call('browserNewTab', {'url': url}).timeout(_page);
  } else {
    await call('browserNavigate', {
      'tabId': state.activeId,
      'url': url,
    }).timeout(_page);
  }
  return true;
}

/// The panel's message key for a failed browser command.
String menuBrowserCommandError(Object failure) => switch (failure) {
  PlatformException(code: 'menu.browser_tab_limit') =>
    'menu.overlay.browser.tabLimit',
  PlatformException(code: 'menu.browser_tab_stale') =>
    'menu.overlay.browser.staleTab',
  _ => 'menu.overlay.browser.actionFailed',
};

/// The menu browser's single blank startup tab goes to the home page.
Future<void> menuBrowserOpenHomeIfBlank(
  MenuLocalCall call,
  Uri home,
  bool Function() current, {
  bool singleTab = false,
}) async {
  final state = MenuBrowserState.parse(
    await call('browserState', const {}).timeout(_quick),
  );
  if (!current() || (singleTab && state.tabs.length != 1)) return;
  final tab = state.active;
  if (tab.url != 'about:blank' ||
      tab.loading ||
      tab.failed ||
      tab.unavailable) {
    return;
  }
  await call('browserNavigate', {
    'tabId': tab.id,
    'url': home.toString(),
  }).timeout(_page);
}

const _quick = Duration(seconds: 3), _page = Duration(seconds: 20);
