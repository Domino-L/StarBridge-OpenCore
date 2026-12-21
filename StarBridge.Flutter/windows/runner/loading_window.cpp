#include "loading_window.h"

#include "loading_window_painter.h"
#include "resource.h"
#include "small_application_icon.h"
#include "native_loading_icons.h"
#include "native_holiday_alarm.h"

#include <commctrl.h>
#include <dwmapi.h>
#include <shellapi.h>
#include <shellscalingapi.h>
#include <windowsx.h>

#include <algorithm>
#include <array>
#include <atomic>
#include <cstring>
#include <future>
#include <iterator>
#include <mutex>
#include <random>
#include <thread>
#include <utility>

#pragma comment(linker, "/manifestdependency:\"type='win32' name='Microsoft.Windows.Common-Controls' version='6.0.0.0' processorArchitecture='*' publicKeyToken='6595b64144ccf1df' language='*'\"")

namespace loading_ui {
namespace {
constexpr UINT_PTR kAnimationTimer = 1;
constexpr UINT kRebuildTarget = WM_APP + 1;
constexpr UINT kDispatchActions = WM_APP + 2;
constexpr UINT kHolidayBoundary = WM_APP + 3;
constexpr int kCopyButton = 100, kFolderButton = 101;

bool Animate() {
  BOOL enabled = TRUE;
  SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &enabled, 0);
  return enabled != FALSE;
}

bool PointIn(D2D1_RECT_F rect, float x, float y) {
  return x >= rect.left && x < rect.right && y >= rect.top && y < rect.bottom;
}

void ApplyFrame(HWND window) {
  const DWM_WINDOW_CORNER_PREFERENCE corner = DWMWCP_ROUND;
  DwmSetWindowAttribute(window, DWMWA_WINDOW_CORNER_PREFERENCE, &corner, sizeof(corner));
  const BOOL dark = TRUE;
  DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark, sizeof(dark));
  const DWMNCRENDERINGPOLICY policy = DWMNCRP_ENABLED;
  DwmSetWindowAttribute(window, DWMWA_NCRENDERING_POLICY, &policy, sizeof(policy));
  const MARGINS margins{1, 1, 1, 1};
  // Keep the DWM shadow/frame extension independently of the sizing style.
  DwmExtendFrameIntoClientArea(window, &margins);
}

void Layer(HWND window, BYTE alpha) {
  auto style = GetWindowLongPtrW(window, GWL_EXSTYLE);
  if (alpha < 255) {
    if (!(style & WS_EX_LAYERED))
      SetWindowLongPtrW(window, GWL_EXSTYLE, style | WS_EX_LAYERED);
    SetLayeredWindowAttributes(window, 0, alpha, LWA_ALPHA);
  } else if (style & WS_EX_LAYERED) {
    SetLayeredWindowAttributes(window, 0, 255, LWA_ALPHA);
    SetWindowLongPtrW(window, GWL_EXSTYLE, style & ~WS_EX_LAYERED);
    InvalidateRect(window, nullptr, FALSE);
  }
}

bool CopyUnicode(HWND owner, const std::wstring& value) {
  if (value.empty()) return false;
  const auto size = (value.size() + 1) * sizeof(wchar_t);
  auto memory = GlobalAlloc(GMEM_MOVEABLE, size);
  if (!memory) return false;
  void* destination = GlobalLock(memory);
  if (!destination) { GlobalFree(memory); return false; }
  memcpy(destination, value.c_str(), size);
  GlobalUnlock(memory);
  bool copied = false;
  if (OpenClipboard(owner)) {
    copied = EmptyClipboard() && SetClipboardData(CF_UNICODETEXT, memory);
    CloseClipboard();
  }
  if (!copied) GlobalFree(memory);
  return copied;
}

struct DialogData {
  const Copy& copy;
  const Progress& progress;
  HWND& dialog;
};

HRESULT CALLBACK DialogCallback(HWND window, UINT event, WPARAM button, LPARAM,
                                LONG_PTR context) {
  const auto& data = *reinterpret_cast<const DialogData*>(context);
  if (event == TDN_CREATED) data.dialog = window;
  if (event == TDN_DESTROYED) data.dialog = nullptr;
  if (event != TDN_BUTTON_CLICKED) return S_OK;
  if (button == kCopyButton) {
    if (CopyUnicode(window, data.progress.diagnostics))
      SetWindowTextW(window, data.copy.copied);
    return S_FALSE;
  }
  if (button == kFolderButton) {
    if (IsLogFolder(data.progress.log_folder)) {
      const auto& path = data.progress.log_folder;
      const loading_record::PinnedFolder pinned({path, path});
      PIDLIST_ABSOLUTE folder = nullptr;
      if (pinned.Valid() && SUCCEEDED(SHParseDisplayName(path.c_str(), nullptr,
                                       &folder, 0, nullptr))) {
        SHELLEXECUTEINFOW launch{sizeof(launch)};
        launch.fMask = SEE_MASK_IDLIST | SEE_MASK_FLAG_NO_UI;
        launch.hwnd = window;
        launch.lpVerb = L"explore";
        launch.lpIDList = folder;
        launch.nShow = SW_SHOWNORMAL;
        ShellExecuteExW(&launch);
        CoTaskMemFree(folder);
      }
    }
    return S_FALSE;
  }
  return S_OK;
}
}  // namespace

