#include "win32_window.h"
#include "native_holiday_preferences.h"
// Substitute only the loading owner's startup input, after the real calendar
// and preferences headers are parsed. No user preferences, clock or environment
// are read; the LoadingIcons implementation itself remains the production one.
namespace native_holiday {
const Holiday* loading_test_holiday = nullptr;
inline const Holiday* TestStartupHoliday() noexcept { return loading_test_holiday; }
}
#define StartupHoliday TestStartupHoliday
#include "native_loading_icons.h"
#undef StartupHoliday
#include "native_window_icon_mirror.h"

#include <cstdio>
#include <algorithm>
#include <vector>

UINT FlutterDesktopGetDpiForMonitor(HMONITOR) { return 96; }
UINT FlutterDesktopGetDpiForHWND(HWND) { return 96; }

namespace {
int checks = 0, failures = 0, reads = 0;
SmallIconTheme theme{false, true, 1};
SmallIconTheme ReadTheme() { ++reads; return theme; }
void Check(bool ok, const char* name) {
  ++checks;
  if (!ok) ++failures;
  std::printf("%s|%s\n", ok ? "PASS" : "FAIL", name);
}
// Every message in this test goes to windows the test created itself.
LRESULT Send(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
  return SendMessageW(window, message, wparam, lparam);
}
HICON Query(HWND window, WPARAM kind) {
  return reinterpret_cast<HICON>(Send(window, WM_GETICON, kind, 96));
}
bool Alive(HICON icon) {
  ICONINFO info{};
  if (!icon || !GetIconInfo(icon, &info)) return false;
  if (info.hbmColor) DeleteObject(info.hbmColor);
  if (info.hbmMask) DeleteObject(info.hbmMask);
  return true;
}
int Pixels(HICON icon) {
  ICONINFO info{};
  if (!icon || !GetIconInfo(icon, &info)) return 0;
  BITMAP bitmap{};
  GetObjectW(info.hbmColor ? info.hbmColor : info.hbmMask, sizeof(bitmap), &bitmap);
  if (info.hbmColor) DeleteObject(info.hbmColor);
  if (info.hbmMask) DeleteObject(info.hbmMask);
  return bitmap.bmWidth;
}
std::vector<DWORD> Render(HICON icon, int size) {
  std::vector<DWORD> pixels(static_cast<size_t>(size) * size);
  HDC dc = CreateCompatibleDC(nullptr);
  BITMAPINFO info{};
  info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  info.bmiHeader.biWidth = size;
  info.bmiHeader.biHeight = -size;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  info.bmiHeader.biCompression = BI_RGB;
  void* bits = nullptr;
  HBITMAP bitmap = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
  if (!dc || !bitmap || !bits) {
    Check(false, "render-fixture-allocation");
    if (bitmap) DeleteObject(bitmap);
    if (dc) DeleteDC(dc);
    return {};
  }
  auto previous = SelectObject(dc, bitmap);
  std::fill_n(static_cast<DWORD*>(bits), pixels.size(), 0x00808080);
  Check(DrawIconEx(dc, 0, 0, icon, size, size, 0, nullptr, DI_NORMAL) != FALSE,
        "render-resource");
  GdiFlush();
  std::copy_n(static_cast<DWORD*>(bits), pixels.size(), pixels.begin());
  SelectObject(dc, previous);
  DeleteObject(bitmap);
  DeleteDC(dc);
  return pixels;
}
bool Matches(HICON icon, int resource, int size) {
  const auto expected = reinterpret_cast<HICON>(LoadImageW(
      GetModuleHandleW(nullptr), MAKEINTRESOURCEW(resource), IMAGE_ICON,
      size, size, LR_DEFAULTCOLOR));
  const bool same = icon && expected && Render(icon, size) == Render(expected, size);
  if (expected) DestroyIcon(expected);
  return same;
}
bool Mirrors(HWND owner, HWND popup, WPARAM kind, int metric) {
  UINT dpi = GetDpiForWindow(popup);
  if (!dpi) dpi = 96;
  const auto source = reinterpret_cast<HICON>(Send(owner, WM_GETICON, kind, dpi));
  const int size = GetSystemMetricsForDpi(metric, dpi);
  const auto expected = reinterpret_cast<HICON>(CopyImage(source, IMAGE_ICON, size, size, 0));
  const auto actual = Query(popup, kind);
  const bool same = actual && expected && Render(actual, size) == Render(expected, size);
  if (expected) DestroyIcon(expected);
  return same;
}
class TestWindow : public Win32Window {
 public:
  int tray_updates = 0;
 protected:
  LRESULT MessageHandler(HWND window, UINT message, WPARAM wparam,
                         LPARAM lparam) noexcept override {
    // The lifecycle bridge calls this same dispatch helper. No real tray entry.
    RefreshTrayApplicationIconForMessage(message, true, [this] { ++tray_updates; });
    return Win32Window::MessageHandler(window, message, wparam, lparam);
  }
};
LRESULT CALLBACK Popup(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
  if (IsSmallIconThemeMessage(message)) {
    auto* mirror = reinterpret_cast<NativeWindowIconMirror*>(
        GetWindowLongPtrW(window, GWLP_USERDATA));
    if (mirror) mirror->Refresh();
  }
  return DefWindowProcW(window, message, wparam, lparam);
}
}

