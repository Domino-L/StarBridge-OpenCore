#ifndef STARBRIDGE_DRAFT_EXIT_NOTICE_H_
#define STARBRIDGE_DRAFT_EXIT_NOTICE_H_
#include <windows.h>
#include <cstdint>
#include <functional>
#include <utility>

// Modeless and native: remains usable even when an engine never replies. All
// controls belong to this process; closing the notice cancels this exit.
class DraftExitNotice {
 public:
  ~DraftExitNotice() { Hide(); }
  void Hide() {
    if (window_) DestroyWindow(window_);
    window_ = nullptr;
  }
  void Show(HWND owner, uint64_t epoch, int language, bool failed,
            std::function<void(uint64_t, bool)> choose) {
    Hide();
    epoch_ = epoch; choose_ = std::move(choose);
    WNDCLASSW wc{};
    wc.lpfnWndProc = Proc; wc.hInstance = GetModuleHandleW(nullptr);
    wc.lpszClassName = L"StarBridge.DraftExitNotice";
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    wc.hbrBackground = reinterpret_cast<HBRUSH>(COLOR_WINDOW + 1);
    RegisterClassW(&wc);
    const wchar_t* titles[]{L"保存草稿", L"儲存草稿", L"Saving drafts"};
    const wchar_t* waiting[]{
      L"正在保存草稿…\n保存完成后会自动退出。",
      L"正在儲存草稿…\n儲存完成後會自動結束。",
      L"Saving drafts…\nThe app will exit when saving finishes."};
    const wchar_t* failures[]{
      L"草稿未能保存。\n请重试，或选择仍然退出。",
      L"草稿未能儲存。\n請重試，或選擇仍然結束。",
      L"Drafts could not be saved.\nPlease retry, or choose Quit anyway."};
    const wchar_t* quit[]{L"仍然退出", L"仍然結束", L"Quit anyway"};
    const wchar_t* cancel[]{L"取消退出", L"取消結束", L"Cancel exit"};
    if (language < 0 || language > 2) language = 2;
    const UINT dpi = GetDpiForWindow(owner);
    auto scale = [dpi](int n) { return MulDiv(n, dpi ? dpi : 96, 96); };
    RECT bounds{}; GetWindowRect(owner, &bounds);
    window_ = CreateWindowExW(WS_EX_DLGMODALFRAME, wc.lpszClassName,
      titles[language], WS_CAPTION | WS_SYSMENU,
      bounds.left + scale(40), bounds.top + scale(60), scale(480), scale(205),
      owner, nullptr, wc.hInstance, this);
    if (!window_) return;  // Never turn a rendering failure into exit approval.
    CreateWindowExW(0, L"STATIC", failed ? failures[language] : waiting[language],
      WS_CHILD | WS_VISIBLE, scale(24), scale(20), scale(420), scale(65),
      window_, nullptr, wc.hInstance, nullptr);
    CreateWindowExW(0, L"BUTTON", quit[language], WS_CHILD | WS_VISIBLE | WS_TABSTOP,
      scale(170), scale(108), scale(130), scale(30), window_,
      reinterpret_cast<HMENU>(1), wc.hInstance, nullptr);
    CreateWindowExW(0, L"BUTTON", cancel[language], WS_CHILD | WS_VISIBLE | WS_TABSTOP,
      scale(310), scale(108), scale(130), scale(30), window_,
      reinterpret_cast<HMENU>(2), wc.hInstance, nullptr);
    ShowWindow(window_, SW_SHOWNORMAL);
    SetForegroundWindow(window_);
  }
 private:
  static LRESULT CALLBACK Proc(HWND window, UINT message, WPARAM w, LPARAM l) {
    auto* self = reinterpret_cast<DraftExitNotice*>(GetWindowLongPtrW(window, GWLP_USERDATA));
    if (message == WM_NCCREATE) {
      self = static_cast<DraftExitNotice*>(reinterpret_cast<CREATESTRUCTW*>(l)->lpCreateParams);
      SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
    }
    if (self && (message == WM_CLOSE ||
        (message == WM_COMMAND && (LOWORD(w) == 1 || LOWORD(w) == 2)))) {
      const auto epoch = self->epoch_;
      auto choose = self->choose_;
      const bool force = message == WM_COMMAND && LOWORD(w) == 1;
      self->Hide();
      if (choose) choose(epoch, force);
      return 0;
    }
    return DefWindowProcW(window, message, w, l);
  }
  HWND window_ = nullptr;
  uint64_t epoch_ = 0;
  std::function<void(uint64_t, bool)> choose_;
};
#endif
