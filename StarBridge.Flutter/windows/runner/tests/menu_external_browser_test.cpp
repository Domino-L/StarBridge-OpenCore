#include "menu_external_browser.h"

#include <cstdio>
#include <map>
#include <string>
#include <vector>

// Fake system only: no browser is started, no real window is moved or closed.
namespace {

HWND H(uintptr_t value) { return reinterpret_cast<HWND>(value); }
// Survives the fake system, which the browser owns and destroys.
std::vector<std::string> g_closed;

struct FakeSystem final : MenuExternalBrowser::System {
  std::wstring executable = L"C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe";
  std::vector<MenuExternalBrowser::Frame> frames;
  std::map<HWND, RECT> frame_bounds;
  std::map<HWND, RECT> normal_bounds;
  std::map<HWND, HWND> roots;
  std::vector<HWND> dead;
  std::vector<std::wstring> launches;
  std::vector<std::string> calls;
  bool launch_ok = true;
  RECT work{0, 0, 1920, 1040};
  UINT dpi = 96;
  uint64_t now = 0;
  bool ticking = false;
  std::function<void()> tick;
  // Frames that appear once the launch happened.
  std::vector<MenuExternalBrowser::Frame> after_launch;

  std::wstring HttpExecutable() override { return executable; }
  std::vector<MenuExternalBrowser::Frame> Frames(const std::wstring& image) override {
    return image.empty() ? std::vector<MenuExternalBrowser::Frame>{} : frames;
  }
  bool IsFrameOf(HWND window, const std::wstring&) override {
    for (const auto& frame : frames) if (frame.window == window) return true;
    return false;
  }
  HWND Root(HWND window) override {
    const auto found = roots.find(window);
    return found == roots.end() ? window : found->second;
  }
  bool Alive(HWND window) override {
    for (const HWND gone : dead) if (gone == window) return false;
    return window != nullptr;
  }
  bool FrameBounds(HWND window, RECT& bounds) override {
    const auto found = frame_bounds.find(window);
    if (found == frame_bounds.end()) return false;
    bounds = found->second;
    return true;
  }
  bool NormalBounds(HWND window, RECT& bounds) override {
    const auto found = normal_bounds.find(window);
    if (found == normal_bounds.end()) return false;
    bounds = found->second;
    return true;
  }
  bool Launch(const std::wstring&, const std::wstring& command_line) override {
    launches.push_back(command_line);
    if (launch_ok) for (const auto& frame : after_launch) frames.push_back(frame);
    return launch_ok;
  }
  bool WorkArea(const RECT*, RECT& area, UINT& value) override {
    area = work;
    value = dpi;
    return true;
  }
  void Place(HWND window, const RECT& bounds) override {
    char text[96];
    snprintf(text, sizeof(text), "place:%llu:%ld,%ld,%ld,%ld", static_cast<unsigned long long>(
        reinterpret_cast<uintptr_t>(window)), bounds.left, bounds.top, bounds.right, bounds.bottom);
    calls.push_back(text);
  }
  void Raise(HWND window) override { calls.push_back("raise:" + std::to_string(reinterpret_cast<uintptr_t>(window))); }
  void Conceal(HWND window) override { calls.push_back("conceal:" + std::to_string(reinterpret_cast<uintptr_t>(window))); }
  void Close(HWND window) override {
    calls.push_back("close:" + std::to_string(reinterpret_cast<uintptr_t>(window)));
    g_closed.push_back(calls.back());
  }
  HWND foreground = nullptr;
  HWND Foreground() override { return foreground; }
  uint64_t Now() override { return now; }
  void StartTicks(UINT, std::function<void()> callback) override { ticking = true; tick = std::move(callback); }
  void StopTicks() override { ticking = false; tick = nullptr; }
  void Step(uint64_t ms = MenuExternalBrowser::kPollMs) {
    now += ms;
    if (ticking && tick) { auto callback = tick; callback(); }
  }
  // Polls until the launch settles (cold starts wait their grace).
  void Settle() {
    for (int i = 0; i < 80 && ticking; ++i) {
      Step();
      if (!launching()) break;
    }
  }
  std::function<bool()> launching = [] { return true; };
};

int failed = 0;
void Check(bool condition, const char* name) {
  printf("%s|%s\n", condition ? "PASS" : "FAIL", name);
  if (!condition) ++failed;
}

bool Has(const std::vector<std::string>& calls, const std::string& prefix) {
  for (const auto& call : calls) if (call.rfind(prefix, 0) == 0) return true;
  return false;
}

struct Harness {
  FakeSystem* system;
  std::unique_ptr<MenuExternalBrowser> browser;
  int changes = 0;
  Harness() {
    auto owned = std::make_unique<FakeSystem>();
    system = owned.get();
    browser = std::make_unique<MenuExternalBrowser>(std::move(owned), [this]() { ++changes; });
    system->launching = [this] { return browser && browser->State().phase == MenuExternalBrowser::Phase::launching; };
  }
};

}  // namespace

