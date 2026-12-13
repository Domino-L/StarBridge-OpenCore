import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../app/routing/open_destination_intent.dart';

/// 0.7.4 S3 part 2: the own profile page, opened straight into the showcase
/// editor. The points shop calls this after a showcase is redeemed ("去个人页
/// 摆放"); see PROFILE-SHOWCASE-074-DESIGN.md section 10. The contract between
/// the two lines is only these function names:
///   points shop: `pointsShopAvailable`, `openPointsShop(focusItemId:)`;
///   profile:     `openOwnProfileShowcaseEditor`.
///
/// Returns false, and asks for nothing, when no destination action can open
/// the profile from [context]. Call it from the main window: a social
/// window forwards navigation to the main window, but this request stays
/// in the calling isolate.
bool openOwnProfileShowcaseEditor(BuildContext context) {
  const intent = OpenDestinationIntent('/profile');
  if (Actions.maybeFind<OpenDestinationIntent>(context, intent: intent) ==
      null) {
    return false;
  }
  ProfileShowcaseEditorRequest.ask();
  Actions.invoke(context, intent);
  return true;
}

/// A one-shot "open the showcase editor" request for the own profile page.
/// It lapses after [lifetime] so a navigation the shell refused (a leave
/// guard, a signed-out window) never opens the editor much later.
abstract final class ProfileShowcaseEditorRequest {
  static const lifetime = Duration(seconds: 10);

  static final ValueNotifier<DateTime?> _askedAt = ValueNotifier(null);

  /// Notifies when a request is made or taken.
  static ValueListenable<DateTime?> get listenable => _askedAt;

  /// The time source; tests replace it to check the lapse.
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  static void ask() => _askedAt.value = clock();

  /// Whether a live request is waiting.
  static bool get pending {
    final at = _askedAt.value;
    return at != null && clock().difference(at) <= lifetime;
  }

  /// Takes the request: true once for a live one, and clears it either way.
  static bool take() {
    final live = pending;
    if (_askedAt.value != null) _askedAt.value = null;
    return live;
  }

  @visibleForTesting
  static void reset() {
    _askedAt.value = null;
    clock = DateTime.now;
  }
}

/// The showcase grid under [context] (Key 'profile-module-grid'), so the
/// editor opened by a request scrolls to it.
BuildContext? profileModuleGridContext(BuildContext context) {
  const grid = Key('profile-module-grid');
  BuildContext? found;
  void visit(Element element) {
    if (found != null) return;
    if (element.widget.key == grid) {
      found = element;
      return;
    }
    element.visitChildElements(visit);
  }

  context.visitChildElements(visit);
  return found;
}
