#include "tray_icon_status.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <vector>

// The dot is composed on the icon's own pixels at the size the shell asked
// for. No GDI+ round trip: Gdiplus::Bitmap(HICON) keeps only the 1-bit mask,
// which turned every soft edge pixel of the star opaque (build113 blur).

namespace {

struct IconPixels {
  int width = 0;
  int height = 0;
  std::vector<std::uint32_t> bgra;  // top-down, straight alpha
};

bool ReadBitmapPixels(HBITMAP bitmap, int width, int height,
                      std::vector<std::uint32_t>& out) noexcept {
  BITMAPINFO info{};
  info.bmiHeader.biSize = sizeof(info.bmiHeader);
  info.bmiHeader.biWidth = width;
  info.bmiHeader.biHeight = -height;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  info.bmiHeader.biCompression = BI_RGB;
  out.assign(static_cast<size_t>(width) * height, 0);
  HDC screen = GetDC(nullptr);
  if (!screen) return false;
  const int lines = GetDIBits(screen, bitmap, 0, static_cast<UINT>(height),
                              out.data(), &info, DIB_RGB_COLORS);
  ReleaseDC(nullptr, screen);
  return lines == height;
}

bool ReadIcon(HICON icon, IconPixels& pixels) noexcept {
  ICONINFO info{};
  if (!GetIconInfo(icon, &info)) return false;
  bool ok = false;
  BITMAP shape{};
  if (info.hbmColor &&
      GetObjectW(info.hbmColor, sizeof(shape), &shape) == sizeof(shape) &&
      shape.bmWidth > 0 && shape.bmHeight > 0) {
    pixels.width = shape.bmWidth;
    pixels.height = shape.bmHeight;
    ok = ReadBitmapPixels(info.hbmColor, pixels.width, pixels.height,
                          pixels.bgra);
    const bool has_alpha = ok && std::any_of(
        pixels.bgra.begin(), pixels.bgra.end(),
        [](std::uint32_t p) { return (p >> 24) != 0; });
    if (ok && !has_alpha && info.hbmMask) {
      // Old-style icon without an alpha channel: the AND mask says which
      // pixels are transparent (bit set).
      std::vector<std::uint32_t> mask;
      ok = ReadBitmapPixels(info.hbmMask, pixels.width, pixels.height, mask);
      for (size_t i = 0; ok && i < pixels.bgra.size(); ++i) {
        const bool transparent = (mask[i] & 0x00FFFFFF) != 0;
        pixels.bgra[i] = transparent ? 0 : (pixels.bgra[i] | 0xFF000000u);
      }
    }
  }
  if (info.hbmColor) DeleteObject(info.hbmColor);
  if (info.hbmMask) DeleteObject(info.hbmMask);
  return ok;
}

// Straight-alpha "source over destination".
std::uint32_t Over(std::uint32_t dst, std::uint32_t src_rgb, double coverage) {
  if (coverage <= 0.0) return dst;
  const double sa = (std::min)(coverage, 1.0);
  const double da = static_cast<double>(dst >> 24) / 255.0;
  const double oa = sa + da * (1.0 - sa);
  if (oa <= 0.0) return 0;
  auto channel = [&](int shift) {
    const double s = static_cast<double>((src_rgb >> shift) & 0xFF);
    const double d = static_cast<double>((dst >> shift) & 0xFF);
    const double v = (s * sa + d * da * (1.0 - sa)) / oa;
    return static_cast<std::uint32_t>(std::lround((std::clamp)(v, 0.0, 255.0)));
  };
  const auto a = static_cast<std::uint32_t>(std::lround(oa * 255.0));
  return (a << 24) | (channel(16) << 16) | (channel(8) << 8) | channel(0);
}

// Fraction of the pixel square covered by a circle, 4x4 samples.
double Coverage(int x, int y, double cx, double cy, double radius) {
  if (radius <= 0.0) return 0.0;
  int inside = 0;
  for (int sy = 0; sy < 4; ++sy) {
    for (int sx = 0; sx < 4; ++sx) {
      const double px = x + (sx + 0.5) / 4.0 - cx;
      const double py = y + (sy + 0.5) / 4.0 - cy;
      if (px * px + py * py <= radius * radius) ++inside;
    }
  }
  return inside / 16.0;
}

HICON CreateIconFromPixels(const IconPixels& pixels) noexcept {
  BITMAPV5HEADER header{};
  header.bV5Size = sizeof(header);
  header.bV5Width = pixels.width;
  header.bV5Height = -pixels.height;
  header.bV5Planes = 1;
  header.bV5BitCount = 32;
  header.bV5Compression = BI_BITFIELDS;
  header.bV5RedMask = 0x00FF0000;
  header.bV5GreenMask = 0x0000FF00;
  header.bV5BlueMask = 0x000000FF;
  header.bV5AlphaMask = 0xFF000000;
  void* bits = nullptr;
  HDC screen = GetDC(nullptr);
  if (!screen) return nullptr;
  HBITMAP color = CreateDIBSection(
      screen, reinterpret_cast<BITMAPINFO*>(&header), DIB_RGB_COLORS, &bits,
      nullptr, 0);
  ReleaseDC(nullptr, screen);
  if (!color || !bits) {
    if (color) DeleteObject(color);
    return nullptr;
  }
  std::memcpy(bits, pixels.bgra.data(), pixels.bgra.size() * sizeof(std::uint32_t));
  GdiFlush();
  // The 32-bit alpha decides transparency; the AND mask marks alpha 0 as
  // transparent for paths that ignore alpha (DI_MASK, low-colour sessions).
  const int stride = ((pixels.width + 15) / 16) * 2;
  std::vector<std::uint8_t> bits_mask(static_cast<size_t>(stride) * pixels.height, 0);
  for (int y = 0; y < pixels.height; ++y) {
    for (int x = 0; x < pixels.width; ++x) {
      if ((pixels.bgra[static_cast<size_t>(y) * pixels.width + x] >> 24) == 0) {
        bits_mask[static_cast<size_t>(y) * stride + x / 8] |=
            static_cast<std::uint8_t>(0x80 >> (x % 8));
      }
    }
  }
  HBITMAP mask = CreateBitmap(pixels.width, pixels.height, 1, 1, bits_mask.data());
  HICON icon = nullptr;
  if (mask) {
    ICONINFO info{};
    info.fIcon = TRUE;
    info.hbmColor = color;
    info.hbmMask = mask;
    icon = CreateIconIndirect(&info);
    DeleteObject(mask);
  }
  DeleteObject(color);
  return icon;
}

}  // namespace

