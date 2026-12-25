#ifndef RUNNER_WINDOW_SNAP_H_
#define RUNNER_WINDOW_SNAP_H_

#include <climits>
#include <vector>

// Docking (13 S53f): a moved or sized window sticks to the other app windows and comes off again.
// Physical px, visible rects (without the shadow margins); no Windows calls, so the rule is testable.
struct SnapRect {
  int left, top, right, bottom;
};

// The edges a size drag moves.
constexpr int kSnapLeft = 1, kSnapTop = 2, kSnapRight = 4, kSnapBottom = 8;

// The WMSZ_ value of WM_SIZING as edges: 1 left, 2 right, 3 top, 4 top left, 5 top right, 6 bottom, 7 bottom left,
// 8 bottom right.
inline int SizingEdges(int wmsz) {
  switch (wmsz) {
    case 1: return kSnapLeft;
    case 2: return kSnapRight;
    case 3: return kSnapTop;
    case 4: return kSnapTop | kSnapLeft;
    case 5: return kSnapTop | kSnapRight;
    case 6: return kSnapBottom;
    case 7: return kSnapBottom | kSnapLeft;
    case 8: return kSnapBottom | kSnapRight;
    default: return 0;
  }
}

namespace snap_detail {

// The best shift on one axis: the smallest under the snap distance; the first of equal ones wins.
struct Best {
  long long shift = 0;
  bool found = false;
  // the allowed shifts: no edge leaves the int range
  long long lo, hi;
  int dist;

  void Try(long long from, long long to) {
    const long long d = to - from;
    const long long a = d < 0 ? -d : d;
    if (a < dist && d >= lo && d <= hi && (!found || a < (shift < 0 ? -shift : shift))) {
      shift = d;
      found = true;
    }
  }
};

// The spans [a0, a1) and [b0, b1) overlap or come within [dist].
inline bool Near(long long a0, long long a1, long long b0, long long b1, int dist) {
  return a0 < b1 + dist && a1 > b0 - dist;
}

inline bool HasArea(const SnapRect& r) { return r.right > r.left && r.bottom > r.top; }

}  // namespace snap_detail

// A moved window: its left and right edges stick to the same edges of another window and to the other's opposite edge
// (side by side) when the two overlap vertically within [dist]; the top and bottom edges alike with horizontal overlap;
// the work area by the same edges only (the window stays inside). The nearest edge wins on each axis.
inline SnapRect SnapMove(const SnapRect& self, const SnapRect& work, const std::vector<SnapRect>& others, int dist) {
  using snap_detail::Best;
  using snap_detail::Near;
  if (dist <= 0) {
    return self;
  }
  const long long l = self.left, t = self.top, r = self.right, b = self.bottom;
  Best x{0, false, static_cast<long long>(INT_MIN) - (l < r ? l : r), static_cast<long long>(INT_MAX) - (l < r ? r : l), dist};
  Best y{0, false, static_cast<long long>(INT_MIN) - (t < b ? t : b), static_cast<long long>(INT_MAX) - (t < b ? b : t), dist};
  if (snap_detail::HasArea(work)) {
    x.Try(l, work.left);
    x.Try(r, work.right);
    y.Try(t, work.top);
    y.Try(b, work.bottom);
  }
  for (const SnapRect& o : others) {
    if (Near(t, b, o.top, o.bottom, dist)) {
      x.Try(l, o.left);
      x.Try(r, o.right);
      x.Try(l, o.right);
      x.Try(r, o.left);
    }
    if (Near(l, r, o.left, o.right, dist)) {
      y.Try(t, o.top);
      y.Try(b, o.bottom);
      y.Try(t, o.bottom);
      y.Try(b, o.top);
    }
  }
  return {static_cast<int>(l + x.shift), static_cast<int>(t + y.shift), static_cast<int>(r + x.shift),
          static_cast<int>(b + y.shift)};
}

