#include "taskbar_attention.h"
#include <vector>
#include <stdexcept>
#include <iostream>
void Check(bool value, const char* reason = "Taskbar attention regression") {
  if (!value) throw std::runtime_error(reason);
}
void CheckUnreadPixels() {
  HICON icon = taskbar_attention_detail::MakeUnreadIcon();
  Check(icon != nullptr);
  ICONINFO info{};
  Check(GetIconInfo(icon, &info) != FALSE);
  BITMAP bitmap{};
  Check(GetObjectW(info.hbmColor, sizeof(bitmap), &bitmap) == sizeof(bitmap));
  Check(bitmap.bmWidth == 16 && bitmap.bmHeight == 16 && bitmap.bmBitsPixel == 32);
  DWORD pixels[16 * 16]{};
  BITMAPINFO header{};
  header.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  header.bmiHeader.biWidth = 16; header.bmiHeader.biHeight = -16;
  header.bmiHeader.biPlanes = 1; header.bmiHeader.biBitCount = 32;
  header.bmiHeader.biCompression = BI_RGB;
  HDC dc = GetDC(nullptr);
  const int rows = GetDIBits(dc, info.hbmColor, 0, 16, pixels, &header, DIB_RGB_COLORS);
  ReleaseDC(nullptr, dc);
  DeleteObject(info.hbmColor); DeleteObject(info.hbmMask); DestroyIcon(icon);
  Check(rows == 16);
  int min_x = 16, min_y = 16, max_x = -1, max_y = -1, coverage = 0;
  bool opaque_red = false;
  for (int y = 0; y < 16; ++y) for (int x = 0; x < 16; ++x) {
    const DWORD pixel = pixels[y * 16 + x], alpha = pixel >> 24;
    // Premultiplied pure red, including antialiased edge samples. No white
    // outline, dark border, shadow or hidden RGB in transparent pixels.
    Check((pixel & 0xffff) == 0 && ((pixel >> 16) & 0xff) == alpha,
        "Unread dot must be pure red without a border or shadow");
    Check(pixel == pixels[y * 16 + (15 - x)] && pixel == pixels[(15 - y) * 16 + x]);
    if (!alpha) continue;
    if (x < min_x) min_x = x; if (x > max_x) max_x = x;
    if (y < min_y) min_y = y; if (y > max_y) max_y = y;
    coverage += static_cast<int>(alpha);
    opaque_red = opaque_red || pixel == 0xffff0000;
  }
  Check(min_x == 5 && max_x == 10 && min_y == 5 && max_y == 10,
      "Unread dot must occupy a centered six-pixel diameter");
  Check(opaque_red && coverage > 24 * 255 && coverage < 30 * 255);
}
// ChatFlash074 (user 11-21) section 4, one row per case, plus the setting.
void CheckChatFlashRules() {
  using M = ChatFlashMode;
  // Chat window shown and in front (viewing this or another conversation).
  Check(!ShouldFlashChatWindow(M::always, false, true, true, false), "front chat never flashes");
  // Chat window shown, behind / covered / minimized: it flashes.
  Check(ShouldFlashChatWindow(M::always, false, true, false, false), "background chat flashes");
  Check(ShouldFlashChatWindow(M::always, false, true, false, true), "minimized chat flashes");
  // Chat window closed: this rule does not flash it (the main window does).
  Check(!ShouldFlashChatWindow(M::always, false, false, false, false));
  // Do-not-disturb wins over everything.
  Check(!ShouldFlashChatWindow(M::always, true, true, false, true), "quiet never flashes");
  Check(!MainFlashesForMessages(M::always, true, false, true));
  // "Only while minimized".
  Check(!ShouldFlashChatWindow(M::minimized, false, true, false, false), "covered but not minimized");
  Check(ShouldFlashChatWindow(M::minimized, false, true, false, true));
  Check(!MainFlashesForMessages(M::minimized, false, false, false));
  Check(MainFlashesForMessages(M::minimized, false, false, true));
  // "Never": no flash anywhere for messages (the badge is separate).
  Check(!ShouldFlashChatWindow(M::never, false, true, false, true));
  Check(!MainFlashesForMessages(M::never, false, false, true));
  // Main window: messages flash it only while the chat window is not shown.
  Check(MainFlashesForMessages(M::always, false, false, false), "closed chat: main flashes as before");
  Check(!MainFlashesForMessages(M::always, false, true, false), "shown chat: main does not flash");
}
void CheckSplitBadgeAndFlash() {
  using Flash = TaskbarAttentionState::Flash;
  std::vector<bool> marks;
  std::vector<Flash> flashes;
  TaskbarAttentionState state([&](bool value) { marks.push_back(value); },
      [&](Flash value) { flashes.push_back(value); });
  // Unread messages only, chat window shown: badge without a main flash.
  state.Set(true, false, false, true, false);
  // The flash was already stopped: nothing to change, only the badge appears.
  Check(marks.size() == 1 && marks.back() && flashes.empty(),
      "badge stays while the main window does not flash");
  state.Set(true, true, false, true, false);
  Check(marks.size() == 1 && flashes.back() == Flash::continuous, "other work still flashes main");
  state.Set(false, false, false, true, false);
  Check(!marks.back() && flashes.back() == Flash::stop);
}
void CheckGlobalQuiet() {
  TaskbarAttentionInput input;
  input.pending = input.flash_pending = input.messages_pending = true;
  Check(input.ShowBadge() && input.FlashMain(false, false));
  input.quiet = true;
  Check(!input.ShowBadge(), "quiet hides the persistent badge");
  Check(!input.FlashMain(false, false), "quiet blocks both main flash inputs");
  input.quiet = false;
  // Flutter preserves pending and sends only newly admitted flash work.
  input.flash_pending = input.messages_pending = false;
  Check(input.ShowBadge() && !input.FlashMain(false, false),
      "unread badge returns without flashing");
  input.messages_pending = true;
  Check(input.FlashMain(false, false), "new messages still flash");
}
void CheckQuietRetriesFailedOverlayClear() {
  HWND window = CreateWindowExW(WS_EX_TOOLWINDOW, L"STATIC", L"Overlay fixture",
      WS_POPUP | WS_DISABLED, 0, 0, 1, 1, nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
  Check(window != nullptr);
  {
    int clears = 0;
    bool marked = false;
    TaskbarAttention attention(window, [&](HWND target, HICON icon) {
      Check(target == window);
      if (!icon && ++clears < 3) return false;
      marked = icon != nullptr;
      return true;
    });
    TaskbarAttentionInput input;
    input.pending = true;
    attention.Set(input);
    Check(marked);
    input.quiet = true;
    attention.Set(input);
    Check(clears == 1 && marked, "first clear fails");
    Check(KillTimer(window, taskbar_attention_detail::kAttentionTimer),
        "failed clear keeps the native retry timer armed");
    Check(SetTimer(window, taskbar_attention_detail::kAttentionTimer, 1000, nullptr) != 0);
    attention.HandleMessage(WM_TIMER, taskbar_attention_detail::kAttentionTimer);
    Check(clears == 2 && marked, "quiet retries a second failure");
    attention.HandleMessage(WM_TIMER, taskbar_attention_detail::kAttentionTimer);
    Check(clears == 3 && !marked, "quiet retries until the badge clears");
    Check(!KillTimer(window, taskbar_attention_detail::kAttentionTimer),
        "successful clear disarms the retry timer");
    attention.HandleMessage(WM_TIMER, taskbar_attention_detail::kAttentionTimer);
    Check(clears == 3, "a successful clear stops retries");
  }
  DestroyWindow(window);
}
void CheckChatWindowAdapter() {
  HWND main = CreateWindowExW(WS_EX_TOOLWINDOW, L"STATIC", L"Main fixture",
      WS_POPUP | WS_DISABLED, 0, 0, 1, 1, nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
  HWND chat = CreateWindowExW(WS_EX_TOOLWINDOW, L"STATIC", L"Chat fixture",
      WS_POPUP | WS_DISABLED, 0, 0, 1, 1, nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
  Check(main && chat);
  HWND foreground = GetForegroundWindow();
  {
    TaskbarAttention attention(main);
    TaskbarAttentionInput input;
    input.pending = input.messages_pending = true;
    for (const auto mode : {ChatFlashMode::always, ChatFlashMode::minimized, ChatFlashMode::never}) {
      input.mode = mode;
      attention.Set(input);
      TaskbarAttention::SetChatWindow(chat);  // registered but hidden
      attention.MessageArrived();
      TaskbarAttention::SetChatWindow(nullptr);
      attention.MessageArrived();
    }
    input.quiet = true;
    attention.Set(input);
    attention.MessageArrived();
    // Startup flash (R1 P2-1): state is kept while suspended, the chat window
    // may be registered meanwhile, and resuming applies it without faults.
    attention.SetSuspended(true);
    input.quiet = false;
    attention.Set(input);
    TaskbarAttention::SetChatWindow(chat);
    attention.MessageArrived();
    TaskbarAttention::SetChatWindow(nullptr);
    attention.SetSuspended(false);
    attention.Set(false, true);
  }
  // A destroyed attention leaves the registry safe to use.
  TaskbarAttention::SetChatWindow(chat);
  TaskbarAttention::SetChatWindow(nullptr);
  Check(GetForegroundWindow() == foreground && !IsWindowVisible(main) && !IsWindowVisible(chat),
      "the adapter never shows or focuses either window");
  DestroyWindow(chat);
  DestroyWindow(main);
}
int RunChecks() {
  CheckUnreadPixels();
  CheckChatFlashRules();
  CheckSplitBadgeAndFlash();
  CheckGlobalQuiet();
  CheckQuietRetriesFailedOverlayClear();
  using Flash = TaskbarAttentionState::Flash;
  std::vector<bool> marks;
  std::vector<Flash> flashes;
  TaskbarAttentionState state([&](bool value) { marks.push_back(value); },
      [&](Flash value) { flashes.push_back(value); });
  state.Set(true, false, true);
  Check(marks.size() == 1 && marks.back() && flashes.back() == Flash::continuous);
  for (int i = 0; i < 100; ++i) state.Set(true, false, true);
  Check(marks.size() == 1 && flashes.size() == 1); // Burst/timer does not restart.
  state.Set(true, false, false);
  Check(marks.size() == 1 && flashes.back() == Flash::stop); // Focus keeps badge.
  state.Set(true, false, true);
  Check(marks.size() == 1 && flashes.back() == Flash::continuous); // Still unread.
  state.Set(true, true, true);
  Check(marks.back() && flashes.back() == Flash::once);
  state.Set(true, true, true);
  Check(flashes.size() == 4); // Reduced motion not repeated by each poll.
  state.Set(true, true, false, true);
  Check(marks.size() == 2 && marks.back()); // Explorer recreates persistent badge.
  state.Set(false, true, false);
  Check(marks.size() == 3 && !marks.back());
  state.Set(false, true, false);
  Check(marks.size() == 3);
  // Compile/exercise the actual adapter only against an invisible tool HWND,
  // never the acceptance client's window or real taskbar button.
  CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  HWND window = CreateWindowExW(WS_EX_TOOLWINDOW, L"STATIC", L"Taskbar fixture",
      WS_POPUP | WS_DISABLED, 0, 0, 1, 1, nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
  Check(window != nullptr);
  HWND foreground = GetForegroundWindow();
  {
    TaskbarAttention attention(window);
    attention.Set(true, false);
    attention.HandleMessage(RegisterWindowMessageW(L"TaskbarButtonCreated"), 0);
    attention.Set(false, true);
  }
  Check(GetForegroundWindow() == foreground && !IsWindowVisible(window));
  DestroyWindow(window);
  CheckChatWindowAdapter();
  CoUninitialize();
  std::cout << "PASS persistent attention, focus/read separation, coalescing, reduced motion, restore and hidden adapter\n";
  std::cout << "PASS chat window flash rules, split badge and flash, two-window adapter\n";
  return 0;
}
int main() {
  try { return RunChecks(); }
  catch (const std::exception& error) {
    std::cerr << "FAIL " << error.what() << '\n';
    return 1;
  }
}