std::filesystem::path Assets() {
  std::wstring path(32768, L'\0');
  const auto size = GetModuleFileNameW(nullptr, path.data(), static_cast<DWORD>(path.size()));
  if (!size || size >= path.size()) return {};
  path.resize(size);
  return std::filesystem::path(path).parent_path() / L"data" / L"flutter_assets" / L"assets";
}

const Scene* ChooseScene() {
  std::array<const Scene*, std::size(kScenes)> available{};
  size_t count = 0;
  for (const auto& scene : kScenes) {
    std::error_code error;
    if (std::filesystem::is_regular_file(
        Assets() / L"home-scenes" / (std::wstring(scene.id) + L"-poster-v1.jpg"), error)) {
      available[count++] = &scene;
    }
  }
  if (!count) return nullptr;
  std::mt19937 random(static_cast<unsigned int>(GetTickCount64() ^ GetCurrentProcessId()));
  return available[std::uniform_int_distribution<size_t>(0, count - 1)(random)];
}

bool IsLocalDirectory(const std::wstring& path) {
  // Local drive paths only. The Dart binding supplies the resolved data
  // location; an untrusted network path must never cause Explorer I/O.
  if (path.size() < 4 ||
      !((path[0] >= L'A' && path[0] <= L'Z') || (path[0] >= L'a' && path[0] <= L'z')) ||
      path[1] != L':' || path[2] != L'\\' ||
      path.find_first_of(L":/*?\"<>|", 2) != std::wstring::npos ||
      GetDriveTypeW(path.substr(0, 3).c_str()) != DRIVE_FIXED) return false;
  const std::filesystem::path directory(path);
  for (const auto& part : directory.relative_path()) {
    if (part.empty() || part == L"." || part == L"..") return false;
  }
  // Pinning and final-name comparison exclude directory junctions, symlinks,
  // device aliases, and links between the root and the selected directory.
  const loading_record::PinnedFolder pinned({directory, directory});
  return pinned.Valid();
}

std::wstring DataDirectory() {
  // Same device bootstrap and locator as HostDataRoot/StorageRootLocator.
  // Only a regular locator in the pinned StarBridge directory is trusted.
  const auto startup = loading_record::StartupFolder();
  if (startup.spelled.empty()) return {};
  const auto base = startup.expected.parent_path();
  const loading_record::PinnedFolder pinned({startup.spelled.parent_path(), base});
  if (!pinned.Valid()) return {};
  const auto locator = pinned.Child(L"data-root.path");
  const DWORD attributes = GetFileAttributesW(locator.c_str());
  if (attributes == INVALID_FILE_ATTRIBUTES)
    return GetLastError() == ERROR_FILE_NOT_FOUND ? base.wstring() : L"";
  auto bytes = loading_record::ReadRegularFile(locator);
  if (bytes.rfind("\xef\xbb\xbf", 0) == 0) bytes.erase(0, 3);
  const auto first = bytes.find_first_not_of(" \t\r\n");
  const auto last = bytes.find_last_not_of(" \t\r\n");
  if (first == std::string::npos || bytes.find('\0') != std::string::npos) return {};
  bytes = bytes.substr(first, last - first + 1);
  const int length = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, bytes.data(),
      static_cast<int>(bytes.size()), nullptr, 0);
  if (length <= 0) return {};
  std::wstring path(length, L'\0');
  if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, bytes.data(),
      static_cast<int>(bytes.size()), path.data(), length)) return {};
  return IsLocalDirectory(path) ? path : std::wstring{};
}

bool IsLogFolder(const std::wstring& path) {
  if (path.empty()) return false;
  const auto root = DataDirectory();
  return !root.empty() &&
      CompareStringOrdinal(root.c_str(), -1, path.c_str(), -1, TRUE) == CSTR_EQUAL &&
      IsLocalDirectory(path);
}

