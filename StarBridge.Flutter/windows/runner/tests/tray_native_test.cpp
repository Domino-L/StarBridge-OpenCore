#include "tray_click_state.h"
#include "tray_icon_status.h"
#include "tray_panel_rect.h"

#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

namespace {

// Straight-alpha BGRA, top-down, read back from an icon's colour bitmap.
std::vector<std::uint32_t> ReadTestIcon(HICON icon, int size) {
  std::vector<std::uint32_t> pixels;
  ICONINFO info{};
  if (!icon || !GetIconInfo(icon, &info)) return pixels;
  BITMAPINFO header{};
  header.bmiHeader.biSize = sizeof(header.bmiHeader);
  header.bmiHeader.biWidth = size;
  header.bmiHeader.biHeight = -size;
  header.bmiHeader.biPlanes = 1;
  header.bmiHeader.biBitCount = 32;
  header.bmiHeader.biCompression = BI_RGB;
  pixels.assign(static_cast<size_t>(size) * size, 0);
  HDC screen = GetDC(nullptr);
  if (!info.hbmColor ||
      GetDIBits(screen, info.hbmColor, 0, static_cast<UINT>(size), pixels.data(),
                &header, DIB_RGB_COLORS) != size) {
    pixels.clear();
  }
  ReleaseDC(nullptr, screen);
  if (info.hbmColor) DeleteObject(info.hbmColor);
  if (info.hbmMask) DeleteObject(info.hbmMask);
  return pixels;
}

HICON MakeTestIcon(int size, const std::vector<std::uint32_t>& pixels) {
  BITMAPV5HEADER header{};
  header.bV5Size = sizeof(header);
  header.bV5Width = size;
  header.bV5Height = -size;
  header.bV5Planes = 1;
  header.bV5BitCount = 32;
  header.bV5Compression = BI_BITFIELDS;
  header.bV5RedMask = 0x00FF0000;
  header.bV5GreenMask = 0x0000FF00;
  header.bV5BlueMask = 0x000000FF;
  header.bV5AlphaMask = 0xFF000000;
  void* bits = nullptr;
  HDC screen = GetDC(nullptr);
  HBITMAP color = CreateDIBSection(screen, reinterpret_cast<BITMAPINFO*>(&header),
                                   DIB_RGB_COLORS, &bits, nullptr, 0);
  ReleaseDC(nullptr, screen);
  if (!color) return nullptr;
  std::memcpy(bits, pixels.data(), pixels.size() * sizeof(std::uint32_t));
  std::vector<std::uint8_t> zeros(static_cast<size_t>((size + 15) / 16 * 2) * size, 0);
  HBITMAP mask = CreateBitmap(size, size, 1, 1, zeros.data());
  ICONINFO info{TRUE, 0, 0, mask, color};
  HICON icon = mask ? CreateIconIndirect(&info) : nullptr;
  if (mask) DeleteObject(mask);
  DeleteObject(color);
  return icon;
}

}  // namespace