int main() {
  // Browser identification by the http association's file name only.
  Check(MenuExternalBrowser::BrowserFor(L"C:\\Edge\\MSEDGE.EXE") == "edge", "edge recognised case-insensitively");
  Check(MenuExternalBrowser::BrowserFor(L"C:/Google/Chrome/Application/chrome.exe") == "chrome", "chrome recognised");
  Check(MenuExternalBrowser::BrowserFor(L"C:\\Mozilla Firefox\\firefox.exe").empty(), "firefox unsupported");
  Check(MenuExternalBrowser::BrowserFor(L"").empty(), "no association unsupported");
  Check(MenuExternalBrowser::BrowserFor(L"C:\\fake\\chrome.exe.bat").empty(), "look-alike name unsupported");

  // One command line argument, http/https with a host only.
  Check(MenuExternalBrowser::ValidUrl(L"https://robertsspaceindustries.com/account"), "https accepted");
  Check(MenuExternalBrowser::ValidUrl(L"HTTP://example.com:8080/a?b=c#d"), "http with port, query and fragment");
  Check(MenuExternalBrowser::ValidUrl(L"https://[::1]:8443/"), "bracketed IPv6 host");
  Check(MenuExternalBrowser::ValidUrl(L"https://user@example.com/"), "user info allowed with a host");
  Check(!MenuExternalBrowser::ValidUrl(L"https://example.com/\" --utility-cmd-prefix=calc"), "quote rejected");
  Check(!MenuExternalBrowser::ValidUrl(L"https://example.com/ --disable-web-security"), "space rejected");
  Check(!MenuExternalBrowser::ValidUrl(L"https://example.com/\t"), "tab rejected");
  Check(!MenuExternalBrowser::ValidUrl(L"https://example.com/\n"), "newline rejected");
  Check(!MenuExternalBrowser::ValidUrl(L"javascript:alert(1)"), "javascript rejected");
  Check(!MenuExternalBrowser::ValidUrl(L"file:///C:/Windows/win.ini"), "file rejected");
  Check(!MenuExternalBrowser::ValidUrl(L"https:///path"), "empty host rejected");
  Check(!MenuExternalBrowser::ValidUrl(L"https://user@/x"), "empty host after user info rejected");
  Check(!MenuExternalBrowser::ValidUrl(L"https://:80/"), "port without host rejected");
  Check(!MenuExternalBrowser::ValidUrl(L"--app=https://example.com"), "switch rejected");
  Check(!MenuExternalBrowser::ValidUrl(L""), "empty rejected");
  Check(!MenuExternalBrowser::ValidUrl(L"https://e.com/" + std::wstring(4090, L'a')), "over 4096 rejected");

  const RECT clamped = MenuExternalBrowser::ClampInto(RECT{1800, -50, 2620, 550}, RECT{0, 0, 1920, 1040});
  Check(clamped.left == 1100 && clamped.top == 0 && clamped.right == 1920 && clamped.bottom == 600,
      "bounds clamped into the work area");
  const RECT shrunk = MenuExternalBrowser::ClampInto(RECT{0, 0, 3000, 2000}, RECT{0, 0, 1920, 1040});
  Check(shrunk.right == 1920 && shrunk.bottom == 1040, "too large bounds shrink to the work area");

  {  // Unsupported default browser: nothing launched.
    Harness h;
    h.system->executable = L"C:\\Firefox\\firefox.exe";
    const auto detection = h.browser->Detect();
    Check(!detection.supported && detection.browser.empty(), "detect reports firefox unsupported");
    const char* error = h.browser->Open(L"https://example.com", std::nullopt);
    Check(error && std::string(error) == "menuExternalBrowser.unsupported" && h.system->launches.empty() &&
        h.browser->State().phase == MenuExternalBrowser::Phase::unsupported, "open with firefox falls back without launching");
  }

  {  // Exactly one new visible frame, stable twice: identified and placed.
    Harness h;
    h.system->frames = {{H(10), true}, {H(11), false}};  // the user's own windows
    h.system->after_launch = {{H(20), true}};
    Check(h.browser->Detect().browser == "edge", "detect reports edge");
    Check(h.browser->Open(L"https://bad url", std::nullopt) &&
        std::string(h.browser->Open(L"https://bad url", std::nullopt)) == "menuExternalBrowser.invalid_url" &&
        h.system->launches.empty(), "invalid url never launches");
    Check(h.browser->Open(L"https://example.com/", RECT{0, 0, 100, 100}) &&
        h.system->launches.empty(), "invalid bounds never launch");
    Check(h.browser->Open(L"https://example.com/", std::nullopt) == nullptr, "launch started");
    const auto& command = h.system->launches.back();
    Check(command.find(L"\" --app=https://example.com/ --window-position=") != std::wstring::npos &&
        command.find(L"--user-data-dir") == std::wstring::npos && command.find(L"msedge.exe\"") != std::wstring::npos,
        "command line uses --app and the user's own profile");
    Check(command.find(L"--window-size=820,600") != std::wstring::npos, "default size 820x600 at 96 dpi");
    Check(h.browser->State().phase == MenuExternalBrowser::Phase::launching && h.system->ticking, "polling while launching");
    Check(h.browser->IsCompanion(H(20)) && !h.browser->IsCompanion(H(10)),
        "a new browser frame counts as the companion while launching, an old one never");
    h.system->Step();
    Check(h.browser->State().phase == MenuExternalBrowser::Phase::launching, "one sighting is not stable yet");
    h.system->Step();
    const auto state = h.browser->State();
    Check(state.phase == MenuExternalBrowser::Phase::open && state.window == H(20),
        "stable single new frame identified");
    Check(h.system->ticking, "keeps polling (foreground and closed watch) while shown with the menu");
    Check(Has(h.system->calls, "place:20:"), "identified window moved to the target and made topmost");
    Check(!Has(h.system->calls, "place:10") && !Has(h.system->calls, "close:10"), "the user's other windows untouched");
    h.system->roots[H(21)] = H(20);
    Check(h.browser->Owns(H(20)) && h.browser->Owns(H(21)) && !h.browser->Owns(H(10)) && !h.browser->Owns(nullptr),
        "Owns covers the tracked window and its children only");

    // Hide/show: remember bounds first, then drop topmost and hide; show restores.
    h.system->normal_bounds[H(20)] = RECT{300, 200, 1200, 840};
    h.system->calls.clear();
    h.browser->OnMenuHidden();
    Check(h.system->calls.size() == 1 && h.system->calls[0] == "conceal:20", "menu hidden conceals the companion");
    Check(h.browser->State().bounds && h.browser->State().bounds->left == 300, "bounds remembered before hiding");
    h.browser->RaiseIfShown();
    Check(h.system->calls.size() == 1, "no raise while the menu is hidden");
    h.system->normal_bounds.erase(H(20));  // maximized while hidden: keep the normal bounds
    h.browser->OnMenuVisible();
    Check(h.system->calls.back() == "place:20:300,200,1200,840", "menu shown restores the remembered bounds topmost");
    h.browser->OnMenuHidden();
    Check(h.browser->State().bounds->left == 300, "maximized window keeps the last normal bounds");
    Check(!h.system->ticking, "no polling while the menu is hidden");
    h.browser->OnMenuVisible();
    h.browser->RaiseIfShown();
    Check(h.system->calls.back() == "raise:20", "menu activation re-raises the companion");

    // User closed it while the menu was hidden.
    h.browser->OnMenuHidden();
    h.system->dead.push_back(H(20));
    h.system->calls.clear();
    h.browser->OnMenuVisible();
    Check(h.browser->State().phase == MenuExternalBrowser::Phase::closed && h.browser->window() == nullptr &&
        h.system->calls.empty(), "closed by the user: let go without touching it");
  }

  {  // Two new frames, one matching the requested rectangle within 24 px.
    Harness h;
    h.system->after_launch = {{H(30), true}, {H(31), true}};
    const RECT wanted{400, 100, 1300, 740};
    h.system->frame_bounds[H(30)] = RECT{420, 110, 1310, 760};
    h.system->frame_bounds[H(31)] = RECT{0, 0, 800, 600};
    Check(h.browser->Open(L"https://example.com", wanted) == nullptr, "launch with remembered bounds");
    h.system->Step();
    h.system->Step();
    Check(h.browser->window() == H(30), "rectangle picks the one matching frame");
  }

  {  // Two new frames, neither or both matching: notFound and no window touched.
    Harness h;
    h.system->after_launch = {{H(40), true}, {H(41), true}};
    h.system->frame_bounds[H(40)] = RECT{0, 0, 800, 600};
    h.system->frame_bounds[H(41)] = RECT{0, 0, 800, 600};
    h.browser->Open(L"https://example.com", RECT{400, 100, 1300, 740});
    h.system->Step();
    h.system->Step();
    Check(h.browser->State().phase == MenuExternalBrowser::Phase::notFound && h.browser->window() == nullptr &&
        h.system->calls.empty() && !h.system->ticking, "ambiguous frames: notFound, nothing touched");
  }

  {  // An old window only becoming visible is never adopted; timeout.
    Harness h;
    h.system->frames = {{H(50), false}};
    h.browser->Open(L"https://example.com", std::nullopt);
    h.system->frames[0].visible = true;
    for (int i = 0; i < 80 && h.system->ticking; ++i) h.system->Step();
    Check(h.browser->State().phase == MenuExternalBrowser::Phase::notFound && h.browser->window() == nullptr &&
        h.system->now >= MenuExternalBrowser::kLaunchTimeoutMs, "old window never adopted; times out after 10 s");
  }

  {  // Opening again closes the old companion and opens in its place.
    Harness h;
    h.system->after_launch = {{H(60), true}};
    h.browser->Open(L"https://example.com", std::nullopt);
    h.system->Settle();
    h.system->normal_bounds[H(60)] = RECT{500, 300, 1400, 940};
    h.system->after_launch = {{H(61), true}};
    h.browser->Open(L"https://example.org", std::nullopt);
    Check(Has(h.system->calls, "close:60") && h.system->launches.back().find(L"--window-size=900,640") != std::wstring::npos,
        "replacing closes the old window and reuses its bounds");
    h.system->Step();
    h.system->Step();
    Check(h.browser->window() == H(61), "new window identified");
    h.browser->Close();
    Check(Has(h.system->calls, "close:61") && h.browser->window() == nullptr &&
        h.browser->State().phase == MenuExternalBrowser::Phase::none, "close sends WM_CLOSE to the tracked window only");
  }

  {  // Launch failure and window adopted while the menu is hidden.
    Harness h;
    h.system->launch_ok = false;
    const char* error = h.browser->Open(L"https://example.com", std::nullopt);
    Check(error && std::string(error) == "menuExternalBrowser.launch_failed" && !h.system->ticking, "launch failure reported");
    h.system->launch_ok = true;
    h.system->after_launch = {{H(70), true}};
    h.browser->Open(L"https://example.com", std::nullopt);
    h.browser->OnMenuHidden();
    h.system->Settle();
    Check(h.system->calls.back() == "conceal:70", "identified after the menu hid: hidden at once");
  }

  {  // Destruction closes the companion.
    g_closed.clear();
    {
      Harness h;
      h.system->after_launch = {{H(80), true}};
      h.browser->Open(L"https://example.com", std::nullopt);
      h.system->Settle();
      h.browser.reset();
    }
    Check(Has(g_closed, "close:80"), "destruction closes the companion");
  }

  {  // Cold start: a lone first window away from the target waits; a second one decides.
    Harness h;
    h.system->after_launch = {{H(90), true}};
    h.system->frame_bounds[H(90)] = RECT{0, 0, 1600, 900};  // the restored session window
    h.browser->Open(L"https://example.com", std::nullopt);
    Check(h.browser->Open(L"https://example.org", std::nullopt) &&
        std::string(h.browser->Open(L"https://example.org", std::nullopt)) == "menuExternalBrowser.busy" &&
        h.system->launches.size() == 1, "second open while launching is refused");
    h.system->Step();
    h.system->Step();
    h.system->Step();
    Check(h.browser->State().phase == MenuExternalBrowser::Phase::launching, "cold start waits before adopting a lone window");
    // The --app window arrives where it was asked to go.
    h.system->frames.push_back({H(91), true});
    h.system->Step();
    h.system->Step();
    Check(h.browser->State().phase == MenuExternalBrowser::Phase::notFound && h.browser->window() == nullptr &&
        h.system->calls.empty(), "two windows without a rectangle match: nothing adopted, nothing touched");
  }

  {  // Cold start: a lone window at the requested rectangle is adopted at once.
    Harness h;
    h.system->after_launch = {{H(95), true}};
    h.browser->Open(L"https://example.com", RECT{400, 100, 1300, 740});
    h.system->frame_bounds[H(95)] = RECT{410, 100, 1300, 750};
    h.system->Step();
    h.system->Step();
    Check(h.browser->window() == H(95), "cold start: matching lone window adopted without waiting");
  }

  {  // Cold start: a lone window elsewhere is adopted after the grace.
    Harness h;
    h.system->after_launch = {{H(96), true}};
    h.browser->Open(L"https://example.com", std::nullopt);
    h.system->Settle();
    Check(h.browser->window() == H(96) && h.system->now >= MenuExternalBrowser::kColdGraceMs,
        "cold start: lone window adopted after the grace");

    // Foreground watch while the menu and the companion show.
    int left = 0;
    h.browser->is_menu = [](HWND w) { return w == H(500); };
    h.browser->on_left = [&left, &h]() { ++left; h.browser->OnMenuHidden(); };
    Check(h.system->ticking, "watching while the menu shows the companion");
    h.system->foreground = H(500);
    h.system->Step();
    h.system->foreground = H(96);
    h.system->Step();
    h.system->foreground = nullptr;
    h.system->Step();
    Check(left == 0, "menu, companion or no foreground keep the menu");
    h.system->foreground = H(777);  // the user switched to the game or another program
    h.system->Step();
    Check(left == 1 && h.system->calls.back() == "conceal:96" && !h.system->ticking,
        "leaving for another application closes the menu and hides the companion");

    // Closed by the user while the menu shows.
    h.browser->OnMenuVisible();
    h.system->foreground = H(500);
    h.system->dead.push_back(H(96));
    h.system->Step();
    Check(h.browser->State().phase == MenuExternalBrowser::Phase::closed && h.browser->window() == nullptr &&
        !h.system->ticking, "closed while the menu shows: let go within one poll");
  }

  {  // Default browser changed to Firefox while our window is open.
    Harness h;
    h.system->frames = {{H(1), true}};
    h.system->after_launch = {{H(97), true}};
    h.browser->Open(L"https://example.com", std::nullopt);
    h.system->Settle();
    h.system->executable = L"C:/Firefox/firefox.exe";
    Check(!h.browser->Detect().supported && h.browser->window() == H(97) &&
        h.browser->State().phase == MenuExternalBrowser::Phase::open && h.browser->State().browser == "edge",
        "detect does not retarget the open window");
    Check(h.browser->Open(L"https://example.org", std::nullopt) != nullptr &&
        h.browser->State().phase == MenuExternalBrowser::Phase::open, "unsupported open keeps the open window state");
  }

  {  // High DPI: default size scales, command line in DIPs.
    Harness h;
    h.system->dpi = 144;
    h.system->work = RECT{0, 0, 2880, 1560};
    h.browser->Open(L"https://example.com", std::nullopt);
    Check(h.system->launches.back().find(L"--window-size=820,600") != std::wstring::npos, "DIP size at 150 percent");
  }

  printf("%s|menu_external_browser %d failed\n", failed ? "FAIL" : "PASS", failed);
  return failed ? 1 : 0;
}
