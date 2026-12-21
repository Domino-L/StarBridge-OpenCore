#pragma once
#include "native_holiday_preferences.h"
#include "small_application_icon_cache.h"

namespace native_holiday {
class LoadingIcons {
 public:
  ~LoadingIcons() { Reset(); }
  void Reset() noexcept {
    big_.Reset();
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
    big_.Update(window, dpi, SmallIconUsesDarkForeground(), variant());
  }
 private:
  BigApplicationIcon big_;
  const Holiday* holiday_ = StartupHoliday();
};
}  // namespace native_holiday
