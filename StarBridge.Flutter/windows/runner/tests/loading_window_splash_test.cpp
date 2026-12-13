#include "loading_window_painter.h"
#include <cstdio>

// Compile the real Impl and WndProc. Substitute only rendering and animation
// policy/failure APIs; every HWND stays hidden, including restore operations.
namespace loading_ui {
static bool draw_ok = true;
class SplashPainter {
 public:
  bool InitializeWindow(HWND, UINT, const Scene*) { return true; }
  bool Draw(const Progress&, float, int = 0, int = 0) { return draw_ok; }
  bool Resize(UINT, UINT, UINT) { return true; }
};
}
static bool timer_ok = true;
BOOL SplashSystemParametersInfo(UINT action, UINT param, PVOID value, UINT flags) {
  if (action == SPI_GETCLIENTAREAANIMATION) {
    *static_cast<BOOL*>(value) = TRUE;
    return TRUE;
  }
  return ::SystemParametersInfoW(action, param, value, flags);
}
UINT_PTR SplashSetTimer(HWND hwnd, UINT_PTR id, UINT interval, TIMERPROC callback) {
  return timer_ok ? ::SetTimer(hwnd, id, interval, callback) : 0;
}
BOOL SplashShowWindow(HWND, int) { return FALSE; }
#define Painter SplashPainter
#define SystemParametersInfoW SplashSystemParametersInfo
#define SetTimer SplashSetTimer
#define ShowWindow SplashShowWindow
#include "../loading_window.cpp"
#undef Painter
#undef SystemParametersInfoW
#undef SetTimer
#undef ShowWindow

namespace loading_ui {
struct SplashTestPeer {
  using Impl = Window::Impl;
  static std::unique_ptr<Impl> Create(UINT dpi = 96) {
    auto impl = std::make_unique<Impl>(GetTickCount64(), Language::en, nullptr, std::nullopt);
    impl->dpi_ = dpi;
    WNDCLASSW wc{};
    wc.lpfnWndProc = Impl::WndProc;
    wc.lpszClassName = L"StarBridge.HiddenSplashRegression";
    wc.hInstance = GetModuleHandleW(nullptr);
    RegisterClassW(&wc);
    const auto size = FixedWindowSize(dpi);
    const HWND hwnd = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
        wc.lpszClassName, L"", kWindowStyle, -30000, -30000, size.cx, size.cy,
        nullptr, nullptr, wc.hInstance, impl.get());
    if (!hwnd) return nullptr;
    impl->CreatePainter();
    return impl;
  }
  static void Complete(Impl& impl) { impl.progress_.phase = Phase::complete; }
  static void RenderFailed(Impl& impl) { impl.render_failed_ = true; }
  static void InitialPaintFailed(Impl& impl) { impl.initial_paint_failed_ = true; }
  static void FadeIn(Impl& impl) { impl.fade_in_ = GetTickCount64(); }
  static void EndFade(Impl& impl) {
    impl.fade_out_ = GetTickCount64() - 201;
    SendMessageW(impl.handle(), WM_TIMER, kAnimationTimer, 0);
  }
  static void Dialog(Impl& impl, HWND dialog) { impl.dialog_ = dialog; }
};
}