int TrayDotDiameter(int width, int height) noexcept {
  const int side = (std::min)(width, height);
  return (std::max)(4, static_cast<int>(std::lround(side * 0.40)));
}

HICON CreateTrayStatusIcon(HICON base, TrayDot dot, bool light_taskbar,
                           bool quiet) noexcept {
  const auto fill = TrayDotColor(dot, light_taskbar);
  if (!base || (!fill && !quiet)) return nullptr;

  IconPixels pixels;
  if (!ReadIcon(base, pixels)) return nullptr;
  if (pixels.width < 8 || pixels.height < 8) return nullptr;

  // Whole-pixel square in the bottom-right corner; the dot never spills.
  const int diameter = TrayDotDiameter(pixels.width, pixels.height);
  const int left = pixels.width - diameter;
  const int top = pixels.height - diameter;
  const double cx = left + diameter / 2.0;
  const double cy = top + diameter / 2.0;
  const double outer = diameter / 2.0;
  const double inner = outer - 1.0;
  constexpr std::uint32_t kOutline = 0x202020;
  if (fill) {
    const std::uint32_t center = *fill & 0x00FFFFFF;
    for (int y = top; y < pixels.height; ++y) {
      for (int x = left; x < pixels.width; ++x) {
        auto& p = pixels.bgra[static_cast<size_t>(y) * pixels.width + x];
        p = Over(p, kOutline, Coverage(x, y, cx, cy, outer));
        p = Over(p, center, Coverage(x, y, cx, cy, inner));
      }
    }
  }
  if (quiet) {
    const double center = diameter / 2.0;
    const int bar_row = diameter / 2;
    const int bar_left = diameter / 4;
    for (int y = 0; y < diameter; ++y) {
      for (int x = 0; x < diameter; ++x) {
        auto& p = pixels.bgra[static_cast<size_t>(y) * pixels.width + x];
        p = Over(p, 0x64717D, Coverage(x, y, center, center, outer));
        if (y == bar_row && x >= bar_left && x < diameter - bar_left) {
          p = Over(p, 0xF4F6F8, 1.0);
        }
      }
    }
  }
  return CreateIconFromPixels(pixels);
}