class Window::Impl {
  friend struct SplashTestPeer;
 public:
  Impl(ULONGLONG launched, Language language, const Scene* scene,
       std::optional<main_placement::Placement> placement)
      : launched_(launched), placement_(placement), scene_(scene) {
    progress_.language = language;
  }
  ~Impl() { Destroy(); if (icon_) DestroyIcon(icon_); }

  bool Show() {
    if (window_) return active();
    const auto instance = GetModuleHandleW(nullptr);
    WNDCLASSW wc{};
    wc.lpfnWndProc = WndProc;
    wc.lpszClassName = kWindowClass;
    wc.hInstance = instance;
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    wc.hIcon = LoadIconW(instance, MAKEINTRESOURCEW(IDI_APP_ICON));
    if (!RegisterClassW(&wc) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) return false;

    const POINT point{};
    const auto monitor = placement_ ? MonitorFromRect(&placement_->bounds, MONITOR_DEFAULTTONEAREST)
                                    : MonitorFromPoint(point, MONITOR_DEFAULTTOPRIMARY);
    MONITORINFO info{sizeof(info)};
    UINT dpi = 96, vertical = 96;
    if (FAILED(GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, &dpi, &vertical))) dpi = 96;
    if (!GetMonitorInfoW(monitor, &info)) return false;
    const auto size = FixedWindowSize(dpi);
    const int width = size.cx, height = size.cy;
    const RECT work = info.rcWork;
    const int x = work.left + (work.right - work.left - width) / 2;
    const int y = work.top + (work.bottom - work.top - height) / 2;
    dpi_ = dpi;
    const HWND hwnd = CreateWindowExW(WS_EX_APPWINDOW, kWindowClass, Text(progress_.language).title,
        kWindowStyle,
        x, y, width, height, nullptr, nullptr, instance, this);
    if (!hwnd) return false;
    dpi_ = GetDpiForWindow(hwnd);
    if (!dpi_) dpi_ = dpi;
    RestoreFixedSize();
    UpdateIcon();
    holiday_alarm_ = std::make_unique<NativeHolidayAlarm>(window_, kHolidayBoundary);
    ApplyFrame(hwnd);
    if (!CreatePainter() || !painter_->Draw(progress_, current_)) {
      Destroy();
      return false;
    }
    if (Animate()) {
      Layer(hwnd, 1);
      fade_in_ = GetTickCount64();
      if (!BeginAnimation()) Layer(hwnd, 255);
    }
    ShowWindow(hwnd, SW_SHOW);
    InvalidateRect(hwnd, nullptr, FALSE);
    UpdateWindow(hwnd);
    if (initial_paint_failed_) { Destroy(); return false; }
    first_paint_ms_ = elapsed_ms();
    return true;
  }

  bool active() const { return window_ && !dismissing_ && !render_failed_ && !exit_requested_; }
  HWND handle() const { return window_; }
  std::optional<int64_t> first_paint_ms() const { return first_paint_ms_; }
  int64_t elapsed_ms() const { return static_cast<int64_t>(GetTickCount64() - launched_); }

  void Activate() {
    if (!active()) return;
    HWND target = dialog_ ? GetLastActivePopup(window_) : window_;
    if (IsIconic(window_)) ShowWindow(window_, SW_RESTORE);
    SetForegroundWindow(target);
  }

  void Update(Progress progress) {
    if (!active()) return;
    const auto next = Fraction(progress.phase);
    if (next != Fraction(progress_.phase)) {
      if (Animate()) {
        initial_ = current_;
        progress_time_ = GetTickCount64();
        if (!BeginAnimation()) { current_ = next; progress_time_ = 0; }
      } else {
        current_ = next;
        progress_time_ = 0;
      }
    }
    if (progress.language != progress_.language)
      SetWindowTextW(window_, Text(progress.language).title);
    progress_ = std::move(progress);
    if (!FailedPhase(progress_.phase) || (focus_ == kDetails && !HasDetails(progress_)))
      focus_ = 0;
    InvalidateRect(window_, nullptr, FALSE);
  }

  void PrepareHandoff(HWND target) {
    handoff_preparing_ = true;
    handoff_target_ = target;
    const HWND foreground = GetForegroundWindow();
    if (IsIconic(window_)) handoff_presentation_ = kHandoffMinimized;
    else if (foreground == window_ || (dialog_ && foreground == dialog_))
      handoff_presentation_ = kHandoffForeground;
    if (dialog_) {
      SendMessageW(dialog_, TDM_CLICK_BUTTON, IDOK, 0);
    } else {
      CompleteHandoffPreparation();
    }
  }

  void Dismiss() {
    if (!window_) return;
    if (dismissing_) { Destroy(); return; }
    dismissing_ = true;
    if (dialog_) {
      SendMessageW(dialog_, TDM_CLICK_BUTTON, IDOK, 0);
      // Do not depend on the nested TaskDialog loop unwinding to retire HWND.
      Destroy();
      return;
    }
    StartDismiss();
  }

  void Cancel() {
    dismissing_ = true;
    if (dialog_) {
      ShowWindow(window_, SW_HIDE);
      SendMessageW(dialog_, TDM_CLICK_BUTTON, IDOK, 0);
    }
    Destroy();
  }

  void SetActions(std::function<void()> retry, std::function<void()> exit,
                  std::function<void()> fallback, std::function<void()> dispatch,
                  std::function<void()> destroyed) {
    retry_ = std::move(retry);
    exit_ = std::move(exit);
    fallback_ = std::move(fallback);
    dispatch_ = std::move(dispatch);
    destroyed_ = std::move(destroyed);
  }

 private:
  void UpdateIcon() {
    holiday_icons_.UpdateBig(window_, dpi_);
    const auto icon = LoadSmallApplicationIcon(GetSystemMetricsForDpi(SM_CXSMICON, dpi_), SmallIconUsesDarkForeground(), holiday_icons_.variant());
    if (!icon) return;
    SendMessageW(window_, WM_SETICON, ICON_SMALL, reinterpret_cast<LPARAM>(icon));
    if (icon_) DestroyIcon(icon_);
    icon_ = icon;
  }

  native_holiday::LoadingIcons holiday_icons_;
  bool CreatePainter() {
    painter_ = std::make_unique<Painter>();
    if (painter_->InitializeWindow(window_, dpi_, scene_)) return true;
    painter_.reset();
    return false;
  }

  void Destroy() {
    holiday_alarm_.reset();
    if (window_) KillTimer(window_, kAnimationTimer);
    fade_in_ = fade_out_ = progress_time_ = 0;
    painter_.reset();
    if (window_) DestroyWindow(window_);
    holiday_icons_.Reset();
  }

  bool BeginAnimation() { return SetTimer(window_, kAnimationTimer, 15, nullptr) != 0; }

  void StartDismiss() {
    if (!window_) return;
    if (render_failed_ || initial_paint_failed_ || !painter_ ||
        IsIconic(window_) || IsZoomed(window_)) {
      Destroy();
      return;
    }
    if (progress_.phase == Phase::complete) {
      current_ = 1;
      progress_time_ = 0;
      if (!painter_->Draw(progress_, current_)) { Destroy(); return; }
    }
    fade_in_ = 0;
    if (!IsIconic(window_) && Animate()) {
      fade_out_ = GetTickCount64();
      if (BeginAnimation()) return;
    }
    Destroy();
  }

  void OnTimer() {
    const auto now = GetTickCount64();
    if (fade_out_) {
      if (now - fade_out_ >= 200 || !Animate()) { Destroy(); return; }
      Layer(window_, static_cast<BYTE>(255 - (now - fade_out_) * 255 / 200));
    } else if (fade_in_) {
      if (now - fade_in_ >= 150 || !Animate()) {
        fade_in_ = 0;
        Layer(window_, 255);
      } else {
        Layer(window_, static_cast<BYTE>(std::max<ULONGLONG>(1, (now - fade_in_) * 255 / 150)));
      }
    }
    if (progress_time_) {
      const float t = Animate() ? std::min(1.f, static_cast<float>(now - progress_time_) / 300) : 1.f;
      current_ = initial_ + (Fraction(progress_.phase) - initial_) * (1 - (1-t)*(1-t)*(1-t));
      if (t >= 1) progress_time_ = 0;
      InvalidateRect(window_, nullptr, FALSE);
    }
    if (!fade_in_ && !fade_out_ && !progress_time_) KillTimer(window_, kAnimationTimer);
  }

  void RequestExit() {
    if (exit_requested_) return;
    exit_requested_ = true;
    ShowWindow(window_, SW_HIDE);
    if (exit_) exit_();
  }

  void CompleteHandoffPreparation() {
    if (const HWND target = std::exchange(handoff_target_, nullptr))
      PostMessageW(target, kHandoffReady, handoff_presentation_, 0);
  }

  void ShowDetails() {
    if (dialog_ || handoff_preparing_ || dismissing_ || !HasDetails(progress_)) return;
    const Progress snapshot = progress_;
    const auto& copy = Text(snapshot.language);
    const DialogData data{copy, snapshot, dialog_};
    TASKDIALOG_BUTTON buttons[]{{IDOK, copy.okay}, {0, nullptr}, {0, nullptr}};
    UINT count = 1;
    if (!snapshot.diagnostics.empty()) buttons[count++] = {kCopyButton, copy.copy};
    if (IsLogFolder(snapshot.log_folder)) buttons[count++] = {kFolderButton, copy.folder};
    TASKDIALOGCONFIG config{sizeof(config)};
    config.hwndParent = window_;
    config.dwFlags = TDF_ALLOW_DIALOG_CANCELLATION | TDF_POSITION_RELATIVE_TO_WINDOW |
                     TDF_SIZE_TO_CONTENT;
    config.pszWindowTitle = copy.title;
    config.pszMainInstruction = snapshot.phase == Phase::host_unavailable
        ? copy.host_failed : copy.settings_failed;
    config.pszContent = snapshot.details.c_str();
    config.pButtons = buttons;
    config.cButtons = count;
    config.nDefaultButton = IDOK;
    config.pfCallback = DialogCallback;
    config.lpCallbackData = reinterpret_cast<LONG_PTR>(&data);
    TaskDialogIndirect(&config, nullptr, nullptr, nullptr);
    dialog_ = nullptr;
    CompleteHandoffPreparation();
    if (dismissing_ && window_) StartDismiss();
  }

  int Hit(float x, float y) const {
    if (PointIn(kMinimizeRect, x, y)) return kMinimize;
    if (PointIn(kCloseRect, x, y)) return kClose;
    if (FailedPhase(progress_.phase) && PointIn(RetryRect(progress_.language), x, y)) return kRetry;
    if (HasDetails(progress_) && PointIn(DetailsRect(progress_.language), x, y)) return kDetails;
    return 0;
  }

  int ClientHit(POINT point) const {
    return Hit(static_cast<float>(point.x) * 96 / dpi_,
               static_cast<float>(point.y) * 96 / dpi_);
  }

  void Action(int hit) {
    if (!active()) return;
    if (hit == kMinimize) ShowWindow(window_, SW_MINIMIZE);
    else if (hit == kClose) RequestExit();
    else if (hit == kRetry && retry_) retry_();
    else if (hit == kDetails) ShowDetails();
  }

  void RestoreFixedSize() {
    if (!window_ || restoring_size_ || IsIconic(window_)) return;
    restoring_size_ = true;
    const auto size = FixedWindowSize(dpi_);
    UINT flags = SWP_NOACTIVATE | SWP_NOZORDER | SWP_NOMOVE;
    const bool zoomed = IsZoomed(window_) != FALSE;
    if (zoomed) {
      if (IsWindowVisible(window_)) {
        ShowWindow(window_, SW_RESTORE);
      } else {
        // Restoring a hidden fixture/window must never reveal or activate it.
        const auto style = GetWindowLongPtrW(window_, GWL_STYLE);
        SetWindowLongPtrW(window_, GWL_STYLE, style & ~static_cast<LONG_PTR>(WS_MAXIMIZE));
        flags |= SWP_FRAMECHANGED;
      }
    }
    SetWindowPos(window_, nullptr, 0, 0, size.cx, size.cy, flags);
    restoring_size_ = false;
    if (painter_ && !painter_->Resize(size.cx, size.cy, dpi_))
      PostMessageW(window_, kRebuildTarget, 0, 0);
  }

  LRESULT Message(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
    static const UINT activate = RegisterWindowMessageW(kActivationMessage);
    if (message == activate) {
      if (handoff_preparing_ || dismissing_ || exit_requested_) return 0;
      Activate();
      return 1;
    }
    const bool icon_theme_message = IsSmallIconThemeMessage(message);
    if (icon_theme_message) RefreshSmallIconTheme();
    if (message == kHolidayBoundary || message == WM_TIMECHANGE ||
        message == WM_SETTINGCHANGE || (message == WM_SHOWWINDOW && wparam) ||
        (message == WM_ACTIVATE && LOWORD(wparam) != WA_INACTIVE)) {
      holiday_icons_.Refresh();
      UpdateIcon();
      if (holiday_alarm_) holiday_alarm_->Rearm();
    } else if (icon_theme_message) {
      UpdateIcon();
    }
    switch (message) {
      case WM_NCCALCSIZE: return 0;
      // The whole window is client area. Left to DefWindowProc, these paint
      // the classic sizing frame (white / grey bevel) straight over the
      // content, which showed as a white edge after the fade-in.
      case WM_NCPAINT: return 0;
      case WM_NCACTIVATE: return DefWindowProcW(window, message, wparam, -1);
      case WM_NCHITTEST: {
        if (dismissing_) return HTTRANSPARENT;
        POINT point{GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
        ScreenToClient(window, &point);
        return ClientHit(point) ? HTCLIENT : HTCAPTION;
      }
      case WM_NCLBUTTONDBLCLK: return 0;
      case WM_ERASEBKGND: return 1;
      case WM_PAINT: {
        PAINTSTRUCT ps{};
        BeginPaint(window, &ps);
        const bool ok = !painter_ || painter_->Draw(progress_, current_, hover_, focus_);
        EndPaint(window, &ps);
        if (!ok && dismissing_) { Destroy(); return 0; }
        if (!ok) {
          if (!first_paint_ms_) initial_paint_failed_ = true;
          else PostMessageW(window, kRebuildTarget, 0, 0);
        }
        return 0;
      }
      case kRebuildTarget:
        if (dismissing_) { Destroy(); return 0; }
        if (active() && !IsIconic(window) &&
            (!CreatePainter() || !painter_->Draw(progress_, current_))) {
          render_failed_ = true;
          ShowWindow(window, SW_HIDE);
          if (fallback_) fallback_();
        }
        return 0;
      case kDispatchActions:
        if (dispatch_) dispatch_();
        return 0;
      case WM_TIMER: OnTimer(); return 0;
      case WM_CLOSE: RequestExit(); return 0;
      case WM_SYSCOMMAND:
        if ((wparam & 0xfff0) == SC_SIZE || (wparam & 0xfff0) == SC_MAXIMIZE) return 0;
        break;
      case WM_GETMINMAXINFO: {
        const auto size = FixedWindowSize(dpi_);
        auto& limits = *reinterpret_cast<MINMAXINFO*>(lparam);
        limits.ptMinTrackSize = {size.cx, size.cy};
        limits.ptMaxTrackSize = {size.cx, size.cy};
        limits.ptMaxSize = {size.cx, size.cy};
        return 0;
      }
      case WM_WINDOWPOSCHANGING: {
        auto& position = *reinterpret_cast<WINDOWPOS*>(lparam);
        if (!(position.flags & SWP_NOSIZE) && !IsIconic(window)) {
          const auto size = FixedWindowSize(dpi_);
          position.cx = size.cx;
          position.cy = size.cy;
          if (IsZoomed(window) && !restoring_size_) position.flags |= SWP_NOMOVE;
        }
        return 0;
      }
      case WM_DPICHANGED: {
        dpi_ = LOWORD(wparam);
        UpdateIcon();
        const auto& proposed = *reinterpret_cast<const RECT*>(lparam);
        SetWindowPos(window, nullptr, proposed.left, proposed.top,
                     FixedWindowSize(dpi_).cx, FixedWindowSize(dpi_).cy,
                     SWP_NOACTIVATE | SWP_NOZORDER);
        return 0;
      }
      case WM_SIZE:
        if (restoring_size_) return 0;
        if (wparam == SIZE_MAXIMIZED || IsZoomed(window)) {
          RestoreFixedSize();
          return 0;
        }
        if (wparam != SIZE_MINIMIZED) {
          const auto size = FixedWindowSize(dpi_);
          if (LOWORD(lparam) != size.cx || HIWORD(lparam) != size.cy) {
            RestoreFixedSize();
            return 0;
          }
        }
        if (painter_ && wparam != SIZE_MINIMIZED &&
            !painter_->Resize(LOWORD(lparam), HIWORD(lparam), dpi_))
          PostMessageW(window, kRebuildTarget, 0, 0);
        return 0;
      case WM_MOUSEMOVE: {
        TRACKMOUSEEVENT track{sizeof(track), TME_LEAVE, window, 0};
        TrackMouseEvent(&track);
        const int next = ClientHit({GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)});
        if (hover_ != next) { hover_ = next; InvalidateRect(window, nullptr, FALSE); }
        return 0;
      }
      case WM_MOUSELEAVE:
        hover_ = 0;
        InvalidateRect(window, nullptr, FALSE);
        return 0;
      case WM_LBUTTONDOWN:
        pressed_ = ClientHit({GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)});
        SetCapture(window);
        return 0;
      case WM_LBUTTONUP: {
        const int hit = ClientHit({GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)});
        const int pressed = std::exchange(pressed_, 0);
        ReleaseCapture();
        if (hit && hit == pressed) Action(hit);
        return 0;
      }
      case WM_CAPTURECHANGED: pressed_ = 0; return 0;
      case WM_KEYDOWN:
        if (wparam == VK_TAB && FailedPhase(progress_.phase)) {
          const bool backward = (GetKeyState(VK_SHIFT) & 0x8000) != 0;
          focus_ = HasDetails(progress_) && (focus_ == kRetry || (!focus_ && backward))
              ? kDetails : kRetry;
          InvalidateRect(window, nullptr, FALSE);
          return 0;
        }
        if ((wparam == VK_RETURN || wparam == VK_SPACE) && focus_) {
          if (!(lparam & (1LL << 30))) Action(focus_);
          return 0;
        }
        break;
      case WM_NCDESTROY:
        holiday_alarm_.reset();
        window_ = nullptr;
        SetWindowLongPtrW(window, GWLP_USERDATA, 0);
        if (destroyed_) destroyed_();
        PostQuitMessage(0);
        break;
    }
    return DefWindowProcW(window, message, wparam, lparam);
  }

  static LRESULT CALLBACK WndProc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
    auto* self = reinterpret_cast<Impl*>(GetWindowLongPtrW(window, GWLP_USERDATA));
    if (message == WM_NCCREATE) {
      self = static_cast<Impl*>(reinterpret_cast<CREATESTRUCTW*>(lparam)->lpCreateParams);
      self->window_ = window;
      SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
    }
    return self ? self->Message(window, message, wparam, lparam)
                : DefWindowProcW(window, message, wparam, lparam);
  }

  ULONGLONG launched_;
  std::optional<main_placement::Placement> placement_;
  const Scene* scene_;
  Progress progress_;
  HWND window_ = nullptr;
  std::unique_ptr<NativeHolidayAlarm> holiday_alarm_;
  UINT dpi_ = 96;
  HICON icon_ = nullptr;
  std::unique_ptr<Painter> painter_;
  std::optional<int64_t> first_paint_ms_;
  std::function<void()> retry_, exit_, fallback_, dispatch_, destroyed_;
  ULONGLONG fade_in_ = 0, fade_out_ = 0, progress_time_ = 0;
  float current_ = .18f, initial_ = .18f;
  int pressed_ = 0, hover_ = 0, focus_ = 0;
  HWND dialog_ = nullptr;
  HWND handoff_target_ = nullptr;
  WPARAM handoff_presentation_ = 0;
  bool handoff_preparing_ = false;
  bool exit_requested_ = false, dismissing_ = false, render_failed_ = false;
  bool initial_paint_failed_ = false;
  bool restoring_size_ = false;
};

