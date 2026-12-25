// Unit tests for PlacePopup geometry across edges, submenus, DPI, and monitors.
// Build: cl /nologo /EHsc /W4 /WX /std:c++17 popup_place_test.cpp && popup_place_test.exe
#include "popup_place.h"

#include <cmath>
#include <cstdio>

#define CHECK(cond, msg)                                           \
  do {                                                             \
    if (!(cond)) {                                                 \
      std::fprintf(stderr, "FAIL line %d: %s\n", __LINE__, msg);   \
      return 1;                                                    \
    }                                                              \
  } while (0)

static bool Near(double a, double b, double eps = 1e-6) {
  return std::fabs(a - b) <= eps;
}

volatile double zero_val = 0.0;

int main() {
  const PlaceRect work_100{0, 0, 1920, 1040, 1.0};
  const PopupMargins shadow{12, 8, 12, 16};
  const PopupMargins none{0, 0, 0, 0};

  // 1. Standard placement below anchor with shadow margins.
  {
    const PopupAnchor a{200, 100, 340, 128};
    const PopupPlaced p = PlacePopup(a, 180, 220, shadow, false, false, work_100);
    CHECK(!p.flipped_above && !p.flipped_left, "opens below and unflipped");
    CHECK(p.x == 200 - 12 && p.y == 128 + 2 - 8, "outer origin offset by shadow margins");
    CHECK(p.w == 180 + 24 && p.h == 220 + 24, "outer size includes margins");
    CHECK(Near(p.max_content_h, 220.0), "full height available");
  }

  // 2. Bottom-edge flip: not enough room below, plenty above.
  {
    const PopupAnchor a{300, 920, 440, 950};
    const PopupPlaced p = PlacePopup(a, 180, 240, shadow, false, false, work_100);
    CHECK(p.flipped_above, "flips above near bottom edge");
    CHECK(p.y == 920 - 2 - 240 - 8, "visible bottom sits gap_px above anchor top");
    CHECK(p.h == 240 + 24, "full height fits above");
    CHECK(Near(p.max_content_h, 240.0), "max_content_h is 240");
  }

  // 3. Taskbar work-area exclusion: anchor just above a 40 px bottom taskbar (work bottom = 1040).
  {
    const PopupAnchor a{300, 960, 440, 990};  // room_below = 1040 - 990 - 2 = 48 < 100
    const PopupPlaced p = PlacePopup(a, 160, 100, none, false, false, work_100);
    CHECK(p.flipped_above, "respects work area bottom above taskbar");
    CHECK(p.y + p.h <= 960, "stays above anchor and out of taskbar");
  }

  // 4. Top-edge clamp when prefer_above is set and popup is taller than room above.
  {
    const PopupAnchor a{300, 120, 440, 148};
    // prefer_above = true: room_above = 118 >= min_h (60), so stays above and shrinks to 118.
    const PopupPlaced p = PlacePopup(a, 180, 300, none, true, false, work_100);
    CHECK(p.flipped_above, "prefer_above honored when room_above >= min_h");
    CHECK(p.y == 0 && p.h == 118, "clamped to top edge with height 118");
    CHECK(Near(p.max_content_h, 118.0), "max_content_h reflects clamped height");
  }

  // 5. Top-edge fallback: prefer_above = true but room_above < min_h and room_below is larger -> opens below.
  {
    const PopupAnchor a{300, 30, 440, 56};  // room_above = 28 < 60, room_below = 982
    const PopupPlaced p = PlacePopup(a, 180, 200, none, true, false, work_100);
    CHECK(!p.flipped_above, "falls back below when top has less than min_h");
    CHECK(p.y == 58 && p.h == 200, "positioned cleanly below anchor");
  }

  // 6. Right-edge slide for non-submenu popup.
  {
    const PopupAnchor a{1820, 100, 1900, 128};
    const PopupPlaced p = PlacePopup(a, 240, 200, shadow, false, false, work_100);
    CHECK(!p.flipped_left, "non-submenu slides instead of marking flipped_left");
    CHECK(p.x + 12 + 240 == 1920, "visible right edge aligned to work area right");
    CHECK(p.x == 1920 - 240 - 12, "outer x includes left shadow margin");
  }

  // 7. Submenu normal placement (opens to right of anchor).
  {
    const PopupAnchor a{200, 180, 380, 206};
    const PopupPlaced p = PlacePopup(a, 160, 200, shadow, false, true, work_100);
    CHECK(!p.flipped_left && !p.flipped_above, "submenu opens right, aligned with anchor top");
    CHECK(p.x == 380 - 12 && p.y == 180 - 8, "submenu outer rect aligns visible left/top to anchor right/top");
    CHECK(p.w == 160 + 24 && p.h == 200 + 24, "submenu outer dimensions");
  }

  // 8. Submenu right-to-left flip near right screen edge.
  {
    const PopupAnchor a{1650, 200, 1830, 226};
    const PopupPlaced p = PlacePopup(a, 200, 240, shadow, false, true, work_100);
    CHECK(p.flipped_left, "submenu flips left when right side overflows");
    CHECK(p.x == 1650 - 200 - 12, "visible right edge meets anchor left");
    CHECK(p.y == 200 - 8, "submenu top stays aligned with anchor top");
  }

  // 9. Submenu near bottom edge clamps vertically to work area bottom.
  {
    const PopupAnchor a{400, 920, 580, 946};
    const PopupPlaced p = PlacePopup(a, 180, 250, none, false, true, work_100);
    CHECK(!p.flipped_above, "submenu never marks flipped_above");
    CHECK(p.y == 1040 - 250 && p.h == 250, "submenu clamped to bottom of work area");
  }

  // 10. Negative multi-monitor coordinates (monitor to the left of primary).
  {
    const PlaceRect left_mon{-1920, 100, 0, 1140, 1.0};
    const PopupAnchor a{-180, 220, -20, 246};
    const PopupPlaced p = PlacePopup(a, 220, 180, none, false, false, left_mon);
    CHECK(p.x == -220 && p.x + p.w == 0, "slides inside negative work area right bound");
    CHECK(p.y == 248 && p.h == 180, "vertical placement on negative monitor");

    const PopupPlaced sub = PlacePopup(a, 220, 180, none, false, true, left_mon);
    CHECK(sub.flipped_left, "submenu flips left on negative monitor");
    CHECK(sub.x == -180 - 220, "submenu left of anchor on negative monitor");
  }

  // 11. 125% DPI rounding (scale = 1.25).
  {
    const PlaceRect work_125{0, 0, 2400, 1300, 1.25};
    const PopupAnchor a{200, 300, 360, 335};
    const PopupMargins m{10, 6, 10, 14};
    // pm_l = floor(12.5 + 0.5) = 13, pm_t = floor(7.5 + 0.5) = 8, pm_r = 13, pm_b = floor(17.5 + 0.5) = 18
    // gap_px = floor(2.5 + 0.5) = 3, vis_w = ceil(181 * 1.25) = ceil(226.25) = 227
    // vis_h = ceil(200 * 1.25) = 250
    const PopupPlaced p = PlacePopup(a, 181, 200, m, false, false, work_125);
    CHECK(Near(p.scale, 1.25), "scale preserved at 125%");
    CHECK(p.x == 200 - 13 && p.y == 335 + 3 - 8, "125% DPI origin and margin rounding");
    CHECK(p.w == 227 + 26 && p.h == 250 + 26, "125% DPI ceil size and rounded margins");
    CHECK(Near(p.max_content_h, 250.0 / 1.25), "125% DPI max_content_h");
  }

  // 12. 150% DPI rounding (scale = 1.5).
  {
    const PlaceRect work_150{0, 0, 2880, 1560, 1.5};
    const PopupAnchor a{400, 1450, 620, 1490};
    const PopupMargins m{11, 7, 11, 15};
    // pm_l = floor(16.5 + 0.5) = 17, pm_t = floor(10.5 + 0.5) = 11, pm_b = floor(22.5 + 0.5) = 23
    // gap_px = floor(3.0 + 0.5) = 3, vis_w = ceil(200 * 1.5) = 300, vis_h = ceil(240 * 1.5) = 360
    const PopupPlaced p = PlacePopup(a, 200, 240, m, false, false, work_150);
    CHECK(p.flipped_above, "150% DPI bottom-edge flip");
    CHECK(p.x == 400 - 17, "150% DPI x with rounded left margin");
    CHECK(p.y == 1450 - 3 - 360 - 11, "150% DPI y above anchor");
    CHECK(p.w == 300 + 34 && p.h == 360 + 34, "150% DPI outer size");
    CHECK(Near(p.max_content_h, 240.0), "150% DPI max_content_h");
  }

  // 13. Zero margins (2003 skin) and NaN/bad input resilience.
  {
    const PopupAnchor a{100, 100, 200, 124};
    const PopupPlaced p = PlacePopup(a, 160, 120, none, false, false, work_100);
    CHECK(p.x == 100 && p.y == 126 && p.w == 160 && p.h == 120, "zero margins exact rect");

    const double nan = 0.0 / zero_val;
    const PopupPlaced bad = PlacePopup({nan, nan, nan, nan}, nan, -50, {nan, -5, 1e9, 0},
                                       false, false, PlaceRect{0, 0, 1920, 1040, nan});
    CHECK(bad.w >= 1 && bad.h >= 1 && bad.scale == 1.0, "NaN and negative inputs stay valid");
  }

  // 14. Very tall popup exceeds work area height -> clamped to work area height.
  {
    const PlaceRect short_work{0, 0, 1280, 400, 1.0};
    const PopupAnchor a{100, 180, 240, 204};
    const PopupPlaced p = PlacePopup(a, 200, 900, none, false, false, short_work);
    CHECK(p.h <= 400 && p.y >= 0 && p.y + p.h <= 400, "tall popup clamped strictly to work area");
    CHECK(p.max_content_h <= 400.0, "max_content_h clamped");
  }

  // 15. Extreme finite (1e15, -1e15), NaN, and Inf boundary inputs never overflow.
  {
    const double pos_inf = 1.0 / zero_val;
    const double neg_inf = -1.0 / zero_val;
    const double nan = 0.0 / zero_val;

    const PopupPlaced huge_pos = PlacePopup({1e15, 1e15, 1e15, 1e15}, 180, 200, none,
                                            false, false, work_100);
    CHECK(huge_pos.x >= 0 && huge_pos.x + huge_pos.w <= 1920, "1e15 normal popup x in work area");
    CHECK(huge_pos.y >= 0 && huge_pos.y + huge_pos.h <= 1040, "1e15 normal popup y in work area");
    CHECK(huge_pos.w == 180 && huge_pos.h >= 1, "1e15 normal popup size valid");

    const PopupPlaced huge_neg = PlacePopup({-1e15, -1e15, -1e15, -1e15}, 180, 200, none,
                                            false, false, work_100);
    CHECK(huge_neg.x == 0 && huge_neg.y == 0, "-1e15 normal popup clamped to top-left");
    CHECK(huge_neg.w == 180 && huge_neg.h >= 1, "-1e15 normal popup size valid");

    const PopupPlaced sub_huge_pos = PlacePopup({1e15, 1e15, 1e15, 1e15}, 180, 200, none,
                                                false, true, work_100);
    CHECK(sub_huge_pos.x >= 0 && sub_huge_pos.x + sub_huge_pos.w <= 1920, "1e15 submenu x in work area");
    CHECK(sub_huge_pos.y >= 0 && sub_huge_pos.y + sub_huge_pos.h <= 1040, "1e15 submenu y in work area");

    const PopupPlaced sub_huge_neg = PlacePopup({-1e15, -1e15, -1e15, -1e15}, 180, 200, none,
                                                false, true, work_100);
    CHECK(sub_huge_neg.x == 0 && sub_huge_neg.y == 0, "-1e15 submenu clamped to top-left");
    CHECK(!sub_huge_neg.flipped_left, "-1e15 submenu does not overflow left_x comparison");

    const PopupPlaced inf_p = PlacePopup({pos_inf, neg_inf, pos_inf, neg_inf}, pos_inf, neg_inf,
                                         {pos_inf, neg_inf, nan, 0}, false, true, work_100);
    CHECK(inf_p.w >= 1 && inf_p.h >= 1, "Inf inputs produce valid dimensions");
    CHECK(std::isfinite(inf_p.max_content_h) && inf_p.max_content_h >= 1.0, "Inf max_content_h finite");

    const PopupPlaced nan_sub = PlacePopup({nan, nan, nan, nan}, nan, nan, none,
                                           true, true, work_100);
    CHECK(nan_sub.x >= 0 && nan_sub.y >= 0 && nan_sub.w >= 1 && nan_sub.h >= 1,
          "NaN submenu stays valid inside work area");
  }

  std::printf("popup_place_test: all checks passed\n");
  return 0;
}
