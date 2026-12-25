// Unit tests for PlaceWindow (13 S50, S52, S53) with made-up monitors.
// Build: cl /nologo /EHsc /W4 /WX /std:c++17 window_place_test.cpp && window_place_test.exe
#include "window_place.h"

#include <cstdio>

#define CHECK(cond, msg)                                                 \
  do {                                                                   \
    if (!(cond)) {                                                       \
      std::fprintf(stderr, "FAIL line %d: %s\n", __LINE__, msg);         \
      return 1;                                                          \
    }                                                                    \
  } while (0)

// Not a constant expression: the compiler keeps the NaN for the run.
volatile double zero = 0.0;

int main() {
  const PlaceRect primary{0, 0, 1920, 1040};
  const PlaceRect right{1920, 0, 3840, 1040};
  const PlaceRect left{-1280, 200, 0, 984};  // a monitor left of the primary: negative x
  const PlaceRect main_win{300, 100, 1300, 700};
  const double none = -100000;

  // 1. A kept place on the primary stays.
  {
    const Placed p = PlaceWindow(500, 300, 290, 640, false, 0, 0, {primary, right}, primary, main_win);
    CHECK(p.x == 500 && p.y == 300, "kept place on the main monitor");
  }
  // 2. A kept place on a second monitor stays there, also when the main window is on the primary.
  {
    const Placed p = PlaceWindow(2500, 100, 290, 640, false, 0, 0, {primary, right}, primary, main_win);
    CHECK(p.x == 2500 && p.y == 100, "kept place on the second monitor");
  }
  // 3. A monitor left of the primary (negative x) keeps its windows.
  {
    const Placed p = PlaceWindow(-900, 300, 290, 640, false, 0, 0, {primary, left}, primary, main_win);
    CHECK(p.x == -900 && p.y == 300, "kept place on a monitor at negative x");
  }
  // 4. The monitor is gone: placed as new, beside the main window on its monitor.
  {
    const Placed p = PlaceWindow(2500, 100, 290, 640, false, 0, 0, {primary}, primary, main_win);
    CHECK(p.x == 1300 && p.y == 100, "gone monitor: beside the main window");
  }
  // 5. No place kept: beside, right first.
  {
    const Placed p = PlaceWindow(none, none, 290, 640, false, 0, 0, {primary}, primary, main_win);
    CHECK(p.x == 1300 && p.y == 100, "no place: right of the main window");
  }
  // 6. No room on the right: left of the main window.
  {
    const PlaceRect wide{1000, 100, 1800, 700};
    const Placed p = PlaceWindow(none, none, 290, 640, false, 0, 0, {primary}, primary, wide);
    CHECK(p.x == 710 && p.y == 100, "no room right: left of the main window");
  }
  // 7. Centred windows ignore a kept place (S52) and stay on the main window's work area.
  {
    const Placed p = PlaceWindow(2500, 100, 580, 590, true, 0, 0, {primary, right}, primary, main_win);
    CHECK(p.x == 670 && p.y == 225, "centred on the main window's monitor");
  }
  // 8. A kept place half off its monitor is pulled fully onto it.
  {
    const Placed p = PlaceWindow(3600, 900, 290, 640, false, 0, 0, {primary, right}, primary, main_win);
    CHECK(p.x == 3840 - 290 && p.y == 1040 - 640, "pulled onto its own monitor");
  }
  // 9. A window larger than a small work area is cut to it (1024 x 768 screen).
  {
    const PlaceRect small{0, 0, 1024, 728};
    const Placed p = PlaceWindow(none, none, 1480, 940, false, 0, 0, {small}, small, PlaceRect{0, 0, 1024, 728});
    CHECK(p.w == 1024 && p.h == 728 && p.x == 0 && p.y == 0, "cut to a small screen");
  }
  // 10. Top bar point off every monitor (title above the screen): placed as new.
  {
    const Placed p = PlaceWindow(500, -400, 290, 640, false, 0, 0, {primary}, primary, main_win);
    CHECK(p.x == 1300 && p.y == 100, "title row off screen: placed as new");
  }
  // 11. Small screens in logical px (taskbar 40 physical): the minimum never exceeds the work area (S53b).
  {
    const PlaceRect at125{0, 0, 1366 / 1.25, 728 / 1.25};   // 1366 x 768 at 125 %
    const PlaceRect at175{0, 0, 1920 / 1.75, 1040 / 1.75};  // 1920 x 1080 at 175 %
    const PlaceRect small{0, 0, 1024, 728};                 // 1024 x 768 at 100 %
    double w = 1000, h = 600;
    FitMinimum(w, h, at125);
    CHECK(w == 1000 && h == 728 / 1.25, "1366 x 768 at 125 %: minimum height cut to 582.4");
    w = 1000, h = 600;
    FitMinimum(w, h, at175);
    CHECK(w == 1000 && h == 1040 / 1.75, "1920 x 1080 at 175 %: minimum height cut to 594.3");
    w = 1000, h = 600;
    FitMinimum(w, h, small);
    CHECK(w == 1000 && h == 600, "1024 x 768: the minimum fits");
    const Placed p = PlaceMain(-100000, -100000, 1480, 940, {at125}, at125);
    CHECK(p.w <= 1366 / 1.25 && p.h <= 728 / 1.25 && p.x >= 0 && p.y >= 0, "main window inside 1366 x 768 at 125 %");
  }
  // 12. The main window keeps its place on a second monitor (S51).
  {
    const Placed p = PlaceMain(2200, 80, 1480, 940, {primary, right}, primary);
    CHECK(p.x == 2200 && p.y == 80, "main window kept on the second monitor");
  }
  // 13. Its monitor is gone: the middle of the primary work area.
  {
    const Placed p = PlaceMain(2200, 80, 1480, 940, {primary}, primary);
    CHECK(p.x == 220 && p.y == 50, "main window centred when its monitor is gone");
  }
  // 14. Kept place half off the screen: pulled fully on (title bar reachable).
  {
    const Placed p = PlaceMain(1000, 600, 1480, 940, {primary}, primary);
    CHECK(p.x == 440 && p.y == 100, "main window pulled onto the screen");
  }
  // 15. Broken values (a hand edited profile, a bad call): never NaN, never a negative or zero size.
  {
    const double nan = 0.0 / zero;
    const Placed a = PlaceWindow(100, 100, nan, -500, false, 0, 0, {primary}, primary, main_win);
    CHECK(a.w == 50 && a.h == 50, "NaN and negative sizes become the smallest window");
    const Placed b = PlaceWindow(100, 100, 290, 640, true, nan, -nan, {primary}, primary, main_win);
    CHECK(b.x == (1920 - 290) / 2 && b.y == (1040 - 640) / 2, "NaN shift counts as none");
    const Placed c = PlaceWindow(nan, nan, 290, 640, false, 0, 0, {primary}, primary, main_win);
    CHECK(c.x == 1300 && c.y == 100, "NaN place: placed as new");
    const Placed d = PlaceMain(2e9, -2e9, 1e12, 1e12, {primary}, primary);
    CHECK(d.x == 0 && d.y == 0 && d.w == 1920 && d.h == 1040, "huge values: cut to the work area");
  }
  // 16. Mixed-DPI multi-monitor: primary 100% (96 DPI) + secondary right 150% (144 DPI).
  {
    const PlaceRect p100{0, 0, 1920, 1040, 1.0};
    const PlaceRect r150{1920, 0, 4480, 1400, 1.5};        // 2560 x 1400 physical = 1706.67 x 933.33 logical
    const PlaceRect r150_small{1920, 0, 3840, 1040, 1.5};  // 1920 x 1040 physical = 1280 x 693.33 logical
    // Restore main window saved on 150% right monitor while app starts on 100% primary.
    const Placed p = PlaceMain(2020, 100, 1000, 600, {p100, r150}, p100);
    CHECK(p.x == 2020 && p.y == 100 && p.w == 1000 && p.h == 600 && p.scale == 1.5,
          "mixed-DPI restore onto 150% right monitor keeps exact coords and scale");
    // Exact round-trip through OuterWindowRect and VisibleFromOuter with asymmetric margins (40, 28, 40, 56).
    const PhysicalRect outer = OuterWindowRect(p, 40, 28, 40, 56);
    CHECK(outer.x == 1960 && outer.y == 58 && outer.w == 1620 && outer.h == 1026,
          "150% outer window rect uses target monitor scale");
    const Placed back = VisibleFromOuter(outer.x, outer.y, outer.x + outer.w, outer.y + outer.h, 40, 28, 40, 56, 1.5);
    CHECK(back.x == 2020 && back.y == 100 && back.w == 1000 && back.h == 600,
          "150% save/restore round-trip has zero drift");
    // Oversized window (1480 x 940 logical) on 1080p 150% secondary clamps to its logical work area (1280 x 693.33).
    const Placed fit = PlaceMain(1950, 20, 1480, 940, {p100, r150_small}, p100);
    CHECK(fit.scale == 1.5 && fit.x == 1920 && fit.y == 0 && fit.w == 1280 &&
              std::fabs(fit.h - 1040.0 / 1.5) < 1e-9,
          "oversized window clamps to 150% monitor logical work area");
    const PhysicalRect fit_outer = OuterWindowRect(fit, 40, 28, 40, 56);
    CHECK(fit_outer.x + 60 == 1920 && fit_outer.y + 42 == 0 && fit_outer.w - 120 == 1920 && fit_outer.h - 126 == 1040,
          "clamped 150% physical visible rect matches work area exactly");
    // Half-off window on 150% right monitor pulls fully onto r150 (1500 x 900 physical).
    const Placed pull = PlaceMain(3500, 1000, 1000, 600, {p100, r150}, p100);
    CHECK(pull.scale == 1.5 && pull.x == 4480 - 1500 && pull.y == 1400 - 900,
          "half-off 150% window pulled onto right monitor using 150% physical size");
  }
  // 17. Mixed-DPI negative-coordinate monitors: left secondary (negative x) and top secondary (negative y) at 150%.
  {
    const PlaceRect p100{0, 0, 1920, 1040, 1.0};
    const PlaceRect left150{-2560, 0, 0, 1400, 1.5};
    const PlaceRect top150{0, -1440, 2560, -40, 1.5};
    const Placed l = PlaceMain(-1800, 120, 290, 640, {p100, left150, top150}, p100);
    CHECK(l.scale == 1.5 && l.x == -1800 && l.y == 120 && l.w == 290 && l.h == 640,
          "kept place on 150% left monitor (negative x)");
    const PhysicalRect lo = OuterWindowRect(l, 40, 28, 40, 56);
    CHECK(lo.x == -1860 && lo.y == 78 && lo.w == 555 && lo.h == 1086,
          "negative-x 150% outer rect");
    const Placed lb = VisibleFromOuter(lo.x, lo.y, lo.x + lo.w, lo.y + lo.h, 40, 28, 40, 56, 1.5);
    CHECK(lb.x == -1800 && lb.y == 120 && lb.w == 290 && lb.h == 640,
          "negative-x 150% round-trip has zero drift");
    // Half-off right/bottom edge of left150 (-250 + 217.5 = -32.5 inside left150).
    const Placed lpull = PlaceMain(-250, 800, 290, 640, {p100, left150}, p100);
    CHECK(lpull.scale == 1.5 && lpull.x == -435 && lpull.y == 440,
          "half-off window on negative-x 150% monitor pulled fully inside");
    // Top secondary monitor (negative y) at 150%.
    const Placed t = PlaceMain(400, -1300, 1000, 600, {p100, top150}, p100);
    CHECK(t.scale == 1.5 && t.x == 400 && t.y == -1300 && t.w == 1000 && t.h == 600,
          "kept place on 150% top monitor (negative y)");
    const PhysicalRect to = OuterWindowRect(t, 40, 28, 40, 56);
    const Placed tb = VisibleFromOuter(to.x, to.y, to.x + to.w, to.y + to.h, 40, 28, 40, 56, 1.5);
    CHECK(tb.x == 400 && tb.y == -1300 && tb.w == 1000 && tb.h == 600,
          "negative-y 150% round-trip has zero drift");
    const Placed tpull = PlaceMain(400, -500, 1000, 600, {p100, top150}, p100);
    CHECK(tpull.scale == 1.5 && tpull.x == 400 && tpull.y == -940,
          "half-off bottom edge of negative-y 150% monitor pulled fully inside");
  }
  // 18. Mixed-DPI seam order independence and high-to-low DPI seam (no dead zone).
  {
    const PlaceRect p100{0, 0, 1920, 1040, 1.0};
    const PlaceRect r150{1920, 0, 4480, 1400, 1.5};
    // Window clearly on p100 near the seam (origin 1300, center 1800 < 1920): order of works must not matter.
    const Placed a = PlaceMain(1300, 100, 1000, 600, {p100, r150}, p100);
    const Placed b = PlaceMain(1300, 100, 1000, 600, {r150, p100}, p100);
    CHECK(a.scale == 1.0 && b.scale == 1.0 && a.x == 920 && b.x == 920,
          "monitor lookup across mixed-DPI seam is order-independent");
    // High-to-low seam: primary 150% + right 100%, window origin 2000 on primary150 (150% center 2750 > 2560, 100% center 2500 < 2560).
    const PlaceRect p150{0, 0, 2560, 1400, 1.5};
    const PlaceRect r100{2560, 0, 4480, 1040, 1.0};
    const Placed seam = PlaceMain(2000, 100, 1000, 600, {p150, r100}, p150);
    CHECK(seam.scale == 1.5 && seam.x == 2560 - 1500 && seam.y == 100,
          "high-to-low DPI seam has no dead zone");
  }
  // 19. Further window placement on mixed-DPI monitors (beside main, centred with logical shift, cross-monitor keep).
  {
    const PlaceRect p100{0, 0, 1920, 1040, 1.0};
    const PlaceRect r150{1920, 0, 4480, 1400, 1.5};
    const PlaceRect main_on_r150{2100, 100, 3600, 1000, 1.5};
    // New Games window (290 x 640 logical = 435 x 960 physical) opens flush beside main on 150% monitor.
    const Placed beside = PlaceWindow(none, none, 290, 640, false, 0, 0, {p100, r150}, r150, main_on_r150);
    CHECK(beside.scale == 1.5 && beside.x == 3600 && beside.y == 100 && beside.w == 290 && beside.h == 640,
          "new window beside main touches right edge at 150% DPI");
    // No room on right on 150% monitor: opens flush on left of main (main.left - 435).
    const PlaceRect wide_r150{2800, 100, 4300, 1000, 1.5};
    const Placed left_side = PlaceWindow(none, none, 290, 640, false, 0, 0, {p100, r150}, r150, wide_r150);
    CHECK(left_side.scale == 1.5 && left_side.x == 2800 - 435 && left_side.y == 100,
          "no room right on 150% monitor: flush left of main");
    // Centred window with logical shift (28, 28) on 150% monitor shifts by (42, 42) physical px.
    const Placed cen = PlaceWindow(none, none, 500, 400, true, 28, 28, {p100, r150}, r150, main_on_r150);
    CHECK(cen.scale == 1.5 && cen.x == 1920 + (2560 - 750) / 2.0 + 42 && cen.y == (1400 - 600) / 2.0 + 42,
          "centred window on 150% monitor applies scaled logical shift");
    // Main on 100% primary, Games kept on 150% right monitor: opens on right monitor with scale 1.5.
    const Placed cross = PlaceWindow(2200, 120, 290, 640, false, 0, 0, {p100, r150}, p100, main_win);
    CHECK(cross.scale == 1.5 && cross.x == 2200 && cross.y == 120,
          "kept further window on 150% secondary uses secondary monitor scale");
  }
  // 20. Fractional DPI (125%, 175%) clamping, FitMinimum with physical work area + scale, and hostile scale safety.
  {
    const PlaceRect phys125{0, 0, 1366, 728, 1.25};
    const PlaceRect phys175{1920, 0, 3840, 1040, 1.75};
    double w = 1000, h = 600;
    FitMinimum(w, h, phys125);
    CHECK(w == 1000 && std::fabs(h - 728.0 / 1.25) < 1e-9, "FitMinimum on physical 125% work area");
    w = 1000;
    h = 600;
    FitMinimum(w, h, phys175);
    CHECK(w == 1000 && std::fabs(h - 1040.0 / 1.75) < 1e-9, "FitMinimum on physical 175% work area");
    // Right-edge clamp at 175% DPI where 290 * 1.75 = 507.5: outer visible right edge must never exceed 3840.
    const Placed edge175 = PlaceMain(3600, 100, 290, 400, {phys125, phys175}, phys125);
    const PhysicalRect o175 = OuterWindowRect(edge175, 40, 28, 40, 56);
    const int pm_l = static_cast<int>(std::floor(40 * 1.75 + 0.5));
    const int pm_r = static_cast<int>(std::floor(40 * 1.75 + 0.5));
    const int vis_l = o175.x + pm_l;
    const int vis_r = o175.x + o175.w - pm_r;
    CHECK(vis_r == 3840 && vis_l >= 1920, "175% right-edge clamp never overflows by 1 px");
    // Multi-step zero-drift round-trip across 100%, 125%, 150%, 175%, 200% DPI.
    const double scales[] = {1.0, 1.25, 1.5, 1.75, 2.0};
    for (double sc : scales) {
      const PlaceRect mon{-3000, -1500, 3000, 1500, sc};
      double sx = -1200, sy = -400, sw = 1000, sh = 600;
      for (int step = 0; step < 5; step++) {
        const Placed pl = PlaceMain(sx, sy, sw, sh, {mon}, mon);
        const PhysicalRect orct = OuterWindowRect(pl, 40, 28, 40, 56);
        const Placed saved = VisibleFromOuter(orct.x, orct.y, orct.x + orct.w, orct.y + orct.h, 40, 28, 40, 56, sc);
        sx = std::round(saved.x);
        sy = std::round(saved.y);
        sw = std::round(saved.w);
        sh = std::round(saved.h);
      }
      CHECK(sx == -1200 && sy == -400 && sw == 1000 && sh == 600,
            "5x save/restore cycle has zero drift at every DPI scale");
    }
    // Hostile scales (0, negative, NaN) safely fall back to 1.0.
    const double nan = 0.0 / zero;
    const PlaceRect bad_scale{0, 0, 1920, 1040, nan};
    CHECK(bad_scale.SafeScale() == 1.0, "NaN scale falls back to 1.0");
    const PlaceRect zero_scale{0, 0, 1920, 1040, 0.0};
    CHECK(zero_scale.SafeScale() == 1.0, "zero scale falls back to 1.0");
  }
  std::printf("window_place_test: all checks passed\n");
  return 0;
}