// The HWND and COM graphics objects stay on this STA. Initial presentation
// completes synchronously, then its message pump continues while Flutter and
// the quick-card engine construct on the main platform thread.
class Window::Worker {
 public:
  Worker(ULONGLONG launched, Language language, const Scene* scene,
         std::optional<main_placement::Placement> placement)
      : launched(launched), language(language), scene_(scene), placement_(placement) {}

  ~Worker() {
    Cancel();
    if (thread_.joinable()) thread_.join();
  }

  bool Show() {
    if (thread_.joinable()) return active;
    std::promise<bool> painted;
    auto initial = painted.get_future();
    thread_ = std::thread([this, painted = std::move(painted)]() mutable {
      const auto hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
      if (FAILED(hr)) { painted.set_value(false); return; }
      {
        Impl window(launched, language, scene_, placement_);
        window.SetActions(
            [this]() { Notify(kRetryRequested); },
            [this]() {
              exit_requested = true;
              active = false;
              Notify(kExitRequested);
            },
            [this]() {
              render_failed_ = true;
              active = false;
              Notify(kRenderingUnavailable);
            },
            [this, &window]() { Drain(window); },
            [this]() { active = false; handle = nullptr; });
        const bool shown = window.Show();
        if (shown) {
          first_paint = window.first_paint_ms().value_or(-1);
          handle = window.handle();
          active = !exit_requested;
        }
        painted.set_value(shown);
        MSG msg{};
        while (shown && GetMessageW(&msg, nullptr, 0, 0) > 0) {
          TranslateMessage(&msg);
          DispatchMessageW(&msg);
        }
      }
      CoUninitialize();
    });
    const bool shown = initial.get();
    if (!shown) thread_.join();
    return shown;
  }

