// The loading window's hollow place word is one merged outline: no stroke
// may run across the inside of a glyph, as the raw overlapping contours of
// Source Han Sans VF would draw (米 in 奥, the three 木 of 森). Renders every
// scene and language with the bundled fonts at 100% and 150%, and checks the
// raw outlines do trip the same check, so a pass means something.
#include "loading_window_painter.h"

#include <objbase.h>

#include <cmath>
#include <cstdio>
#include <filesystem>
#include <string>
#include <vector>

namespace {
std::filesystem::path g_assets;
}

namespace loading_ui {
std::filesystem::path Assets() { return g_assets; }
}  // namespace loading_ui

namespace {
using loading_ui::Painter;

struct Shot {
  std::vector<BYTE> pixels;
  UINT width = 0, height = 0;
  BYTE Alpha(int x, int y) const {
    if (x < 0 || y < 0 || x >= static_cast<int>(width) || y >= static_cast<int>(height)) return 0;
    return pixels[(static_cast<size_t>(y) * width + x) * 4 + 3];
  }
};

bool Render(const loading_ui::Place& place, bool english, Painter::WordPass pass, float scale,
            Shot* shot) {
  return Painter::RenderWordPixels(place, english, pass, scale, &shot->pixels, &shot->width,
                                   &shot->height);
}

// Stroke pixels that sit deep inside the filled glyph shape: every pixel
// within [reach] of them is glyph too.
int StrokeInside(const Shot& mask, const Shot& stroke, int reach) {
  int found = 0;
  for (int y = 0; y < static_cast<int>(mask.height); ++y) {
    for (int x = 0; x < static_cast<int>(mask.width); ++x) {
      if (stroke.Alpha(x, y) < 64 || mask.Alpha(x, y) < 250) continue;
      // Every pixel within [reach] in any direction, diagonals included (a
      // counter's corner is diagonal to the stroke around it).
      bool deep = true;
      for (int dy = -reach; dy <= reach && deep; ++dy) {
        for (int dx = -reach; dx <= reach && deep; ++dx) {
          if (dx * dx + dy * dy <= reach * reach) deep = mask.Alpha(x + dx, y + dy) >= 250;
        }
      }
      if (deep) ++found;
    }
  }
  return found;
}

int Count(const Shot& shot) {
  int count = 0;
  for (size_t i = 3; i < shot.pixels.size(); i += 4) count += shot.pixels[i] >= 64;
  return count;
}
}  // namespace

int wmain(int argc, wchar_t** argv) {
  if (argc < 2) return 2;
  g_assets = argv[1];
  if (!std::filesystem::exists(g_assets / L"fonts" / L"SourceHanSansCN-VF.ttf")) {
    std::fwprintf(stderr, L"bundled font missing under %ls\n", g_assets.c_str());
    return 1;
  }
  if (FAILED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED))) return 1;
  int failures = 0;
  for (const float scale : {1.f, 1.5f}) {
    for (const auto& scene : loading_ui::kScenes) {
      for (int language = 0; language < 3; ++language) {
        const auto& place = scene.places[language];
        const bool english = language == 2;
        Shot mask, stroke;
        if (!Render(place, english, Painter::WordPass::mask, scale, &mask) ||
            !Render(place, english, Painter::WordPass::stroke, scale, &stroke)) {
          std::fwprintf(stderr, L"render failed: %ls %d\n", scene.id, language);
          ++failures;
          continue;
        }
        // Past the stroke and its antialiasing, nothing may be drawn.
        const int reach = static_cast<int>(std::ceil(2 * scale)) + 2;
        const int inside = StrokeInside(mask, stroke, reach);
        if (Count(mask) < 500 || Count(stroke) < 200 || inside) {
          std::fwprintf(stderr, L"%ls %d @%.2f: mask %d stroke %d inside %d\n", scene.id,
                        language, scale, Count(mask), Count(stroke), inside);
          ++failures;
        }
      }
    }
  }
  // The raw outlines of 奥里森 / 奧里森 must trip the check.
  for (int language = 0; language < 2; ++language) {
    const auto& place = loading_ui::kScenes[0].places[language];
    Shot mask, raw;
    if (!Render(place, false, Painter::WordPass::mask, 1, &mask) ||
        !Render(place, false, Painter::WordPass::raw_stroke, 1, &raw)) {
      ++failures;
      continue;
    }
    // Same reach as the 100% check above.
    const int caught = StrokeInside(mask, raw, 4);
    std::fwprintf(stderr, L"raw outlines of %ls: %d pixels inside\n", place.name, caught);
    if (caught < 20) ++failures;
  }
  CoUninitialize();
  std::fwprintf(stderr, failures ? L"FAILED %d\n" : L"ok\n", failures);
  return failures ? 1 : 0;
}
