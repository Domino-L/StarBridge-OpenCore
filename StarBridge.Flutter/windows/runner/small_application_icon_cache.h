#ifndef RUNNER_SMALL_APPLICATION_ICON_CACHE_H_
#define RUNNER_SMALL_APPLICATION_ICON_CACHE_H_

#include <array>
#include "small_application_icon.h"

// Reject pointer-sized/invalid message values before narrowing or multiplying.
inline bool IsSmallIconDpi(LPARAM dpi) noexcept { return dpi >= 48 && dpi <= 1024; }

inline UINT ResolveSmallIconDpi(LPARAM requested, UINT shell, UINT monitor,
                               UINT window) noexcept {
  if (IsSmallIconDpi(requested)) return static_cast<UINT>(requested);
  if (IsSmallIconDpi(shell)) return shell;
  if (IsSmallIconDpi(monitor)) return monitor;
  if (IsSmallIconDpi(window)) return window;
  return 96;
}

// Borrowed HICONs remain alive across subsequent DPI/theme/variant requests.
// The window retires its entire cache after replacing slots on a theme switch;
// ordinary DPI queries never evict a handle. Bounded
// to five variants x two themes x 241 physical sizes, allocated lazily; all
// released with the window.
class SmallApplicationIconCache {
 public:
  SmallApplicationIconCache() = default;
  SmallApplicationIconCache(const SmallApplicationIconCache&) = delete;
  SmallApplicationIconCache& operator=(const SmallApplicationIconCache&) = delete;
  ~SmallApplicationIconCache() { Clear(); }

  HICON Get(UINT dpi, bool dark_foreground) noexcept {
    return Get(dpi, dark_foreground, CurrentSmallIconVariant());
  }

  HICON Get(UINT dpi, bool dark_foreground, SmallIconVariant variant) noexcept {
    int pixels = MulDiv(24, static_cast<int>(ResolveSmallIconDpi(dpi, 0, 0, 0)), 96);
    if (pixels < 16) pixels = 16;
    if (pixels > 256) pixels = 256;
    auto& icons = variant == SmallIconVariant::kXmas           ? xmas_
                  : variant == SmallIconVariant::kHalloween ? halloween_
                  : variant == SmallIconVariant::kNewYear   ? newyear_
                  : variant == SmallIconVariant::kSpring    ? spring_
                                                            : default_;
    HICON& icon = icons[(pixels - 16) * 2 + (dark_foreground ? 1 : 0)];
    if (!icon) icon = LoadSmallApplicationIcon(pixels, dark_foreground, variant);
    return icon;
  }

  void Clear() noexcept {
    for (auto* icons : {&default_, &xmas_, &halloween_, &newyear_, &spring_}) {
      for (auto& icon : *icons) {
        if (icon) DestroyIcon(icon);
        icon = nullptr;
      }
    }
  }

  void Swap(SmallApplicationIconCache& other) noexcept {
    default_.swap(other.default_);
    xmas_.swap(other.xmas_);
    halloween_.swap(other.halloween_);
    newyear_.swap(other.newyear_);
    spring_.swap(other.spring_);
  }

 private:
  std::array<HICON, 482> default_{};
  std::array<HICON, 482> xmas_{};
  std::array<HICON, 482> halloween_{};
  std::array<HICON, 482> newyear_{};
  std::array<HICON, 482> spring_{};
};

// Owns the explicit taskbar/Alt+Tab icon, including the default variant.
class BigApplicationIcon {
 public:
  BigApplicationIcon() = default;
  BigApplicationIcon(const BigApplicationIcon&) = delete;
  BigApplicationIcon& operator=(const BigApplicationIcon&) = delete;
  ~BigApplicationIcon() { Reset(); }

  void Reset() noexcept {
    if (icon_) DestroyIcon(icon_);
    icon_ = nullptr;
  }

  void Update(HWND window, UINT dpi, bool dark, SmallIconVariant variant) noexcept {
    const int pixels = GetSystemMetricsForDpi(SM_CXICON, dpi ? dpi : 96);
    if (icon_ && pixels == pixels_ && dark == dark_ && variant == variant_) return;
    const auto next = LoadSmallApplicationIcon(pixels, dark, variant);
    if (!next) return;
    SendMessageW(window, WM_SETICON, ICON_BIG, reinterpret_cast<LPARAM>(next));
    Reset();
    icon_ = next;
    pixels_ = pixels;
    dark_ = dark;
    variant_ = variant;
  }

 private:
  HICON icon_ = nullptr;
  int pixels_ = 0;
  bool dark_ = false;
  SmallIconVariant variant_ = SmallIconVariant::kDefault;
};

#endif