  void SetTarget(HWND target) {
    target_ = target;
    if (exit_requested) Notify(kExitRequested);
    else if (render_failed_) Notify(kRenderingUnavailable);
  }

  void Post(std::function<void(Impl&)> action) {
    std::lock_guard<std::mutex> hold(mutex_);
    if (const auto window = handle.load()) {
      actions_.push_back(std::move(action));
      PostMessageW(window, kDispatchActions, 0, 0);
    }
  }

  void Cancel() {
    active = false;
    Post([](Impl& window) { window.Cancel(); });
  }

  const ULONGLONG launched;
  std::atomic<Language> language;
  std::atomic<HWND> handle{nullptr};
  std::atomic<bool> active{false}, exit_requested{false};
  std::atomic<int64_t> first_paint{-1};

 private:
  void Notify(UINT message) {
    if (const auto target = target_.load()) PostMessageW(target, message, 0, 0);
  }
  void Drain(Impl& window) {
    std::vector<std::function<void(Impl&)>> pending;
    {
      std::lock_guard<std::mutex> hold(mutex_);
      pending.swap(actions_);
    }
    for (auto& action : pending) {
      if (!window.handle()) break;
      action(window);
    }
  }

  const Scene* scene_;
  std::optional<main_placement::Placement> placement_;
  std::atomic<HWND> target_{nullptr};
  std::atomic<bool> render_failed_{false};
  std::mutex mutex_;
  std::vector<std::function<void(Impl&)>> actions_;
  std::thread thread_;
};

