// Unit tests for SnapMove, SnapSize and SizingEdges (13 S53f docking) with made-up windows and a work area.
// Build: cl /nologo /EHsc /W4 /WX /std:c++17 window_snap_test.cpp && window_snap_test.exe
#include "window_snap.h"

#include <climits>
#include <cstdio>

#define CHECK(cond, msg)                                                 \
  do {                                                                   \
    if (!(cond)) {                                                       \
      std::fprintf(stderr, "FAIL line %d: %s\n", __LINE__, msg);         \
      return 1;                                                          \
    }                                                                    \
  } while (0)

namespace {

bool Same(const SnapRect& a, const SnapRect& b) {
  return a.left == b.left && a.top == b.top && a.right == b.right && a.bottom == b.bottom;
}

SnapRect At(int x, int y, int w, int h) { return {x, y, x + w, y + h}; }

}  // namespace

int main() {
  const SnapRect work{0, 0, 1920, 1040};
  const SnapRect none{0, 0, 0, 0};
  const int d = 6;
  // The other window: visible 1000 x 600 at 300, 100.
  const std::vector<SnapRect> main_win{At(300, 100, 1000, 600)};

  // 1. Side by side: the left edge 5 px right of the other's right edge sticks to it; 6 px stays free.
  {
    const SnapRect r = SnapMove(At(1305, 150, 290, 400), work, main_win, d);
    CHECK(Same(r, At(1300, 150, 290, 400)), "left edge sticks to the other's right edge at 5 px");
    const SnapRect f = SnapMove(At(1306, 150, 290, 400), work, main_win, d);
    CHECK(Same(f, At(1306, 150, 290, 400)), "6 px stays free");
    const SnapRect in = SnapMove(At(1296, 150, 290, 400), work, main_win, d);
    CHECK(Same(in, At(1300, 150, 290, 400)), "4 px over the edge: pushed out to touch");
  }
  // 2. The right edge to the other's left edge (left of the main window).
  {
    const SnapRect r = SnapMove(At(8, 150, 290, 400), work, main_win, d);
    CHECK(Same(r, At(10, 150, 290, 400)), "right edge sticks to the other's left edge");
  }
  // 3. Same edges: left to left, right to right, top to top, bottom to bottom.
  {
    // under the other within the snap distance: the top edge sticks to its bottom edge as well
    CHECK(Same(SnapMove(At(303, 703, 400, 200), work, main_win, d), At(300, 700, 400, 200)), "left to left");
    CHECK(Same(SnapMove(At(898, 703, 400, 200), work, main_win, d), At(900, 700, 400, 200)), "right to right");
    // beside the other within the snap distance: the left edge sticks to its right edge as well
    CHECK(Same(SnapMove(At(1303, 97, 290, 400), work, main_win, d), At(1300, 100, 290, 400)), "top to top");
    CHECK(Same(SnapMove(At(1303, 302, 290, 400), work, main_win, d), At(1300, 300, 290, 400)), "bottom to bottom");
    // a gap of 20 px beside the other: no overlap on the x axis, so its top edge is no edge for this one
    CHECK(Same(SnapMove(At(1320, 97, 290, 400), work, main_win, d), At(1320, 97, 290, 400)), "no top stick across a gap");
  }
  // 4. Above and below: the top edge to the other's bottom edge, the bottom edge to its top edge.
  {
    CHECK(Same(SnapMove(At(500, 703, 400, 200), work, main_win, d), At(500, 700, 400, 200)), "top to the other's bottom");
    const std::vector<SnapRect> low{At(300, 500, 1000, 400)};
    CHECK(Same(SnapMove(At(500, 297, 400, 200), work, low, d), At(500, 300, 400, 200)), "bottom to the other's top");
  }
  // 5. No overlap on the other axis: far above or below, no side by side stick.
  {
    const SnapRect r = SnapMove(At(1303, 800, 290, 200), work, main_win, d);
    CHECK(Same(r, At(1303, 800, 290, 200)), "below the other: its right edge is no edge for this one");
    const SnapRect near = SnapMove(At(1303, 705, 290, 200), work, main_win, d);
    CHECK(Same(near, At(1300, 700, 290, 200)), "within the snap distance below: corner to corner");
  }
  // 6. The work area: only the same edges (the window stays inside).
  {
    CHECK(Same(SnapMove(At(4, 500, 290, 300), work, {}, d), At(0, 500, 290, 300)), "left edge to the work area");
    CHECK(Same(SnapMove(At(-3, 500, 290, 300), work, {}, d), At(0, 500, 290, 300)), "3 px outside: pulled in");
    CHECK(Same(SnapMove(At(1628, 500, 290, 300), work, {}, d), At(1630, 500, 290, 300)), "right edge to the work area");
    CHECK(Same(SnapMove(At(800, 2, 290, 300), work, {}, d), At(800, 0, 290, 300)), "top edge to the work area");
    CHECK(Same(SnapMove(At(800, 744, 290, 300), work, {}, d), At(800, 740, 290, 300)), "bottom edge to the taskbar");
    CHECK(Same(SnapMove(At(-287, 500, 290, 300), work, {}, d), At(-287, 500, 290, 300)),
          "right edge near the work area's left edge: no side by side stick to the screen");
    CHECK(Same(SnapMove(At(3, 3, 290, 300), work, {}, d), At(0, 0, 290, 300)), "into the corner");
  }
  // 7. The nearest edge wins on each axis.
  {
    const std::vector<SnapRect> two{At(300, 100, 1000, 600), At(1302, 100, 400, 600)};
    // left edge 1304: 4 px from the first's right edge, 2 px from the second's left edge
    CHECK(Same(SnapMove(At(1304, 300, 290, 200), work, two, d), At(1302, 300, 290, 200)), "the nearer of two edges");
    // the work area and a window: the window's edge is nearer
    const std::vector<SnapRect> edge{At(3, 100, 200, 600)};
    CHECK(Same(SnapMove(At(2, 300, 290, 200), work, edge, d), At(3, 300, 290, 200)), "nearer window edge over the screen");
    CHECK(Same(SnapMove(At(1, 300, 290, 200), work, edge, d), At(0, 300, 290, 200)), "nearer screen edge over the window");
  }
  // 8. A monitor left of the primary: negative coordinates.
  {
    const SnapRect left{-1280, 200, 0, 984};
    const std::vector<SnapRect> other{At(-1000, 300, 400, 400)};
    CHECK(Same(SnapMove(At(-1276, 500, 200, 200), left, {}, d), At(-1280, 500, 200, 200)), "negative work area edge");
    CHECK(Same(SnapMove(At(-597, 300, 200, 200), left, other, d), At(-600, 300, 200, 200)), "negative window edge");
  }
  // 9. Nothing to stick to: unchanged (no work area, no other windows).
  {
    CHECK(Same(SnapMove(At(3, 3, 290, 300), none, {}, d), At(3, 3, 290, 300)), "no work area");
    CHECK(Same(SnapMove(At(3, 3, 290, 300), work, {}, 0), At(3, 3, 290, 300)), "no snap distance");
  }

  // 10. SizingEdges: the WMSZ_ values of WM_SIZING.
  {
    CHECK(SizingEdges(1) == kSnapLeft && SizingEdges(2) == kSnapRight, "left, right");
    CHECK(SizingEdges(3) == kSnapTop && SizingEdges(6) == kSnapBottom, "top, bottom");
    CHECK(SizingEdges(4) == (kSnapTop | kSnapLeft) && SizingEdges(5) == (kSnapTop | kSnapRight), "top corners");
    CHECK(SizingEdges(7) == (kSnapBottom | kSnapLeft) && SizingEdges(8) == (kSnapBottom | kSnapRight), "bottom corners");
    CHECK(SizingEdges(0) == 0 && SizingEdges(9) == 0 && SizingEdges(-1) == 0, "anything else moves no edge");
  }
  // 11. Sizing: only the dragged edges stick.
  {
    // right edge 3 px left of the other's left edge
    const SnapRect r = SnapSize(At(10, 150, 287, 400), kSnapRight, work, main_win, d, 100, 100);
    CHECK(Same(r, At(10, 150, 290, 400)), "dragged right edge sticks to the other's left edge");
    // the left edge is near the work area too, but it is not dragged
    const SnapRect l = SnapSize(At(3, 150, 294, 400), kSnapRight, work, main_win, d, 100, 100);
    CHECK(Same(l, SnapRect{3, 150, 300, 550}), "an edge not dragged stays");
    // dragged left edge to the other's right edge and to the work area
    CHECK(Same(SnapSize(SnapRect{1304, 150, 1600, 550}, kSnapLeft, work, main_win, d, 100, 100),
               SnapRect{1300, 150, 1600, 550}),
          "dragged left edge to the other's right edge");
    CHECK(Same(SnapSize(SnapRect{5, 150, 600, 550}, kSnapLeft, work, {}, d, 100, 100), SnapRect{0, 150, 600, 550}),
          "dragged left edge to the work area");
    // top and bottom
    CHECK(Same(SnapSize(SnapRect{500, 704, 900, 900}, kSnapTop, work, main_win, d, 100, 100), SnapRect{500, 700, 900, 900}),
          "dragged top edge to the other's bottom edge");
    CHECK(Same(SnapSize(SnapRect{1320, 120, 1600, 1036}, kSnapBottom, work, main_win, d, 100, 100),
               SnapRect{1320, 120, 1600, 1040}),
          "dragged bottom edge to the taskbar");
    // a corner: both dragged edges
    CHECK(Same(SnapSize(SnapRect{1320, 120, 1916, 1035}, kSnapRight | kSnapBottom, work, main_win, d, 100, 100),
               SnapRect{1320, 120, 1920, 1040}),
          "bottom right corner into the work area's corner");
    // the work area by the same edge only: a right edge near the work area's left edge stays
    CHECK(Same(SnapSize(SnapRect{-400, 150, 3, 550}, kSnapRight, work, {}, d, 100, 100), SnapRect{-400, 150, 3, 550}),
          "right edge near the screen's left edge stays");
    // no overlap: the other window's edges do not count
    CHECK(Same(SnapSize(SnapRect{10, 800, 297, 900}, kSnapRight, work, main_win, d, 100, 100),
               SnapRect{10, 800, 297, 900}),
          "no overlap, no stick");
  }
  // 12. Sizing never below the smallest size.
  {
    // the right edge would stick 4 px left, which makes the window 296 wide with a smallest size of 298
    const std::vector<SnapRect> other{At(304, 100, 400, 400)};
    CHECK(Same(SnapSize(SnapRect{8, 150, 308, 400}, kSnapRight, work, other, d, 298, 100), SnapRect{8, 150, 308, 400}),
          "a stick under the smallest width is left out");
    CHECK(Same(SnapSize(SnapRect{8, 150, 308, 400}, kSnapRight, work, other, d, 296, 100), SnapRect{8, 150, 304, 400}),
          "at the smallest width it sticks");
    CHECK(Same(SnapSize(SnapRect{8, 150, 308, 400}, kSnapBottom, work, std::vector<SnapRect>{At(0, 396, 400, 400)}, d, 100,
                        250),
               SnapRect{8, 150, 308, 400}),
          "a stick under the smallest height is left out");
  }
  // 13. Hostile values: no overflow, nothing far away sticks, no change without a snap distance.
  {
    const std::vector<SnapRect> wild{SnapRect{INT_MIN, INT_MIN, INT_MAX, INT_MAX}, SnapRect{INT_MAX, INT_MAX, INT_MIN, INT_MIN}};
    const SnapRect r = SnapMove(At(500, 500, 290, 300), SnapRect{INT_MIN, INT_MIN, INT_MAX, INT_MAX}, wild, d);
    CHECK(Same(r, At(500, 500, 290, 300)), "edges at the int limits are far away");
    const SnapRect big = SnapMove(SnapRect{INT_MAX - 3, INT_MAX - 3, INT_MAX, INT_MAX}, work, wild, d);
    CHECK(big.left <= big.right && big.top <= big.bottom, "a window at the int limits stays a window");
    CHECK(Same(SnapMove(At(1303, 150, 290, 400), work, main_win, -6), At(1303, 150, 290, 400)), "negative distance");
    const SnapRect s = SnapSize(SnapRect{INT_MAX - 300, 150, INT_MAX - 3, 550}, kSnapRight | kSnapBottom, work, wild, d, 100,
                                100);
    CHECK(s.right >= INT_MAX - 3 && s.right - s.left >= 100, "a dragged edge at the int limit stays in range");
    const SnapRect h = SnapSize(At(1303, 150, 290, 400), kSnapLeft, work, main_win, INT_MAX, 100, 100);
    CHECK(h.right == 1593 && h.right - h.left >= 100, "a huge distance keeps the smallest size");
  }
  // 14. A stuck window comes off again: each step starts from the rect at the drag start plus the pointer's way, so a
  // stuck rect never carries into the next step. Only the own windows count (no work area).
  {
    const SnapRect start = At(1000, 150, 290, 400);
    const std::vector<SnapRect> other{At(300, 100, 1000, 600)};
    auto step = [&](int dx) { return SnapMove(DragRect(start, dx, 0, 0, 0, 0), none, other, d); };
    CHECK(Same(step(300), At(1300, 150, 290, 400)), "dragged next to the other: free (no overlap yet)");
    CHECK(Same(step(305), At(1300, 150, 290, 400)), "5 px away: sticks");
    CHECK(Same(step(303), At(1300, 150, 290, 400)), "still within 6 px: stays stuck");
    CHECK(Same(step(306), At(1306, 150, 290, 400)), "6 px away: comes off");
    CHECK(Same(step(340), At(1340, 150, 290, 400)), "follows the pointer again");
    CHECK(Same(step(-200), At(800, 150, 290, 400)), "dragged over the other: no stick inside it");
    // sizing: only the dragged edges move with the pointer, never below the smallest size
    CHECK(Same(DragRect(start, 25, 9, kSnapRight, 100, 100), SnapRect{1000, 150, 1315, 550}), "right edge follows");
    CHECK(Same(DragRect(start, 25, 9, kSnapLeft | kSnapBottom, 100, 100), SnapRect{1025, 150, 1290, 559}),
          "left and bottom edges follow");
    CHECK(Same(DragRect(start, 500, 0, kSnapLeft, 100, 100), SnapRect{1190, 150, 1290, 550}), "never below the smallest width");
    CHECK(Same(DragRect(start, 0, -500, kSnapBottom, 100, 120), SnapRect{1000, 150, 1290, 270}), "never below the smallest height");
    const SnapRect far = DragRect(SnapRect{INT_MAX - 10, 0, INT_MAX - 5, 10}, INT_MAX, 0, 0, 0, 0);
    CHECK(far.left <= far.right, "a huge pointer way stays in range");
  }
  // 15. A DPI change in the middle of a drag (a window from a 100% to a 150% monitor): the start rect of the old DPI is
  // taken again from the window as it is now, so the next step follows the pointer from the new size and place.
  {
    DragStart s{At(1800, 100, 400, 300), 2000, 110, 96};
    // same DPI: no rebase
    CHECK(!RebaseDrag(s, 96, At(1900, 100, 400, 300), 2100, 110), "same DPI keeps the start");
    CHECK(Same(s.rect, At(1800, 100, 400, 300)) && s.px == 2000 && s.dpi == 96, "start untouched");
    // a broken DPI never rebases
    CHECK(!RebaseDrag(s, 0, At(1900, 100, 400, 300), 2100, 110), "no DPI keeps the start");
    // the window is now 600 x 450 (150%) at 1950, 90 with the pointer at 2050, 110
    const SnapRect now = At(1950, 90, 600, 450);
    CHECK(RebaseDrag(s, 144, now, 2050, 110), "another DPI takes the start again");
    CHECK(Same(s.rect, now) && s.px == 2050 && s.py == 110 && s.dpi == 144, "start is the window and pointer now");
    // the next step: pointer 30 px on moves the new size, not the old one
    CHECK(Same(DragRect(s.rect, 2080 - s.px, 110 - s.py, 0, 0, 0), At(1980, 90, 600, 450)), "the step keeps the new size");
    // back to the first monitor
    CHECK(RebaseDrag(s, 96, At(1700, 100, 400, 300), 1800, 120), "and back again");
    CHECK(s.dpi == 96 && Same(s.rect, At(1700, 100, 400, 300)), "start of the old DPI again");
    CHECK(!RebaseDrag(s, 96, At(1, 1, 2, 2), 1, 1), "no second rebase at the same DPI");
    // mid-move size change (e.g. Aero Snap restore from maximized): rebase when check_size is true
    DragStart m{At(0, 0, 1920, 1040), 960, 12, 96};
    CHECK(!RebaseDrag(m, 96, At(200, 20, 1920, 1040), 1160, 32, true), "same size during move does not rebase");
    CHECK(RebaseDrag(m, 96, At(400, 10, 1200, 800), 1000, 22, true), "restored size during move rebases");
    CHECK(Same(m.rect, At(400, 10, 1200, 800)) && m.px == 1000 && m.py == 22 && m.dpi == 96, "rebased to restored rect");
    CHECK(Same(DragRect(m.rect, 1050 - m.px, 42 - m.py, 0, 0, 0), At(450, 30, 1200, 800)), "next step keeps restored size");
  }
  // 16. Mixed-DPI multi-monitor snapping and drag rebasing (primary 100% + right/left/top 150% with negative coords).
  {
    const int d150 = 9;  // 6 logical px * 1.5
    // Primary 100% window flush with right seam x = 1920; secondary 150% window approaching from right.
    const std::vector<SnapRect> p100_edge{At(920, 100, 1000, 600)};
    const SnapRect r150_win = At(1926, 105, 435, 960);  // 6 px right of 1920, 5 px below 100
    CHECK(Same(SnapMove(r150_win, none, p100_edge, d150), At(1920, 100, 435, 960)),
          "150% window snaps across x = 1920 seam to 100% window");
    // Left secondary 150% monitor (negative x) snapping across x = 0 seam to 100% primary window at x = 0.
    const std::vector<SnapRect> p100_left{At(0, 100, 1000, 600)};
    const SnapRect l150_win = At(-441, 104, 435, 960);  // right edge at -6, within d150 = 9 of x = 0
    CHECK(Same(SnapMove(l150_win, none, p100_left, d150), At(-435, 100, 435, 960)),
          "negative-x 150% window snaps across x = 0 seam to 100% window");
    // Top secondary 150% monitor (negative y) snapping across y = 0 seam to 100% primary window at y = 0.
    const std::vector<SnapRect> p100_top{At(200, 0, 1000, 600)};
    const SnapRect t150_win = At(205, -967, 435, 960);  // bottom edge at -7, within d150 = 9 of y = 0
    CHECK(Same(SnapMove(t150_win, none, p100_top, d150), At(200, -960, 435, 960)),
          "negative-y 150% window snaps across y = 0 seam to 100% window");
    // Sizing on negative-x 150% monitor respects 150%-scaled minimum width (360 = 240 * 1.5).
    const SnapRect left_work{-2560, 0, 0, 1400};
    const std::vector<SnapRect> neg_other{At(-1000, 100, 400, 600)};
    CHECK(Same(SnapSize(SnapRect{-1360, 100, -1005, 700}, kSnapRight, left_work, neg_other, d150, 360, 450),
               SnapRect{-1360, 100, -1000, 700}),
          "sizing right edge on negative-x 150% monitor snaps to neighbor");
    CHECK(Same(SnapSize(SnapRect{-1355, 100, -995, 700}, kSnapRight, left_work, neg_other, d150, 360, 450),
               SnapRect{-1355, 100, -995, 700}),
          "sizing on negative-x 150% monitor refuses snap that violates 150% minimum width");
    // RebaseDrag crossing from 96 DPI primary into negative-x 144 DPI left monitor and negative-y 144 DPI top monitor.
    DragStart neg{At(20, 100, 400, 300), 100, 120, 96};
    const SnapRect on_left = At(-580, 90, 600, 450);
    CHECK(RebaseDrag(neg, 144, on_left, -20, 120), "crossing into negative-x 144 DPI rebases");
    CHECK(Same(DragRect(neg.rect, -70 - neg.px, 140 - neg.py, 0, 0, 0), At(-630, 110, 600, 450)),
          "drag on negative-x 144 DPI monitor follows cursor without drift");
    const SnapRect on_top = At(100, -480, 600, 450);
    CHECK(RebaseDrag(neg, 96, At(100, 20, 400, 300), 180, 40), "returning to 96 DPI primary rebases");
    CHECK(RebaseDrag(neg, 144, on_top, 180, -30), "crossing into negative-y 144 DPI top monitor rebases");
    CHECK(Same(DragRect(neg.rect, 210 - neg.px, -80 - neg.py, 0, 0, 0), At(130, -530, 600, 450)),
          "drag on negative-y 144 DPI monitor follows cursor without drift");
  }
  std::printf("window_snap_test: all checks passed\n");
  return 0;
}
