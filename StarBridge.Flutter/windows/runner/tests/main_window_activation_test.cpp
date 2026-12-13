#include "main_window_placement.h"
#include "window_open_diagnostics.h"
#include <cstdio>
#include <vector>

// Only API seams are substituted. No visible HWNDs or desktop focus changes.
namespace {
const HWND main_window = reinterpret_cast<HWND>(1);
const HWND splash = reinterpret_cast<HWND>(2);
const HWND view = reinterpret_cast<HWND>(3);
const HWND game = reinterpret_cast<HWND>(4);
const HWND dialog = reinterpret_cast<HWND>(5);
HWND foreground = nullptr, active = nullptr, focus = nullptr;
std::vector<int> sequence;
bool denied = false;
HWND ProbeForeground() { return foreground; }
HWND ProbeActive() { return active; }
HWND ProbeAncestor(HWND window, UINT) { return window == dialog ? splash : window; }
HWND ProbeChild(HWND, UINT) { return view; }
BOOL ProbeForegroundSet(HWND window) {
  sequence.push_back(1);
  if (!denied) foreground = window;
  return !denied;
}
HWND ProbeActiveSet(HWND window) { active = window; return window; }
HWND ProbeFocus(HWND window) { focus = window; sequence.push_back(2); return window; }
}
#define GetForegroundWindow ProbeForeground
#define GetActiveWindow ProbeActive
#define GetAncestor ProbeAncestor
#define GetWindow ProbeChild
#define SetForegroundWindow ProbeForegroundSet
#define SetActiveWindow ProbeActiveSet
#define SetFocus ProbeFocus
#include "main_window_activation.h"
// ShowBackground stays an injected presentation seam; no actual show is made.
#define main_placement handoff_placement
namespace handoff_placement {
int presentation = -1;
bool ShowBackground(HWND, bool minimized, bool restore) {
  presentation = minimized ? 1 : 0;
  sequence.push_back(0);
  return minimized && restore;
}
}
#include "loading_handoff.h"
#undef main_placement
#undef GetForegroundWindow
#undef GetActiveWindow
#undef GetAncestor
#undef GetWindow
#undef SetForegroundWindow
#undef SetActiveWindow
#undef SetFocus

int main() {
  int failures = 0;
  const auto check = [&](bool ok, const char* label) {
    std::printf("%s|%s\n", ok ? "PASS" : "FAIL", label);
    if (!ok) ++failures;
  };
  const auto run = [&](HWND initial, bool minimized, bool grant) {
    foreground = initial; active = initial; focus = nullptr; sequence.clear();
    return loading_handoff::Present(main_window, splash, minimized, grant, true,
        []() { sequence.push_back(3); });
  };
  check(!run(splash, false, true), "foreground handoff restores maximized placement");
  check(foreground == main_window && active == main_window && focus == view,
        "foreground handoff activates main and focuses Flutter view");
  check(sequence == std::vector<int>({0, 1, 2, 3}),
        "foreground transfer and view focus precede splash dismissal");
  run(dialog, false, true);
  check(foreground == main_window && focus == view, "owned error dialog grants handoff");
  check(run(splash, true, false), "minimized handoff keeps restore-maximized pending");
  check(foreground == splash && focus == nullptr && handoff_placement::presentation == 1 &&
        sequence == std::vector<int>({0, 3}), "minimized handoff never activates");
  run(game, false, false);
  check(foreground == game && focus == nullptr && sequence == std::vector<int>({0, 3}),
        "background handoff never steals foreground");
  run(game, false, true);
  check(foreground == game && focus == nullptr && sequence == std::vector<int>({0, 3}),
        "stale foreground flag after user switched to game is rejected");
  run(nullptr, false, false);
  check(foreground == nullptr && sequence == std::vector<int>({0, 3}),
        "background startup without splash does not activate");
  denied = true;
  run(splash, false, true);
  check(focus == nullptr && foreground == splash, "denied activation cannot focus Flutter");
  denied = false;

  main_window_activation::FirstInput input;
  foreground = game; active = game;
  input.Observe(main_window, WM_MOUSEACTIVATE, 0);
  check(main_window_activation::ActivationClick(WM_MOUSEACTIVATE) == MA_ACTIVATE,
        "activation click is delivered, never MA_ACTIVATEANDEAT");
  foreground = main_window; active = main_window;
  input.Observe(main_window, WM_ACTIVATE, WA_CLICKACTIVE);
  input.Observe(main_window, WM_LBUTTONDOWN, 0);
  auto line = input.Take();
  using V = flutter::EncodableValue;
  check(line && line->size() == 3 &&
        line->at(V("firstMouseDownActive")) == V(false),
        "first click records pre-activation state, not post-activation state");
  check(!input.Take(), "activation diagnostic emitted only once");
  input.Observe(main_window, WM_LBUTTONDOWN, 0);
  check(!input.Take(), "later mouse input performs no diagnostics");
  check(!main_window_activation::ActivationClick(WM_LBUTTONDOWN),
        "mouse-down continues to original Flutter procedure");
  foreground = game; active = game; focus = nullptr;
  main_window_activation::FocusView(main_window, view);
  check(focus == nullptr, "view focus never steals foreground from game");
  std::printf("SUMMARY|%d failures\n", failures);
  return failures ? 1 : 0;
}