Window::Window(ULONGLONG launched, Language language, const Scene* scene,
               std::optional<main_placement::Placement> placement)
    : worker_(std::make_unique<Worker>(launched, language, scene, placement)) {}
Window::~Window() = default;
bool Window::Show() { return worker_->Show(); }
bool Window::active() const { return worker_->active; }
HWND Window::handle() const { return worker_->handle; }
Language Window::language() const { return worker_->language; }
bool Window::exit_requested() const { return worker_->exit_requested; }
std::optional<int64_t> Window::first_paint_ms() const {
  const auto value = worker_->first_paint.load();
  return value < 0 ? std::nullopt : std::optional<int64_t>(value);
}
int64_t Window::elapsed_ms() const { return static_cast<int64_t>(GetTickCount64() - worker_->launched); }
void Window::Activate() { worker_->Post([](Impl& window) { window.Activate(); }); }
void Window::Update(Progress progress) {
  worker_->language = progress.language;
  worker_->Post([progress = std::move(progress)](Impl& window) mutable {
    window.Update(std::move(progress));
  });
}
void Window::PrepareHandoff(HWND target) {
  worker_->Post([target](Impl& window) { window.PrepareHandoff(target); });
}
void Window::Dismiss() {
  worker_->active = false;
  worker_->Post([](Impl& window) { window.Dismiss(); });
}
void Window::Cancel() { worker_->Cancel(); }
void Window::SetActionTarget(HWND target) { worker_->SetTarget(target); }

