#ifndef RUNNER_APPLICATION_LIFECYCLE_BRIDGE_H_
#define RUNNER_APPLICATION_LIFECYCLE_BRIDGE_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

#include <functional>
#include <memory>

namespace loading_ui { class Window; }

class ApplicationLifecycleBridge {
 public:
  ApplicationLifecycleBridge(HWND window,
                             flutter::BinaryMessenger* messenger,
                             bool startup_launch,
                             loading_ui::Window* loading = nullptr,
                             bool wait_for_startup_preferences = false,
                             bool restore_maximized = false,
                             std::function<void()> redraw = {});
  ~ApplicationLifecycleBridge();

  ApplicationLifecycleBridge(const ApplicationLifecycleBridge&) = delete;
  ApplicationLifecycleBridge& operator=(const ApplicationLifecycleBridge&) =
      delete;

  void OnFirstFrameReady();
  void OnLoadingHandoffFrame();
  bool RestoreMaximizedPending() const;
  bool HandleCloseRequest() noexcept;
  bool HandleWindowMessage(UINT message,
                           WPARAM wparam,
                           LPARAM lparam) noexcept;
  void Shutdown() noexcept;

 private:
  class Impl;
  std::unique_ptr<Impl> impl_;
};

#endif  // RUNNER_APPLICATION_LIFECYCLE_BRIDGE_H_
