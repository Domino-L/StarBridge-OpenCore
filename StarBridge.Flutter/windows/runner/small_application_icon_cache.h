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

// Borrowed HICONs remain alive across subsequent DPI/theme/variant requests. No
// eviction while a Shell consumer or WM_SETICON may still reference one. Bounded
// to four variants x two themes x 241 physical sizes, allocated lazily; all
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
                                                            : default_;
    HICON& icon = icons[(pixels - 16) * 2 + (dark_foreground ? 1 : 0)];
    if (!icon) icon = LoadSmallApplicationIcon(pixels, dark_foreground, variant);
    return icon;
  }

  void Clear() noexcept {
    for (auto* icons : {&default_, &xmas_, &halloween_, &newyear_}) {
      for (auto& icon : *icons) {
        if (icon) DestroyIcon(icon);
        icon = nullptr;
      }
    }
  }

 private:
  std::array<HICON, 482> default_{};
  std::array<HICON, 482> xmas_{};
  std::array<HICON, 482> halloween_{};
  std::array<HICON, 482> newyear_{};
};

#endif