#ifndef NDEBUG
std::optional<int> RenderRequestedPreviews() {
  std::wstring output(32768, L'\0');
  const DWORD size = GetEnvironmentVariableW(L"STARBRIDGE_LOADING_RENDER_DIR",
      output.data(), static_cast<DWORD>(output.size()));
  if (!size) return {};
  if (size >= output.size()) return EXIT_FAILURE;
  output.resize(size);
  const std::filesystem::path root(output);
  std::error_code error;
  if (!root.is_absolute() || root.native().rfind(L"\\\\", 0) == 0) return EXIT_FAILURE;
  std::filesystem::create_directories(root, error);
  if (error) return EXIT_FAILURE;
  constexpr const wchar_t* languages[]{L"zh-Hans", L"zh-Hant", L"en"};
  // STARBRIDGE_LOADING_RENDER_SCALE=1.25 / 1.5 / 2 renders at that display
  // scale to check high-DPI art.
  wchar_t scale_text[8]{};
  GetEnvironmentVariableW(L"STARBRIDGE_LOADING_RENDER_SCALE", scale_text, 8);
  const double requested = _wtof(scale_text);
  const float scale = requested >= 1 && requested <= 3 ? static_cast<float>(requested) : 1.f;
  constexpr std::pair<Phase, const wchar_t*> states[]{
      {Phase::connecting, L"step-1"}, {Phase::account, L"step-3"},
      {Phase::host_unavailable, L"host-failed"},
      {Phase::preferences_unavailable, L"settings-failed"}, {Phase::complete, L"complete"}};
  for (int language = 0; language < 3; ++language) {
    for (const auto& each : kScenes) {
      const auto* scene = &each;
      for (const auto& [phase, label] : states) {
        Progress progress;
        progress.language = static_cast<Language>(language);
        progress.phase = phase;
        if (FailedPhase(phase)) {
          progress.details_available = true;
          progress.details = Text(progress.language).details;
        }
        if (phase == Phase::host_unavailable) progress.retry_seconds = 2;
        const auto name = std::wstring(languages[language]) + L"-" + scene->id + L"-" + label + L".png";
        if (!Painter::Export(root / name, scene, progress, scale)) return EXIT_FAILURE;
      }
    }
  }
  return Painter::Export(root / L"no-scene.png", nullptr, Progress{}, scale) ? EXIT_SUCCESS
                                                                             : EXIT_FAILURE;
}
#endif
}  // namespace loading_ui
