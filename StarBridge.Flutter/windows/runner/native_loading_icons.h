#pragma once
#include "native_holiday_preferences.h"

namespace native_holiday {
class LoadingIcons {
 public:
  ~LoadingIcons() { Reset(); }
  void Reset() noexcept {
    if (big_) DestroyIcon(big_);
    big_ = nullptr;
  }
  // The window can outlive a date boundary or a time-zone change: re-resolve then.
  void Refresh() noexcept {
#ifdef STARBRIDGE_NATIVE_HOLIDAY_TEST
    holiday_ = nullptr;
#else
    holiday_ = ResolveNativeHoliday(ReadHolidayAppearance());
#endif
  }
  SmallIconVariant variant() const noexcept {
    return holiday_ ? holiday_->icon : SmallIconVariant::kDefault;
  }
  void UpdateBig(HWND window, UINT dpi) noexcept {
    // Default look: nothing to do unless a holiday icon was set earlier; then restore it.
    if (variant() == SmallIconVariant::kDefault && !big_) return;
    const auto next = LoadSmallApplicationIcon(GetSystemMetricsForDpi(SM_CXICON, dpi),
        SmallIconUsesDarkForeground(), variant());
    if (!next) return;
    SendMessageW(window, WM_SETICON, ICON_BIG, reinterpret_cast<LPARAM>(next));
    if (big_) DestroyIcon(big_);
    big_ = next;
  }
 private:
  HICON big_ = nullptr;
  const Holiday* holiday_ = StartupHoliday();
};
}  // namespace native_holiday