// A sized window: only the dragged [edges] stick, to both edges of another window that overlaps on the other axis and
// to the same edge of the work area; a stick that would make the window smaller than [min_w] x [min_h] is left out.
inline SnapRect SnapSize(const SnapRect& self, int edges, const SnapRect& work, const std::vector<SnapRect>& others,
                         int dist, int min_w, int min_h) {
  using snap_detail::Best;
  using snap_detail::Near;
  if (dist <= 0) {
    return self;
  }
  const long long l = self.left, t = self.top, r = self.right, b = self.bottom;
  const bool screen = snap_detail::HasArea(work);
  // one dragged edge at [at]: the nearest edge it may stick to, inside the int range and the smallest size
  auto edge = [&](long long at, bool vertical, bool low_side, long long lo, long long hi) {
    Best e{0, false, lo, hi, dist};
    if (screen) {
      e.Try(at, vertical ? (low_side ? work.left : work.right) : (low_side ? work.top : work.bottom));
    }
    for (const SnapRect& o : others) {
      if (vertical ? Near(t, b, o.top, o.bottom, dist) : Near(l, r, o.left, o.right, dist)) {
        e.Try(at, vertical ? o.left : o.top);
        e.Try(at, vertical ? o.right : o.bottom);
      }
    }
    return at + e.shift;
  };
  const long long mw = min_w > 0 ? min_w : 0, mh = min_h > 0 ? min_h : 0;
  long long nl = l, nt = t, nr = r, nb = b;
  if (edges & kSnapLeft) nl = edge(l, true, true, static_cast<long long>(INT_MIN) - l, (r - mw) - l);
  if (edges & kSnapRight) nr = edge(r, true, false, (l + mw) - r, static_cast<long long>(INT_MAX) - r);
  if (edges & kSnapTop) nt = edge(t, false, true, static_cast<long long>(INT_MIN) - t, (b - mh) - t);
  if (edges & kSnapBottom) nb = edge(b, false, false, (t + mh) - b, static_cast<long long>(INT_MAX) - b);
  return {static_cast<int>(nl), static_cast<int>(nt), static_cast<int>(nr), static_cast<int>(nb)};
}

// The rect of a drag before any sticking: the rect at the drag start moved by the pointer's way [dx], [dy] (a move,
// [edges] 0), or with only the dragged [edges] moved, never smaller than [min_w] x [min_h]. Sticking is checked on this
// rect alone, so a stuck rect never becomes the start of the next step and a window comes off once the pointer has
// moved on (13 S53f). Kept inside the int range.
inline SnapRect DragRect(const SnapRect& start, int dx, int dy, int edges, int min_w, int min_h) {
  auto clamp = [](long long v) {
    return static_cast<int>(v < INT_MIN ? INT_MIN : v > INT_MAX ? INT_MAX : v);
  };
  const long long l = start.left, t = start.top, r = start.right, b = start.bottom;
  if (edges == 0) {
    // a move keeps the size: the shift is cut so that no edge leaves the int range
    long long sx = dx, sy = dy;
    const long long lo_x = static_cast<long long>(INT_MIN) - (l < r ? l : r), hi_x = static_cast<long long>(INT_MAX) - (l < r ? r : l);
    const long long lo_y = static_cast<long long>(INT_MIN) - (t < b ? t : b), hi_y = static_cast<long long>(INT_MAX) - (t < b ? b : t);
    sx = sx < lo_x ? lo_x : sx > hi_x ? hi_x : sx;
    sy = sy < lo_y ? lo_y : sy > hi_y ? hi_y : sy;
    return {clamp(l + sx), clamp(t + sy), clamp(r + sx), clamp(b + sy)};
  }
  const long long mw = min_w > 0 ? min_w : 0, mh = min_h > 0 ? min_h : 0;
  long long nl = l, nt = t, nr = r, nb = b;
  if (edges & kSnapLeft) nl = l + dx < r - mw ? l + dx : r - mw;
  if (edges & kSnapRight) nr = r + dx > l + mw ? r + dx : l + mw;
  if (edges & kSnapTop) nt = t + dy < b - mh ? t + dy : b - mh;
  if (edges & kSnapBottom) nb = b + dy > t + mh ? b + dy : t + mh;
  return {clamp(nl), clamp(nt), clamp(nr), clamp(nb)};
}

// Where a drag began: the window rect and the pointer, and the DPI both are measured in.
struct DragStart {
  SnapRect rect;
  int px, py;
  int dpi;
};

// A window dragged onto a monitor of another DPI (WM_DPICHANGED), or restored from maximized mid-move, is moved and
// resized by the system, so the start taken before has the old size and place: a step from it would hand the system a
// rect of the wrong size, away from the pointer. The start is then taken again from the window as it is now and the
// pointer now; the step leaves the system's rect alone. True: the start was taken again.
inline bool RebaseDrag(DragStart& start, int dpi_now, const SnapRect& window_now, int px, int py,
                       bool check_size = false) {
  const bool dpi_changed = dpi_now > 0 && dpi_now != start.dpi;
  const bool size_changed =
      check_size && ((window_now.right - window_now.left) != (start.rect.right - start.rect.left) ||
                     (window_now.bottom - window_now.top) != (start.rect.bottom - start.rect.top));
  if (!dpi_changed && !size_changed) {
    return false;
  }
  start = DragStart{window_now, px, py, dpi_now > 0 ? dpi_now : start.dpi};
  return true;
}

#endif  // RUNNER_WINDOW_SNAP_H_
