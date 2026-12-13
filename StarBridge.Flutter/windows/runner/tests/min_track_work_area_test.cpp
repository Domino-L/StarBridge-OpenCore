#include "min_track_work_area.h"

#include <cstdlib>

void Check(POINT minimum, POINT work, POINT expected) {
  const auto actual = ClampMinTrackToWork(minimum, work);
  if (actual.x != expected.x || actual.y != expected.y) std::abort();
}

int main() {
  Check({900, 620}, {1920, 1040}, {900, 620});
  Check({1125, 775}, {1024, 728}, {1024, 728});
  Check({1125, 775}, {1024, 900}, {1024, 775});
  Check({1125, 775}, {1400, 728}, {1125, 728});
  return 0;
}
