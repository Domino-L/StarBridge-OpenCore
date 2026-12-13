#pragma once
#include "small_application_icon.h"
#include <commctrl.h>
#pragma comment(lib, "comctl32.lib")

// Observe the owner without changing ownership/z-order or adding a timer.
// Refresh after DefSubclassProc so WM_GETICON sees the updated main icon.
class NativeWindowIconMirror {
 public:
  ~NativeWindowIconMirror() { Reset(); }
  void Attach(HWND owner, HWND window) noexcept {
    Reset();
    owner_ = owner;
    window_ = window;
    if (owner_) SetWindowSubclass(owner_, OwnerProc,
        reinterpret_cast<UINT_PTR>(this), reinterpret_cast<DWORD_PTR>(this));
    Refresh();
  }
  void Reset() noexcept {
    if (owner_) RemoveWindowSubclass(owner_, OwnerProc, reinterpret_cast<UINT_PTR>(this));
    if (IsWindow(window_)) {
      SendMessageW(window_, WM_SETICON, ICON_SMALL, 0);
      SendMessageW(window_, WM_SETICON, ICON_BIG, 0);
    }
    if (small_) DestroyIcon(small_);
    if (big_) DestroyIcon(big_);
    owner_ = window_ = nullptr;
    small_ = big_ = nullptr;
  }
  void Refresh() noexcept {
    if (!IsWindow(owner_) || !IsWindow(window_)) return;
    const UINT dpi = GetDpiForWindow(window_);
    Copy(ICON_SMALL, SM_CXSMICON, dpi ? dpi : 96, small_);
    Copy(ICON_BIG, SM_CXICON, dpi ? dpi : 96, big_);
  }
 private:
  void Copy(WPARAM kind, int metric, UINT dpi, HICON& held) noexcept {
    const LRESULT owned = SendMessageW(owner_, WM_GETICON, kind, dpi);
    auto source = reinterpret_cast<HICON>(owned);
    if (!source) source = reinterpret_cast<HICON>(GetClassLongPtrW(owner_, GCLP_HICON));
    const int size = GetSystemMetricsForDpi(metric, dpi);
    const auto next = reinterpret_cast<HICON>(CopyImage(source, IMAGE_ICON, size, size, 0));
    if (!next) return;
    SendMessageW(window_, WM_SETICON, kind, reinterpret_cast<LPARAM>(next));
    if (held) DestroyIcon(held);
    held = next;
  }
  static LRESULT CALLBACK OwnerProc(HWND window, UINT message, WPARAM wparam,
      LPARAM lparam, UINT_PTR id, DWORD_PTR data) {
    auto* self = reinterpret_cast<NativeWindowIconMirror*>(data);
    const auto result = DefSubclassProc(window, message, wparam, lparam);
    if (IsSmallIconThemeMessage(message))
      SendMessageW(self->window_, SmallIconVariantChangedMessage(), 0, 0);
    if (message == WM_NCDESTROY) {
      RemoveWindowSubclass(window, OwnerProc, id);
      self->owner_ = nullptr;
    }
    return result;
  }
  HWND owner_ = nullptr, window_ = nullptr;
  HICON small_ = nullptr, big_ = nullptr;
};
