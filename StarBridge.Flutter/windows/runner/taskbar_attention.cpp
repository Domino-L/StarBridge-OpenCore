#include "taskbar_attention.h"
#include <shobjidl.h>
#include <wrl/client.h>
#include <limits>

namespace {
using taskbar_attention_detail::kAttentionTimer;
HWND g_chat_window = nullptr;
TaskbarAttention* g_attention = nullptr;
bool ChatShown() {
  return g_chat_window && IsWindow(g_chat_window) && IsWindowVisible(g_chat_window);
}
}
namespace taskbar_attention_detail {
HICON MakeUnreadIcon() {
  // Six-pixel pure-red dot on the Shell's existing transparent 16px canvas.
  // Supersample only coverage: no outline, shadow, text or second color.
  BITMAPV5HEADER header{};
  header.bV5Size = sizeof(header); header.bV5Width = 16; header.bV5Height = -16;
  header.bV5Planes = 1; header.bV5BitCount = 32; header.bV5Compression = BI_BITFIELDS;
  header.bV5RedMask = 0x00ff0000; header.bV5GreenMask = 0x0000ff00;
  header.bV5BlueMask = 0x000000ff; header.bV5AlphaMask = 0xff000000;
  void* pixels = nullptr;
  HDC dc = GetDC(nullptr);
  HBITMAP color = CreateDIBSection(dc, reinterpret_cast<BITMAPINFO*>(&header),
      DIB_RGB_COLORS, &pixels, nullptr, 0);
  ReleaseDC(nullptr, dc);
  if (!color || !pixels) { if (color) DeleteObject(color); return nullptr; }
  auto* data = static_cast<unsigned long*>(pixels);
  for (int y = 0; y < 16; ++y) for (int x = 0; x < 16; ++x) {
    int covered = 0;
    for (int sy = 0; sy < 4; ++sy) for (int sx = 0; sx < 4; ++sx) {
      const int dx = 8*x+2*sx+1-64, dy = 8*y+2*sy+1-64;
      if (dx*dx+dy*dy <= 24*24) ++covered;
    }
    const unsigned long alpha = (covered*255+8)/16;
    // Windows alpha icons require premultiplied BGRA pixels.
    data[y*16+x] = (alpha << 24) | (alpha << 16);
  }
  const unsigned char mask_bits[32]{};
  HBITMAP mask = CreateBitmap(16, 16, 1, 1, mask_bits);
  ICONINFO info{}; info.fIcon = TRUE; info.hbmColor = color; info.hbmMask = mask;
  HICON icon = mask ? CreateIconIndirect(&info) : nullptr;
  if (mask) DeleteObject(mask);
  DeleteObject(color);
  return icon;
}
}
class TaskbarAttention::Impl {
 public:
  explicit Impl(HWND window, OverlayWriter overlay) : window_(window),
      overlay_(std::move(overlay)),
      button_created_(RegisterWindowMessageW(L"TaskbarButtonCreated")),
      state_([this](bool pending) { Mark(pending); },
             [this](TaskbarAttentionState::Flash flash) { Flash(flash); }) {}
  ~Impl() {
    state_.Set(false, true, false, true);
    KillTimer(window_, kAttentionTimer);
    if (icon_) DestroyIcon(icon_);
  }
  void Set(bool pending, bool reduce) {
    TaskbarAttentionInput input;
    input.pending = input.flash_pending = pending;
    input.reduce = reduce;
    Set(input);
  }
  void Set(const TaskbarAttentionInput& input) {
    if (input.quiet && !input_.quiet && ChatShown()) {
      FLASHWINFO info{sizeof(info), g_chat_window, FLASHW_STOP, 0, 0};
      FlashWindowEx(&info);
    }
    input_ = input;
    reduce_ = input.reduce;
    if (!suspended_) Update();
  }
  void SetSuspended(bool suspended) {
    if (suspended_ == suspended) return;
    suspended_ = suspended;
    if (!suspended_) Update(true);
  }
  void MessageArrived() {
    if (!ShouldFlashChatWindow(input_.mode, input_.quiet, ChatShown(),
            GetForegroundWindow() == g_chat_window,
            g_chat_window && IsIconic(g_chat_window) != FALSE)) {
      return;
    }
    // Flash the chat window until it comes to the foreground (or once with
    // reduced motion); the system stops it there. No focus or restore.
    FLASHWINFO info{sizeof(info), g_chat_window, FLASHW_TRAY, 1, 0};
    if (!Reduced()) { info.dwFlags |= FLASHW_TIMERNOFG; info.uCount = 0; }
    FlashWindowEx(&info);
  }
  void ChatChanged() {
    // The badge belongs to the whole application: mirror it on the chat
    // window too, so the merged taskbar button shows it either way.
    // Never stop the startup flash or clear its badge from here (R1 P2-1).
    if (!suspended_) Update(true);
  }
  bool Message(UINT message, WPARAM wparam) {
    if (message == button_created_) { taskbar_.Reset(); Update(true); return true; }
    if (message == WM_TIMER && wparam == kAttentionTimer) { Update(); return true; }
    if (message == WM_ACTIVATEAPP || message == WM_ACTIVATE) Update();
    return false;
  }
 private:
  bool Reduced() const {
    BOOL animations = TRUE;
    SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &animations, 0);
    return reduce_ || !animations;
  }
  void Update(bool force = false) {
    DWORD foreground = 0;
    GetWindowThreadProcessId(GetForegroundWindow(), &foreground);
    const bool mark = input_.ShowBadge();
    const bool flash = input_.FlashMain(ChatShown(), IsIconic(window_) != FALSE);
    const bool retry = overlay_dirty_;
    overlay_attempted_ = false;
    state_.Set(mark, flash, Reduced(), foreground != GetCurrentProcessId(), force);
    if (retry && !overlay_attempted_) Mark(mark);
    const bool needs_timer = mark || overlay_dirty_;
    if (needs_timer && !timer_running_) {
      timer_running_ = SetTimer(window_, kAttentionTimer, 1000, nullptr) != 0;
    } else if (!needs_timer && timer_running_) {
      KillTimer(window_, kAttentionTimer);
      timer_running_ = false;
    }
  }
  void Mark(bool pending) {
    overlay_attempted_ = true;
    if (pending && !icon_) icon_ = taskbar_attention_detail::MakeUnreadIcon();
    if (pending && !icon_) { overlay_dirty_ = true; return; }
    const HWND target = pending && ChatShown() ? g_chat_window : nullptr;
    overlay_dirty_ = !WriteOverlay(window_, pending ? icon_ : nullptr);
    if (chat_marked_ && chat_marked_ != target) {
      if (!IsWindow(chat_marked_) || WriteOverlay(chat_marked_, nullptr)) {
        chat_marked_ = nullptr;
      } else {
        overlay_dirty_ = true;
        return;
      }
    }
    if (target) {
      chat_marked_ = target;
      if (!WriteOverlay(target, icon_)) overlay_dirty_ = true;
    }
  }
  bool WriteOverlay(HWND window, HICON icon) {
    if (overlay_) return overlay_(window, icon);
    if (!taskbar_) {
      if (FAILED(CoCreateInstance(CLSID_TaskbarList, nullptr, CLSCTX_INPROC_SERVER,
          IID_PPV_ARGS(taskbar_.GetAddressOf()))) || FAILED(taskbar_->HrInit())) {
        taskbar_.Reset();
        return false;
      }
    }
    return SUCCEEDED(taskbar_->SetOverlayIcon(
        window, icon, icon ? L"Unread messages or pending tasks" : L""));
  }
  void Flash(TaskbarAttentionState::Flash state) {
    FLASHWINFO info{sizeof(info), window_, FLASHW_STOP, 0, 0};
    if (state != TaskbarAttentionState::Flash::stop) {
      info.dwFlags = FLASHW_TRAY; info.uCount = 1;
      if (state == TaskbarAttentionState::Flash::continuous) {
        info.dwFlags |= FLASHW_TIMER; info.uCount = std::numeric_limits<UINT>::max();
      }
    }
    FlashWindowEx(&info); // No focus/restore; return value describes prior state.
  }
  HWND window_;
  OverlayWriter overlay_;
  HWND chat_marked_ = nullptr;
  TaskbarAttentionInput input_;
  UINT button_created_;
  bool reduce_ = false, suspended_ = false;
  bool overlay_dirty_ = false, overlay_attempted_ = false, timer_running_ = false;
  HICON icon_ = nullptr;
  Microsoft::WRL::ComPtr<ITaskbarList3> taskbar_;
  TaskbarAttentionState state_;
};
TaskbarAttention::TaskbarAttention(HWND window, OverlayWriter overlay)
    : impl_(std::make_unique<Impl>(window, std::move(overlay))) {
  g_attention = this;
}
TaskbarAttention::~TaskbarAttention() {
  if (g_attention == this) g_attention = nullptr;
}
void TaskbarAttention::Set(bool pending, bool reduce) { impl_->Set(pending, reduce); }
void TaskbarAttention::Set(const TaskbarAttentionInput& input) { impl_->Set(input); }
void TaskbarAttention::MessageArrived() { impl_->MessageArrived(); }
void TaskbarAttention::SetSuspended(bool suspended) { impl_->SetSuspended(suspended); }
void TaskbarAttention::SetChatWindow(HWND window) {
  if (g_chat_window == window) return;
  g_chat_window = window;
  if (g_attention) g_attention->impl_->ChatChanged();
}
bool TaskbarAttention::HandleMessage(UINT message, WPARAM wparam) { return impl_->Message(message, wparam); }