int main() {
  using namespace loading_ui;
  int failures = 0;
  const auto check = [&](bool ok, const char* name) {
    std::printf("%s|%s\n", ok ? "PASS" : "FAIL", name);
    if (!ok) ++failures;
  };
  check((kWindowStyle & (WS_THICKFRAME | WS_MAXIMIZEBOX)) == 0,
        "style excludes snap/resize and maximize bits");
  check((kWindowStyle & WS_MINIMIZEBOX) != 0, "minimize style retained");
  const UINT dpis[]{96, 120, 144, 192};
  const SIZE expected[]{{360, 400}, {450, 500}, {540, 600}, {720, 800}};
  const HWND foreground = GetForegroundWindow();
  for (size_t i = 0; i < std::size(dpis); ++i) {
    const auto size = FixedWindowSize(dpis[i]);
    std::printf("DPI|%u|%ldx%ld\n", dpis[i], size.cx, size.cy);
    check(size.cx == expected[i].cx && size.cy == expected[i].cy, "DPI fixed dimensions");
    auto impl = SplashTestPeer::Create(dpis[i]);
    check(impl != nullptr, "create real hidden splash WndProc");
    if (!impl) return 2;
    const HWND hwnd = impl->handle();
    const auto fixed = [&]() {
      RECT rect{};
      return GetWindowRect(hwnd, &rect) && rect.right - rect.left == size.cx &&
          rect.bottom - rect.top == size.cy;
    };
    SetWindowPos(hwnd, nullptr, 0, 0, 2560, 1392,
        SWP_NOMOVE | SWP_NOACTIVATE | SWP_NOZORDER);
    check(fixed(), "oversized SetWindowPos constrained");
    SetWindowPos(hwnd, nullptr, 0, 0, 1, 1,
        SWP_NOMOVE | SWP_NOACTIVATE | SWP_NOZORDER);
    check(fixed(), "undersized SetWindowPos constrained");
    SendMessageW(hwnd, WM_SYSCOMMAND, SC_MAXIMIZE, 0);
    check(fixed() && !IsZoomed(hwnd), "SC_MAXIMIZE rejected");
    // Inject the state ShowWindow(SW_MAXIMIZE) would set without revealing it.
    SetWindowLongPtrW(hwnd, GWL_STYLE, GetWindowLongPtrW(hwnd, GWL_STYLE) | WS_MAXIMIZE);
    SendMessageW(hwnd, WM_SIZE, SIZE_MAXIMIZED, MAKELPARAM(2560, 1392));
    check(fixed() && !IsZoomed(hwnd), "maximized state restored to fixed normal size");
    MINMAXINFO limits{};
    SendMessageW(hwnd, WM_GETMINMAXINFO, 0, reinterpret_cast<LPARAM>(&limits));
    check(limits.ptMinTrackSize.x == size.cx && limits.ptMaxTrackSize.y == size.cy,
          "track limits fixed at current DPI");
    SetWindowLongPtrW(hwnd, GWL_STYLE, GetWindowLongPtrW(hwnd, GWL_STYLE) | WS_MINIMIZE);
    SendMessageW(hwnd, WM_SIZE, SIZE_MINIMIZED, 0);
    check(IsIconic(hwnd) != FALSE, "minimized state preserved");
    SetWindowLongPtrW(hwnd, GWL_STYLE, GetWindowLongPtrW(hwnd, GWL_STYLE) &
        ~static_cast<LONG_PTR>(WS_MINIMIZE));
    SendMessageW(hwnd, WM_SIZE, SIZE_RESTORED, MAKELPARAM(size.cx, size.cy));
    check(fixed(), "restore retains fixed dimensions");
    check((GetWindowLongPtrW(hwnd, GWL_STYLE) & (WS_THICKFRAME | WS_MAXIMIZEBOX)) == 0,
          "actual HWND style excludes snap and maximize");
    check(!IsWindowVisible(hwnd), "all sizing operations remain hidden");
  }
  const auto dismiss_case = [&](const char* name, auto arrange, auto finish) {
    draw_ok = true;
    timer_ok = true;
    auto impl = SplashTestPeer::Create();
    check(impl != nullptr, "create dismiss fixture");
    if (!impl) return;
    const HWND hwnd = impl->handle();
    arrange(*impl);
    impl->Dismiss();
    finish(*impl);
    check(!IsWindow(hwnd), name);
  };
  const auto done = [](auto&) {};
  dismiss_case("dismiss destroys already maximized HWND", [](auto& impl) {
    const HWND hwnd = impl.handle();
    SetWindowLongPtrW(hwnd, GWL_STYLE, GetWindowLongPtrW(hwnd, GWL_STYLE) | WS_MAXIMIZE);
  }, done);
  dismiss_case("dismiss destroys minimized HWND", [](auto& impl) {
    const HWND hwnd = impl.handle();
    SetWindowLongPtrW(hwnd, GWL_STYLE, GetWindowLongPtrW(hwnd, GWL_STYLE) | WS_MINIMIZE);
  }, done);
  dismiss_case("dismiss destroys on final draw failure", [](auto& impl) {
    SplashTestPeer::Complete(impl);
    draw_ok = false;
  }, done);
  dismiss_case("dismiss destroys after rendering unavailable", [](auto& impl) {
    SplashTestPeer::RenderFailed(impl);
  }, done);
  dismiss_case("dismiss destroys after initial paint failure", [](auto& impl) {
    SplashTestPeer::InitialPaintFailed(impl);
  }, done);
  dismiss_case("dismiss destroys on timer failure during fade in", [](auto& impl) {
    SplashTestPeer::FadeIn(impl);
    timer_ok = false;
  }, done);
  dismiss_case("dismiss fade completes with DestroyWindow", done, [](auto& impl) {
    SplashTestPeer::EndFade(impl);
  });
  dismiss_case("paint failure during fade destroys HWND", done, [](auto& impl) {
    draw_ok = false;
    SendMessageW(impl.handle(), WM_PAINT, 0, 0);
  });
  dismiss_case("repeated dismiss destroys fading HWND", done, [](auto& impl) {
    impl.Dismiss();
  });
  HWND dialog = nullptr;
  dismiss_case("dismiss destroys owner without waiting for modal loop", [&](auto& impl) {
    dialog = CreateWindowExW(WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW, L"STATIC", L"",
        WS_POPUP, -30000, -30000, 10, 10, impl.handle(), nullptr,
        GetModuleHandleW(nullptr), nullptr);
    check(dialog && !IsWindowVisible(dialog), "hidden owned dialog stand-in");
    SplashTestPeer::Dialog(impl, dialog);
  }, done);
  check(!IsWindow(dialog), "owner destruction retires owned dialog");
  check(GetForegroundWindow() == foreground, "fixture never changes foreground");
  MSG quit{};
  while (PeekMessageW(&quit, nullptr, WM_QUIT, WM_QUIT, PM_REMOVE)) {}
  std::printf("SUMMARY|%d failures\n", failures);
  return failures ? 1 : 0;
}
