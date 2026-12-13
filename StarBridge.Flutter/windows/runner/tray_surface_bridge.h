#ifndef STARBRIDGE_TRAY_SURFACE_BRIDGE_H_
#define STARBRIDGE_TRAY_SURFACE_BRIDGE_H_
#include <flutter/binary_messenger.h>
#include <windows.h>

#include "tray_click_state.h"
#include <functional>
#include <memory>

#include "tray_icon_status.h"

// One auxiliary Flutter view prepared hidden during native startup, before the
// main window becomes interactive. Both engines stay on the platform thread.
// No plugin/Host,
// credentials, application bootstrap or second tray icon is created in it.
class TraySurfaceBridge {
 public:
  // Receives icon and tooltip state when the primary projection changes.
  TraySurfaceBridge(HWND owner, flutter::BinaryMessenger* messenger,
                    std::function<void()> open, std::function<void()> exit,
                    std::function<void()> fallback,
                    std::function<void(const TrayIconStatus&)> status = nullptr);
  ~TraySurfaceBridge();
  // `icon` is the notify icon rectangle when the shell reported it.
  bool Show(POINT anchor, bool keyboard, const RECT* icon = nullptr,
            bool toggle = true);
  TrayLeftClick LeftClickTarget() const noexcept;
  void ConfirmDoubleClick();
  void KeepOpenAfterDoubleClick();
  void FinishDeferredFocusLoss();
  void Hide();
 private:
  class Impl;
  std::unique_ptr<Impl> impl_;
};
#endif
