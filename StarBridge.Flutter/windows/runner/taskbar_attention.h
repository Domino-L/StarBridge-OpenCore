#ifndef RUNNER_TASKBAR_ATTENTION_H_
#define RUNNER_TASKBAR_ATTENTION_H_
#include <functional>
#include <windows.h>
#include <memory>

// Native rendering seam shared with pixel-level regression tests. The caller
// owns the returned icon and must release it with DestroyIcon.
namespace taskbar_attention_detail {
HICON MakeUnreadIcon();
inline constexpr UINT_PTR kAttentionTimer = 0x5344;
}

// "Flash the taskbar for direct messages" (ChatFlash074, user 11-21): always
// (default), only while minimized, never. Do-not-disturb (quiet) wins.
enum class ChatFlashMode { always, minimized, never };

// Which window a new direct message flashes (pure; unit-tested). With the
// separate chat window shown, only it flashes, and only while it is not the
// foreground window; the main window never flashes for that message.
inline bool ShouldFlashChatWindow(ChatFlashMode mode, bool quiet, bool chat_shown,
                                  bool chat_foreground, bool chat_minimized) {
  if (quiet || mode == ChatFlashMode::never || !chat_shown || chat_foreground) return false;
  return mode == ChatFlashMode::always || chat_minimized;
}

// Whether unread direct messages keep the main window flashing: only while the
// chat window is not shown (as before), under the same mode and quiet rules.
inline bool MainFlashesForMessages(ChatFlashMode mode, bool quiet, bool chat_shown,
                                   bool main_minimized) {
  if (quiet || mode == ChatFlashMode::never || chat_shown) return false;
  return mode == ChatFlashMode::always || main_minimized;
}

// Focus and popup dismissal never acknowledge unread/pending work.
class TaskbarAttentionState {
 public:
  enum class Flash { stop, once, continuous };
  TaskbarAttentionState(std::function<void(bool)> mark, std::function<void(Flash)> flash)
      : mark_(std::move(mark)), flash_(std::move(flash)) {}
  void Set(bool pending, bool reduce, bool background, bool force = false) {
    Set(pending, pending, reduce, background, force);
  }
  // The badge (any unread or pending work) and the flash (the part that should
  // draw the eye to this window) are separate: unread direct messages keep
  // the badge but flash the chat window instead while it is shown.
  void Set(bool mark, bool flash, bool reduce, bool background, bool force) {
    if (force || mark != pending_) mark_(mark);
    const auto next = !flash || !background ? Flash::stop
        : reduce ? Flash::once : Flash::continuous;
    if (force || next != flashing_) flash_(next);
    pending_ = mark; flashing_ = next;
  }
 private:
  std::function<void(bool)> mark_;
  std::function<void(Flash)> flash_;
  bool pending_ = false;
  Flash flashing_ = Flash::stop;
};
struct TaskbarAttentionInput {
  bool pending = false;           // badge: any unread or pending work
  bool flash_pending = false;     // main-window flash, direct messages excluded
  bool messages_pending = false;  // unread direct messages
  bool reduce = false;
  ChatFlashMode mode = ChatFlashMode::always;
  bool quiet = false;

  bool ShowBadge() const { return pending && !quiet; }
  bool FlashMain(bool chat_shown, bool main_minimized) const {
    return !quiet && (flash_pending ||
        (messages_pending && MainFlashesForMessages(mode, quiet, chat_shown,
                                                    main_minimized)));
  }
};
class TaskbarAttention {
 public:
  using OverlayWriter = std::function<bool(HWND, HICON)>;
  explicit TaskbarAttention(HWND window, OverlayWriter overlay = {});
  ~TaskbarAttention();
  void Set(bool pending, bool reduce);
  void Set(const TaskbarAttentionInput& input);
  // A direct message arrived that the user has not seen (main engine signal).
  void MessageArrived();
  // While the startup flash owns the main window, state is kept but the main
  // window's badge and flash are left alone; resuming applies the kept state.
  // The chat window may still flash for a new direct message meanwhile.
  void SetSuspended(bool suspended);
  bool HandleMessage(UINT message, WPARAM wparam);
  // The separate chat window (nullptr once destroyed). Same UI thread.
  static void SetChatWindow(HWND window);
 private:
  class Impl;
  std::unique_ptr<Impl> impl_;
};
#endif
