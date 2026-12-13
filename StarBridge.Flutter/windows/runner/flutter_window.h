#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>
#include <optional>

#include "frame_pressure_channel.h"
#include "main_window_placement.h"
#include "small_application_icon.h"
#include "win32_window.h"
#include "main_window_activation.h"

class NativeHostBridge;
class ApplicationLifecycleBridge;
class HangarBrowserBridge;
class OverlayEditorWindow;
class MenuOverlayBridge;
class FriendsWindowBridge;
class RsiToolNoticeReceipt;
namespace loading_ui { class Window; }

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  FlutterWindow(const flutter::DartProject& project, bool startup_launch,
                loading_ui::Window* loading = nullptr,
                bool wait_for_startup_preferences = false,
                std::optional<main_placement::Placement> placement = {});
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  static LRESULT CALLBACK FlutterViewWindowProc(HWND window,
                                                UINT const message,
                                                WPARAM const wparam,
                                                LPARAM const lparam) noexcept;

  std::optional<LRESULT> GetResizeHitTest(LPARAM const lparam) noexcept;
  void NotifyWindowStateChanged();
  void ObserveMainInput(UINT message, WPARAM wparam);
  // Swaps the large (Alt+Tab) icon with the variant; default restores the
  // window-class icon. The small icon follows via the variant-changed message.
  void ApplyBigIconVariant(SmallIconVariant variant) noexcept;

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      window_chrome_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      gameplay_files_channel_;
  std::unique_ptr<frame_pressure::Channel> frame_pressure_channel_;
  std::unique_ptr<NativeHostBridge> native_host_bridge_;
  std::unique_ptr<RsiToolNoticeReceipt> rsi_tool_notice_receipt_;
  std::unique_ptr<HangarBrowserBridge> hangar_browser_bridge_;
  std::unique_ptr<OverlayEditorWindow> overlay_editor_window_;
  std::unique_ptr<FriendsWindowBridge> friends_window_bridge_;
  std::unique_ptr<FriendsWindowBridge> messages_window_bridge_;
  std::unique_ptr<FriendsWindowBridge> notifications_window_bridge_;
#ifdef STARBRIDGE_ENABLE_MENU_OVERLAY
  std::unique_ptr<MenuOverlayBridge> menu_overlay_bridge_;
#endif
  std::unique_ptr<ApplicationLifecycleBridge> application_lifecycle_bridge_;
  bool startup_launch_ = false;
  std::optional<bool> video_playback_supported_;
  loading_ui::Window* loading_ = nullptr;
  bool wait_for_startup_preferences_ = false;
  std::optional<main_placement::Placement> placement_;
  bool main_window_shown_ = false;
  bool early_open_requested_ = false;
  main_window_activation::FirstInput first_input_;
  std::optional<bool> last_is_maximized_;
  HWND flutter_view_handle_ = nullptr;
  WNDPROC flutter_view_window_proc_ = nullptr;
  HICON big_variant_icon_ = nullptr;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
