#ifndef STARBRIDGE_MIN_TRACK_WORK_AREA_H_
#define STARBRIDGE_MIN_TRACK_WORK_AREA_H_

#include <windows.h>

// Both sizes describe the outer window, in physical pixels (not client DIPs).
inline POINT ClampMinTrackToWork(POINT minimum, POINT work) {
  return {minimum.x < work.x ? minimum.x : work.x,
          minimum.y < work.y ? minimum.y : work.y};
}

#endif  // STARBRIDGE_MIN_TRACK_WORK_AREA_H_