// Tray placement, click dispatch and status icon behavior.
int main() {
  int failed = 0;
  auto check = [&failed](bool good, const char* name) {
    std::printf("%s|%s\n", good ? "PASS" : "FAIL", name);
    if (!good) ++failed;
  };
  auto same = [](RECT a, RECT b) {
    return a.left == b.left && a.top == b.top && a.right == b.right &&
           a.bottom == b.bottom;
  };
  // 1920x1080 monitor, 48 px taskbar on each edge in turn.
  const SIZE panel{336, 500};
  const POINT cursor{1700, 1060};

  {
    const RECT work{0, 0, 1920, 1032};
    const RECT icon{1800, 1040, 1824, 1064};
    check(same(TrayPanelRect(&icon, cursor, work, panel),
               RECT{1488, 532, 1824, 1032}),
          "bottom taskbar: right edge on the icon, bottom on the work area");
  }
  {
    const RECT work{0, 48, 1920, 1080};
    const RECT icon{1800, 12, 1824, 36};
    check(same(TrayPanelRect(&icon, POINT{1810, 20}, work, panel),
               RECT{1488, 48, 1824, 548}),
          "top taskbar: opens downward from the work area top");
  }
  {
    const RECT work{48, 0, 1920, 1080};
    const RECT icon{12, 900, 36, 924};
    check(same(TrayPanelRect(&icon, POINT{20, 910}, work, panel),
               RECT{48, 424, 384, 924}),
          "left taskbar: left edge on the work area, bottom on the icon");
  }
  {
    const RECT work{0, 0, 1872, 1080};
    const RECT icon{1884, 900, 1908, 924};
    check(same(TrayPanelRect(&icon, POINT{1890, 910}, work, panel),
               RECT{1536, 424, 1872, 924}),
          "right taskbar: right edge on the work area, bottom on the icon");
  }
  {
    const RECT work{0, 0, 1920, 1032};
    const RECT icon{100, 1040, 124, 1064};
    check(same(TrayPanelRect(&icon, POINT{110, 1050}, work, panel),
               RECT{0, 532, 336, 1032}),
          "an icon near the left edge is clamped into the work area");
  }
  {
    const RECT work{0, 0, 1920, 1032};
    const RECT icon{1500, 900, 1524, 924};  // overflow flyout
    check(same(TrayPanelRect(&icon, POINT{1510, 910}, work, panel),
               RECT{1188, 400, 1524, 900}),
          "an icon inside the work area opens just above it");
  }
  {
    const RECT work{0, 0, 1920, 1032};
    check(same(TrayPanelRect(nullptr, cursor, work, panel),
               RECT{1364, 532, 1700, 1032}),
          "no icon rectangle keeps the cursor rule");
  }
  {
    const RECT work{0, 0, 800, 400};
    const RECT icon{700, 410, 724, 434};
    const RECT got = TrayPanelRect(&icon, POINT{710, 420}, work, SIZE{336, 900});
    check(got.top == 0 && got.bottom == 400 && got.right == 724,
          "a panel taller than the work area is cut to it");
  }
  {
    const RECT work{-1920, 0, 0, 1032};  // secondary monitor on the left
    const RECT icon{-120, 1040, -96, 1064};
    check(same(TrayPanelRect(&icon, POINT{-110, 1050}, work, panel),
               RECT{-432, 532, -96, 1032}),
          "negative monitor coordinates work the same way");
  }

  check(ParseTrayDot("inGame") == TrayDot::kInGame, "inGame dot");
  check(ParseTrayDot("online") == TrayDot::kOnline, "online dot");
  check(ParseTrayDot("offline") == TrayDot::kOffline, "offline dot");
  const bool quiet_on = true;
  const bool quiet_off = false;
  const auto legacy_status = ResolveTrayIconStatus("online", nullptr, "");
  const auto quiet_status =
      ResolveTrayIconStatus("online", &quiet_on, "quiet until 18:30");
  check(legacy_status.dot == TrayDot::kOnline && !legacy_status.quiet_active &&
            legacy_status.quiet_tooltip.empty(),
        "legacy snapshot draws only its presence dot");
  check(quiet_status.dot == legacy_status.dot && quiet_status.quiet_active &&
            quiet_status.quiet_tooltip == "quiet until 18:30",
        "quiet status preserves presence and forwards the tooltip");
  check(!(quiet_status ==
          ResolveTrayIconStatus("online", &quiet_on, "quiet until 20:30")),
        "deadline-only changes refresh the icon tooltip");
  check(ResolveTrayIconStatus("online", &quiet_off, "stale") == legacy_status &&
            ResolveTrayIconStatus("online", nullptr, "stale") == legacy_status,
        "false or absent quiet state discards an old tooltip");
  {
    auto open_card = quiet_status;
    open_card.card_open = true;
    check(TrayTooltipUtf8(quiet_status) == "quiet until 18:30" &&
              TrayTooltipUtf8(open_card).empty() &&
              !(open_card == quiet_status),
          "open quick card suppresses the icon tooltip and refreshes it");
    auto open_plain = legacy_status;
    open_plain.card_open = true;
    check(TrayTooltipUtf8(open_plain).empty() &&
              TrayTooltipUtf8(legacy_status).rfind("SCM ", 0) == 0,
          "plain tooltip returns once the card hides");
  }
  for (const char* bad : {"", "invisible", "Online", "inGame ", "unknown"}) {
    check(ParseTrayDot(bad) == TrayDot::kNone, "anything else draws no dot");
  }
  check(!TrayDotColor(TrayDot::kNone, false), "unknown has no color");
  check(TrayDotColor(TrayDot::kInGame, false) == 0xFF3ED59A &&
            TrayDotColor(TrayDot::kInGame, true) == 0xFF13734F,
        "in-game dot is green on both taskbar themes");
  check(TrayDotColor(TrayDot::kOnline, false) == 0xFF53B7FF &&
            TrayDotColor(TrayDot::kOnline, true) == 0xFF176AA3,
        "online dot is blue on both taskbar themes");
  check(TrayDotColor(TrayDot::kOffline, false) == 0xFF7A8790 &&
            TrayDotColor(TrayDot::kOffline, true) == 0xFF66757D,
        "offline dot is gray on both taskbar themes");
  const HICON base = LoadIconW(nullptr, MAKEINTRESOURCEW(32512));  // IDI_APPLICATION
  check(base != nullptr, "fixture has a base icon");
  const HICON empty = CreateTrayStatusIcon(base, TrayDot::kNone, false);
  check(empty == nullptr, "empty status uses the original icon");
  if (empty && empty != base) DestroyIcon(empty);
  const HICON decorated = CreateTrayStatusIcon(base, TrayDot::kOnline, false);
  check(decorated != nullptr && decorated != base,
        "confirmed status produces a separately owned icon");
  if (decorated && decorated != base) DestroyIcon(decorated);

  // Soft-edged fixtures at every tray size (100%..200%): the dot must not
  // touch any pixel outside its square, and the no-dot path is the base icon
  // byte for byte. Gdiplus::Bitmap(HICON) used to make every partial-alpha
  // pixel opaque (build113 blur).
  for (const int size : {16, 20, 24, 32, 40}) {
    std::vector<std::uint32_t> source(static_cast<size_t>(size) * size);
    for (int y = 0; y < size; ++y) {
      for (int x = 0; x < size; ++x) {
        const auto alpha = static_cast<std::uint32_t>((x * 37 + y * 11) % 256);
        const auto rgb = static_cast<std::uint32_t>(
            ((x * 53) & 0xFF) << 16 | ((y * 29) & 0xFF) << 8 | ((x + y) * 7 & 0xFF));
        source[static_cast<size_t>(y) * size + x] = alpha << 24 | rgb;
      }
    }
    const HICON soft = MakeTestIcon(size, source);
    check(soft != nullptr, "soft-edged fixture icon is created");
    if (!soft) continue;
    const auto before = ReadTestIcon(soft, size);
    check(before == source, "fixture reads back with its partial alpha");

    const HICON none = CreateTrayStatusIcon(soft, TrayDot::kNone, false);
    check(none == nullptr && ReadTestIcon(none ? none : soft, size) == source,
          "no-dot status hands back no new icon, so the caller shows the original");
    if (none) DestroyIcon(none);

    for (const bool light : {false, true}) {
      const HICON dotted = CreateTrayStatusIcon(soft, TrayDot::kInGame, light);
      check(dotted != nullptr, "in-game dot icon is created");
      if (!dotted) continue;
      const auto after = ReadTestIcon(dotted, size);
      DestroyIcon(dotted);
      const int diameter = TrayDotDiameter(size, size);
      const int edge = size - diameter;
      const HICON quiet = CreateTrayStatusIcon(soft, TrayDot::kInGame, light, true);
      check(quiet != nullptr, "quiet mark and presence dot produce an icon");
      if (quiet) {
        const auto marked = ReadTestIcon(quiet, size);
        DestroyIcon(quiet);
        bool outside_mark_same = marked.size() == after.size() && !after.empty();
        for (int y = 0; outside_mark_same && y < size; ++y) {
          for (int x = 0; x < size; ++x) {
            if (x < diameter && y < diameter) continue;
            const auto i = static_cast<size_t>(y) * size + x;
            if (marked[i] != after[i]) outside_mark_same = false;
          }
        }
        check(outside_mark_same, "quiet mark preserves the presence dot and all other pixels");
        const auto bar = static_cast<size_t>(diameter / 2) * size + diameter / 2;
        check(marked.size() > bar && marked[bar] == 0xFFF4F6F8,
              "quiet mark has a light horizontal bar in the opposite corner");
      }
      bool outside_same = after.size() == source.size();
      int partial_before = 0, partial_after = 0;
      for (int y = 0; outside_same && y < size; ++y) {
        for (int x = 0; x < size; ++x) {
          if (x >= edge && y >= edge) continue;
          const auto i = static_cast<size_t>(y) * size + x;
          if (after[i] != source[i]) outside_same = false;
          const auto a0 = source[i] >> 24, a1 = after[i] >> 24;
          partial_before += a0 > 0 && a0 < 255;
          partial_after += a1 > 0 && a1 < 255;
        }
      }
      check(outside_same && partial_before > 0 && partial_after == partial_before,
            "pixels outside the dot keep their exact colour and partial alpha");
      const auto middle = after.empty() ? 0u
          : after[static_cast<size_t>(edge + diameter / 2) * size + edge + diameter / 2];
      check(middle == *TrayDotColor(TrayDot::kInGame, light),
            "the dot centre is the solid status colour");
      const int expected = size == 16 ? 6 : size == 20 ? 8 : size == 24 ? 10
                         : size == 32 ? 13 : 16;
      check(diameter == expected, "dot diameter is the agreed whole pixel count");
    }
    DestroyIcon(soft);
  }

  // The shipped .ico files (PNG frames), loaded the way the tray loads them:
  // the frames must read back with straight partial alpha and the dot must
  // leave every pixel outside its square untouched.
  for (const wchar_t* name : {L"app_icon_dark_surface.ico", L"app_icon_light_surface.ico"}) {
    const std::wstring path = std::wstring(TRAY_TEST_RESOURCES) + L"/" + name;
    for (const int size : {16, 20, 24, 32}) {
      const HICON shipped = static_cast<HICON>(LoadImageW(
          nullptr, path.c_str(), IMAGE_ICON, size, size, LR_LOADFROMFILE));
      check(shipped != nullptr, "shipped tray icon loads from the .ico");
      if (!shipped) continue;
      const auto original = ReadTestIcon(shipped, size);
      int partial = 0, straight = 0;
      for (const auto p : original) {
        const auto a = p >> 24;
        if (a == 0 || a == 255) continue;
        ++partial;
        if (((p >> 16) & 0xFF) > a || ((p >> 8) & 0xFF) > a || (p & 0xFF) > a) ++straight;
      }
      check(partial > 0 && straight > 0,
            "shipped icon reads back with straight (not premultiplied) partial alpha");
      const HICON dotted = CreateTrayStatusIcon(shipped, TrayDot::kInGame, false);
      const auto after = ReadTestIcon(dotted, size);
      const int edge = size - TrayDotDiameter(size, size);
      bool outside_same = !original.empty() && after.size() == original.size();
      for (int y = 0; outside_same && y < size; ++y) {
        for (int x = 0; x < edge || (y < edge && x < size); ++x) {
          const auto i = static_cast<size_t>(y) * size + x;
          if (after[i] != original[i]) { outside_same = false; break; }
        }
      }
      check(outside_same, "shipped icon keeps every pixel outside the dot square");
      if (dotted) DestroyIcon(dotted);
      DestroyIcon(shipped);
    }
  }

  using Action = TrayClickAction;
  using Event = TrayClickEvent;
  using Target = TrayLeftClick;
  check(ParseTrayLeftClick("") == Target::kMainWindow &&
            ParseTrayLeftClick("future-value") == Target::kMainWindow &&
            ParseTrayLeftClick("mainWindow") == Target::kMainWindow,
        "old, unsupported and default snapshots open the main window");
  check(ParseTrayLeftClick("quickCard") == Target::kQuickCard,
        "the quick card preference is recognized");
  for (const auto target : {Target::kMainWindow, Target::kQuickCard}) {
    TrayClickState click;
    const auto primary = target == Target::kMainWindow
                             ? Action::kMainWindow : Action::kToggleQuickCard;
    check(click.Handle(Event::kLeftDown, target) == Action::kNone,
          "the press waits for release");
    check(click.Handle(Event::kLeftUp, target) == primary,
          "the first release acts immediately with the selected preference");
    check(click.Handle(Event::kLeftDoubleClick, target) == Action::kNone,
          "the double-click message does not act again");
    check(click.Handle(Event::kLeftUp, target) == Action::kNone,
          "the second release does not reopen or toggle the surface");
    check(click.Handle(Event::kLeftUp, target) == primary,
          "a subsequent independent click is handled");
    check(click.Handle(Event::kRightUp, target) == Action::kShowQuickCard,
          "right click immediately opens the quick card");
    check(click.Handle(Event::kMenu, target) == Action::kShowQuickCard,
          "the keyboard context menu immediately opens the quick card");
    click.Handle(Event::kLeftDoubleClick, target);
    click.Handle(Event::kLeftDown, target);
    check(click.Handle(Event::kLeftUp, target) == primary,
          "a new press recovers if the shell omitted the second release");
  }
  {
    TrayClickState click;
    TrayDeferredFocusLoss focus;
    constexpr auto target = Target::kQuickCard;
    bool visible = false;
    const auto release = [&] {
      const auto action = click.Handle(Event::kLeftUp, target);
      if (action == Action::kToggleQuickCard) visible = !visible;
      return action;
    };
    click.Handle(Event::kLeftDown, target);
    check(release() == Action::kToggleQuickCard && visible,
          "the first single click opens the quick card");
    check(focus.Begin(target, true, std::nullopt, 120, 500),
          "a press can defer deactivation without an icon rectangle");
    click.Handle(Event::kLeftDoubleClick, target);
    focus.ConfirmDoubleClick();
    // Explorer keeps focus through the original deadline, while the second
    // press is held. The release can still restore the same card.
    if (focus.Due(620, /*left_pressed=*/true) &&
        focus.Finish(/*active=*/false)) {
      visible = false;
    }
    check(release() == Action::kNone && visible && focus.Pending(),
          "a late second release can restore the same card without toggling");
    check(!focus.Finish(/*active=*/true) && !focus.Pending(),
          "restored focus keeps the card open and clears the grace period");
    click.Handle(Event::kLeftDown, target);
    check(release() == Action::kToggleQuickCard && !visible,
          "a later single click closes the quick card");
  }
  {
    TrayDeferredFocusLoss focus;
    check(!focus.Begin(Target::kQuickCard, true, false, 100, 500) &&
              !focus.Begin(Target::kQuickCard, false, std::nullopt, 100, 500) &&
              !focus.Begin(Target::kMainWindow, true, true, 100, 500),
          "ordinary deactivation and main-window mode do not defer");
    check(focus.Begin(Target::kQuickCard, true, true, 100, 500) &&
              !focus.Due(599, true) && focus.Due(600, true),
          "the press has a deadline even when the shell omits release");
    check(focus.Finish(/*active=*/false) && !focus.Pending() &&
              !focus.Due(601, false),
          "a timed-out deactivation dismisses the card exactly once");
  }
  for (const bool restored : {false, true}) {
    TrayClickState click;
    TrayDeferredFocusLoss focus;
    constexpr auto target = Target::kQuickCard;
    check(focus.Begin(target, true, true, 100, 500),
          "the second press starts a deferred deactivation");
    click.Handle(Event::kLeftDoubleClick, target);
    focus.ConfirmDoubleClick();
    if (restored) {
      check(!focus.Finish(/*active=*/true) && !focus.Pending() &&
                !focus.Due(600, false),
            "immediate focus restoration needs no release to settle");
    } else {
      check(!focus.Due(600, true) && focus.Due(1100, false) &&
                focus.Finish(/*active=*/false) && !focus.Pending(),
            "a physical release without a tray callback settles inactive blur");
    }
    click.Handle(Event::kLeftDown, target);
    check(click.Handle(Event::kLeftUp, target) == Action::kToggleQuickCard,
          "the next press clears suppression after an omitted release");
  }
  for (const bool active : {false, true}) {
    TrayClickState click;
    TrayDeferredFocusLoss focus;
    click.Handle(Event::kLeftDoubleClick, Target::kQuickCard);
    focus.Begin(Target::kQuickCard, true, std::nullopt, 100, 500);
    click = {};
    check(focus.Finish(active) == !active && !focus.Pending(),
          "Explorer restart settles focus immediately using current activation");
    check(click.Handle(Event::kLeftUp, Target::kQuickCard) ==
              Action::kToggleQuickCard,
          "Explorer restart clears suppression before the first click");
  }
  return failed ? 1 : 0;
}
