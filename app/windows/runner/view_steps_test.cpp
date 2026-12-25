// Unit tests for ViewStep (13 S53e): new Flutter surfaces over the perf probe's drag, counted.
// Build: cl /nologo /EHsc /W4 /WX /std:c++17 view_steps_test.cpp && view_steps_test.exe
#include "view_steps.h"

#include <climits>
#include <cstdio>

#define CHECK(cond, msg)                                                 \
  do {                                                                   \
    if (!(cond)) {                                                       \
      std::fprintf(stderr, "FAIL line %d: %s\n", __LINE__, msg);         \
      return 1;                                                          \
    }                                                                    \
  } while (0)

int main() {
  // The probe's drag (perf_probe.dart): 1000 x 620 plus 80 x 84 shadow, 4 x 3 px a step, 120 steps out and back.
  int cw = 1080, ch = 704;
  int surfaces = 0, exact = 0, lw = 1080, lh = 704;
  for (int n = 0; n < 240; n++) {
    const int i = n < 120 ? n : 240 - n;
    const int w = 1080 + 4 * i, h = 704 + 3 * i;
    const int nw = ViewStep(cw, w, 256), nh = ViewStep(ch, h, 256);
    if (nw != cw || nh != ch) {
      surfaces++;
    }
    if (w != lw || h != lh) {
      exact++;
    }
    lw = w;
    lh = h;
    cw = nw;
    ch = nh;
    CHECK(cw >= w && ch >= h, "the view always covers the client area");
    CHECK(cw - w < 3 * 256 && ch - h < 3 * 256, "at most three steps left over");
  }
  // without steps the engine makes a new surface and waits for its frame at each size; with them only a few
  CHECK(exact >= 230, "the drag has a new size at every step");
  CHECK(surfaces <= 8, "at most 8 new surfaces for 480 x 360 px out and back");
  // a step on a step border keeps the surface; one px more makes the next
  CHECK(ViewStep(1280, 1280, 256) == 1280, "on the border");
  CHECK(ViewStep(1280, 1281, 256) == 1536, "one px over the border");
  // shrinking: kept until two steps are left over, then the next step up from the new size
  CHECK(ViewStep(1536, 1100, 256) == 1536, "small shrink keeps the surface");
  CHECK(ViewStep(1536, 1000, 256) == 1024, "large shrink makes a smaller one");

  // hostile sizes: a broken size is given back as it is, never wraps; a broken have still covers want
  CHECK(ViewStep(1280, 0, 256) == 0, "zero");
  CHECK(ViewStep(1280, -5, 256) == -5, "negative");
  CHECK(ViewStep(0, INT_MAX, 256) == INT_MAX, "huge: no overflow");
  CHECK(ViewStep(0, INT_MAX - 255, 256) == INT_MAX - 255, "huge: no overflow at the edge");
  CHECK(ViewStep(INT_MIN, 1000, 256) == 1024, "a broken have below want grows");
  CHECK(ViewStep(INT_MAX, 1000, 256) == 1024, "a broken huge have shrinks");
  CHECK(ViewStep(-1, 1, 256) == 256, "the smallest client");
  CHECK(ViewStep(1280, 1000, 0) == 1000 && ViewStep(1280, 1000, -256) == 1000, "no step: exact");
  for (int want = 1; want < 40000; want += 7) {
    const int haves[] = {0, 1, want - 1, want, want + 1, want + 511, want + 512, want + 513, 40000, INT_MAX, INT_MIN};
    for (const int have : haves) {
      const int v = ViewStep(have, want, 256);
      CHECK(v >= want, "never smaller than the client");
      CHECK(v - want < 3 * 256, "at most three steps over");
    }
  }

  // quick turns around one border: one surface, then none (no new surface at each turn)
  int alt = 0, ah = 1280;
  for (int n = 0; n < 1000; n++) {
    const int nh = ViewStep(ah, n % 2 == 0 ? 1281 : 1279, 256);
    if (nh != ah) {
      alt++;
    }
    ah = nh;
  }
  CHECK(alt == 1, "grow and shrink by a px in turns: one new surface");
  // turns of 40 px across a border, 300 turns: the surface stays after the first
  alt = 0;
  ah = 1024;
  for (int n = 0; n < 300; n++) {
    const int nh = ViewStep(ah, n % 2 == 0 ? 1044 : 1004, 256);
    if (nh != ah) {
      alt++;
    }
    ah = nh;
  }
  CHECK(alt == 1, "turns across a border: one new surface");
  std::printf("view_steps_test: all passed (%d surfaces, %d sizes)\n", surfaces, exact);
  return 0;
}