int main() {
  SmallIconThemeReaderSlot() = ReadTheme;
  RefreshSmallIconTheme();
  const SmallIconVariant variants[] = {SmallIconVariant::kDefault,
      SmallIconVariant::kXmas, SmallIconVariant::kHalloween, SmallIconVariant::kNewYear};
  const int resources[][2] = {
      {IDI_APP_ICON_DARK_SURFACE, IDI_APP_ICON_LIGHT_SURFACE},
      {IDI_APP_ICON_XMAS_DARK_SURFACE, IDI_APP_ICON_XMAS_LIGHT_SURFACE},
      {IDI_APP_ICON_HALLOWEEN_DARK_SURFACE, IDI_APP_ICON_HALLOWEEN_LIGHT_SURFACE},
      {IDI_APP_ICON_NEWYEAR_DARK_SURFACE, IDI_APP_ICON_NEWYEAR_LIGHT_SURFACE}};
  for (int v = 0; v < 4; ++v) {
    for (int contrast : {0, 1}) {
      for (int system_light : {0, 1}) {
        for (int background_light : {0, 1}) {
          theme = {contrast != 0, background_light != 0, system_light};
          const bool dark = SmallIconUsesDarkForeground(ReadTheme);
          const int expected = contrast ? background_light : system_light;
          Check(dark == (expected != 0), "injected-theme-and-high-contrast-rule");
          Check(SmallIconResource(variants[v], dark) == resources[v][expected],
                "variant-theme-high-contrast-resource-matrix");
        }
      }
    }
  }
  for (bool light : {false, true}) {
    theme = {false, light, -1};
    Check(SmallIconUsesDarkForeground(ReadTheme) == light, "missing-registry-fallback");
  }
  theme = {false, true, 1};
  RefreshSmallIconTheme();
  TestWindow owner;
  Check(owner.Create(L"Hidden themed icons", {0, 0}, {900, 620}), "create-hidden-owner");
  const HWND hwnd = owner.GetHandle();
  if (!hwnd) return 1;
  WNDCLASSW cls{};
  cls.lpfnWndProc = Popup;
  cls.lpszClassName = L"StarBridge.HiddenThemeMirror";
  RegisterClassW(&cls);
  const HWND popup = CreateWindowW(cls.lpszClassName, L"", 0, 0, 0, 10, 10,
                                  nullptr, nullptr, nullptr, nullptr);
  NativeWindowIconMirror mirror;
  SetWindowLongPtrW(popup, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(&mirror));
  mirror.Attach(hwnd, popup);
  Check(popup && !IsWindowVisible(hwnd) && !IsWindowVisible(popup), "all-windows-hidden");
  for (int light : {0, 1}) {
    for (int from = 0; from < 4; ++from) {
      for (int to = 0; to < 4; ++to) {
        std::printf("CASE|variant-only light=%d from=%d to=%d\n", light, from, to);
        theme = {false, true, light};
        SetSmallIconVariant(variants[from]);
        Send(hwnd, SmallIconVariantChangedMessage(), 0, 0);
        const auto old_big = Query(hwnd, ICON_BIG);
        const auto old_small = Query(hwnd, ICON_SMALL);
        const auto old_mirror_big = Query(popup, ICON_BIG);
        const auto old_mirror_small = Query(popup, ICON_SMALL);
        const int tray_before = owner.tray_updates;
        SetSmallIconVariant(variants[to]);
        // User toggle and calendar rollover use this message without a theme
        // notification. Assert before sending any WM_SETTINGCHANGE.
        Send(hwnd, SmallIconVariantChangedMessage(), 0, 0);
        Check(owner.tray_updates == tray_before + 1, "variant-only-tray-refresh");
        Check(Matches(Query(hwnd, ICON_BIG), SmallIconResource(variants[to], light != 0),
                      Pixels(Query(hwnd, ICON_BIG))), "variant-only-owner-big");
        Check(Matches(Query(hwnd, ICON_SMALL), SmallIconResource(variants[to], light != 0),
                      24), "variant-only-owner-small");
        Check(Mirrors(hwnd, popup, ICON_BIG, SM_CXICON), "variant-only-mirror-big");
        Check(Mirrors(hwnd, popup, ICON_SMALL, SM_CXSMICON), "variant-only-mirror-small");
        Check(!Alive(old_mirror_big) && !Alive(old_mirror_small),
              "variant-only-old-mirror-handles-destroyed");
        if (from != to) {
          Check(!Alive(old_big), "variant-only-old-big-destroyed");
        } else {
          Check(Query(hwnd, ICON_BIG) == old_big, "same-variant-reuses-big");
        }
        // WM_GETICON returns borrowed small-cache handles. Their documented
        // lifetime spans variant changes; retire them on the theme flip below.
        Check(Alive(old_small), "variant-only-borrowed-small-stays-alive");
        const auto variant_big = Query(hwnd, ICON_BIG);
        const auto variant_small = Query(hwnd, ICON_SMALL);
        const auto variant_mirror_big = Query(popup, ICON_BIG);
        const auto variant_mirror_small = Query(popup, ICON_SMALL);
        theme.system_uses_light_theme = 1 - light;
        const int flip_tray_before = owner.tray_updates;
        Send(hwnd, WM_SETTINGCHANGE, 0, reinterpret_cast<LPARAM>(L"ImmersiveColorSet"));
        Check(owner.tray_updates == flip_tray_before + 1, "after-variant-theme-tray-refresh");
        Check(Matches(Query(hwnd, ICON_BIG), SmallIconResource(variants[to], light == 0),
                      Pixels(Query(hwnd, ICON_BIG))), "after-variant-theme-owner-big");
        Check(Matches(Query(hwnd, ICON_SMALL), SmallIconResource(variants[to], light == 0),
                      24), "after-variant-theme-owner-small");
        Check(Mirrors(hwnd, popup, ICON_BIG, SM_CXICON), "after-variant-theme-mirror-big");
        Check(Mirrors(hwnd, popup, ICON_SMALL, SM_CXSMICON), "after-variant-theme-mirror-small");
        Check(!Alive(variant_big) && !Alive(variant_small) && !Alive(old_small),
              "after-variant-theme-old-owner-handles-destroyed");
        Check(!Alive(variant_mirror_big) && !Alive(variant_mirror_small),
              "after-variant-theme-old-mirror-handles-destroyed");
      }
    }
  }
  for (int v = 0; v < 4; ++v) {
    SetSmallIconVariant(variants[v]);
    Send(hwnd, SmallIconVariantChangedMessage(), 0, 0);
    for (int light : {1, 0, 1}) {
      const auto old_big = Query(hwnd, ICON_BIG);
      const auto old_small = Query(hwnd, ICON_SMALL);
      const bool changed = theme.system_uses_light_theme != light;
      theme = {false, true, light};
      const int tray_before = owner.tray_updates;
      Send(hwnd, WM_SETTINGCHANGE, 0,
                   reinterpret_cast<LPARAM>(L"ImmersiveColorSet"));
      Check(owner.tray_updates == tray_before + 1, "live-switch-dispatches-tray-refresh");
      Check(Matches(Query(hwnd, ICON_BIG), resources[v][light],
                    Pixels(Query(hwnd, ICON_BIG))),
            "big-icon-explicit-and-themed-including-default");
      Check(Matches(Query(hwnd, ICON_SMALL), resources[v][light], 24),
            "small-icon-themed");
      Check(Mirrors(hwnd, popup, ICON_BIG, SM_CXICON),
            "standalone-big-icon-follows-owner");
      Check(Mirrors(hwnd, popup, ICON_SMALL, SM_CXSMICON),
            "standalone-small-icon-follows-owner");
      if (changed) {
        Check(!Alive(old_big), "old-big-icon-destroyed");
        Check(!Alive(old_small), "old-small-cache-retired");
      }
      const int reads_before = reads;
      for (int i = 0; i < 1000; ++i) {
        Query(hwnd, ICON_SMALL);
        Query(hwnd, ICON_BIG);
        SmallIconUsesDarkForeground();
      }
      Check(reads == reads_before, "queries-do-not-read-theme");
      const auto big = Query(hwnd, ICON_BIG);
      const auto small_icon = Query(hwnd, ICON_SMALL);
      Send(hwnd, WM_THEMECHANGED, 0, 0);
      Send(hwnd, WM_DWMCOLORIZATIONCOLORCHANGED, 0, 0);
      Check(Query(hwnd, ICON_BIG) == big && Query(hwnd, ICON_SMALL) == small_icon,
            "unchanged-theme-reuses-handles");
    }
  }
  int tray_calls = 0;
  RefreshTrayApplicationIconForMessage(WM_SETTINGCHANGE, false, [&] { ++tray_calls; });
  RefreshTrayApplicationIconForMessage(WM_NULL, true, [&] { ++tray_calls; });
  Check(tray_calls == 0, "no-tray-update-without-entry-or-relevant-message");

  const DWORD handles_before = GetGuiResources(GetCurrentProcess(), GR_USEROBJECTS);
  for (int i = 0; i < 100; ++i) {
    theme.system_uses_light_theme = i % 2;
    Send(hwnd, WM_SETTINGCHANGE, 0,
                 reinterpret_cast<LPARAM>(L"ImmersiveColorSet"));
    Query(hwnd, ICON_SMALL);
  }
  Check(GetGuiResources(GetCurrentProcess(), GR_USEROBJECTS) == handles_before,
        "repeated-live-switches-do-not-leak-handles");
  SetSmallIconVariant(SmallIconVariant::kDefault);
  theme = {true, false, 1};
  Send(hwnd, WM_SETTINGCHANGE, 0,
               reinterpret_cast<LPARAM>(L"ImmersiveColorSet"));
  Check(Matches(Query(hwnd, ICON_BIG), IDI_APP_ICON_DARK_SURFACE,
                Pixels(Query(hwnd, ICON_BIG))), "live-high-contrast-overrides-light-taskbar");
  theme = {false, true, 1};
  Send(hwnd, WM_SETTINGCHANGE, 0,
               reinterpret_cast<LPARAM>(L"ImmersiveColorSet"));

  // Production loading-window big-icon owner, with preference/calendar IO disabled.
  native_holiday::LoadingIcons loading;
  loading.UpdateBig(popup, 96);
  Check(Matches(Query(popup, ICON_BIG), IDI_APP_ICON_LIGHT_SURFACE,
                GetSystemMetricsForDpi(SM_CXICON, 96)), "loading-default-big-icon-themed");
  const auto loading_old = Query(popup, ICON_BIG);
  theme.system_uses_light_theme = 0;
  RefreshSmallIconTheme();
  loading.UpdateBig(popup, 96);
  Check(!Alive(loading_old), "loading-replaced-big-icon-destroyed");
  Check(Matches(Query(popup, ICON_BIG), IDI_APP_ICON_DARK_SURFACE,
                GetSystemMetricsForDpi(SM_CXICON, 96)), "loading-live-dark-big-icon");
  Send(popup, WM_SETICON, ICON_BIG, 0);
  loading.Reset();
  // ActiveNativeHoliday accepts civil dates. Inject each table entry's start
  // date, then feed that resolved holiday to the loading owner's startup seam.
  for (const auto& holiday : native_holiday::kHolidays) {
    SYSTEMTIME local{};
    local.wYear = 2026;
    local.wMonth = static_cast<WORD>(holiday.start_month);
    local.wDay = static_cast<WORD>(holiday.start_day);
    if (holiday.lunar) {
      // The lunar season only exists for years in kSpringStarts; 2026 is not one of them.
      const auto& spring = native_holiday::kSpringStarts[0];
      local.wYear = static_cast<WORD>(spring.year);
      local.wMonth = static_cast<WORD>(spring.month);
      local.wDay = static_cast<WORD>(spring.day);
    }
    native_holiday::loading_test_holiday = native_holiday::ActiveNativeHoliday(FILETIME{}, local);
    Check(native_holiday::loading_test_holiday == &holiday, "loading-calendar-start-date");
    for (int light : {0, 1}) {
      std::printf("CASE|loading holiday=%s light=%d\n", holiday.id, light);
      theme = {false, true, light};
      RefreshSmallIconTheme();
      native_holiday::LoadingIcons holiday_loading;
      Check(holiday_loading.variant() == holiday.icon, "loading-calendar-variant");
      holiday_loading.UpdateBig(popup, 96);
      const auto held = Query(popup, ICON_BIG);
      Check(Matches(held, SmallIconResource(holiday.icon, light != 0),
                    GetSystemMetricsForDpi(SM_CXICON, 96)), "loading-holiday-big-themed");
      Send(popup, WM_SETICON, ICON_BIG, 0);
      holiday_loading.Reset();
      Check(!Alive(held), "loading-holiday-big-destroyed");
    }
  }
  native_holiday::loading_test_holiday = nullptr;
  mirror.Reset();
  DestroyWindow(popup);
  const auto held_big = Query(hwnd, ICON_BIG);
  const auto held_small = Query(hwnd, ICON_SMALL);
  owner.Destroy();
  Check(!Alive(held_big) && !Alive(held_small), "destroy-releases-window-icons");
  SetSmallIconVariant(SmallIconVariant::kDefault);
  SmallIconThemeReaderSlot() = ReadSmallIconTheme;
  std::printf("checks=%d failures=%d\n", checks, failures);
  return failures ? 1 : 0;
}
