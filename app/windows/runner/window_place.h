#ifndef RUNNER_WINDOW_PLACE_H_
#define RUNNER_WINDOW_PLACE_H_

#include <cmath>
#include <vector>

// Where a window opens or restores (13 S50, S52, S53).
// Monitor work areas and window positions use physical virtual-screen px so mixed-DPI multi-monitor
// layouts stay disjoint and unambiguous; window sizes (w, h), shadow margins, and shifts (dx, dy) use
// logical px scaled by each monitor's own DPI factor (scale = dpi / 96.0). No Windows calls, so testable.
struct PlaceRect {
  double left, top, right, bottom;
  double scale = 1.0;

  bool Contains(double x, double y) const { return x >= left && x < right && y >= top && y < bottom; }
  double SafeScale() const { return (scale > 0.25 && scale <= 16.0) ? scale : 1.0; }
};

struct Placed {
  // Physical virtual-screen top-left of the visible window (x, y), logical visible size at [scale] (w, h),
  // and the target monitor's DPI scale factor.
  double x, y, w, h;
  double scale = 1.0;
};

struct PhysicalRect {
  int x, y, w, h;
};

// Finds the monitor work area containing the title-bar anchor of a kept window at physical (x, y) with
// logical width [w]. Three-pass lookup is order-independent across mixed-DPI seams with no dead zone.
inline const PlaceRect* FindWorkArea(double x, double y, double w, const std::vector<PlaceRect>& works) {
  if (!(x > -99999 && y > -99999)) {
    return nullptr;
  }
  const double cw = !(w >= 50) ? 50 : w > 10000 ? 10000 : w;
  auto probe_width = [cw](const PlaceRect& a, double s) {
    const double aw = a.right - a.left;
    return (aw >= 200 * s && cw * s > aw) ? aw : cw * s;
  };
  for (const auto& a : works) {
    const double s = a.SafeScale();
    const double py = y + 16 * s;
    if (a.Contains(x, py) && a.Contains(x + probe_width(a, s) / 2, py)) {
      return &a;
    }
  }
  for (const auto& a : works) {
    const double s = a.SafeScale();
    if (a.Contains(x + probe_width(a, s) / 2, y + 16 * s)) {
      return &a;
    }
  }
  for (const auto& a : works) {
    const double s = a.SafeScale();
    if (a.Contains(x, y + 16 * s)) {
      return &a;
    }
  }
  return nullptr;
}

// x, y: the kept visible top left in physical virtual-screen px, or below -99999 for none.
// w, h: visible size in logical px. dx, dy: logical shift for centred windows.
// works: the physical work area and DPI scale of every monitor.
// main_work: the work area of the main window's monitor; main: the main window's visible rect (physical px).
inline Placed PlaceWindow(double x, double y, double w, double h, bool centre, double dx, double dy,
                          const std::vector<PlaceRect>& works, const PlaceRect& main_work, const PlaceRect& main) {
  // Broken values (NaN, negative, huge) never reach CreateWindow: sizes 50 to 10000, shifts 0 to 400.
  w = !(w >= 50) ? 50 : w > 10000 ? 10000 : w;
  h = !(h >= 50) ? 50 : h > 10000 ? 10000 : h;
  dx = !(dx > 0) ? 0 : dx > 400 ? 400 : dx;
  dy = !(dy > 0) ? 0 : dy > 400 ? 400 : dy;
  // A kept place counts when its title-bar anchor lies on some monitor's work area; else placed as new (S53).
  const PlaceRect* area = &main_work;
  bool kept = false;
  if (!centre) {
    if (const PlaceRect* found = FindWorkArea(x, y, w, works)) {
      area = found;
      kept = true;
    }
  }
  const double s = area->SafeScale();
  const double max_w_phys = area->right - area->left;
  const double max_h_phys = area->bottom - area->top;
  const double max_w = max_w_phys / s;
  const double max_h = max_h_phys / s;
  if (max_w >= 200 && w > max_w) w = max_w;
  if (max_h >= 200 && h > max_h) h = max_h;
  const double pw = w * s;
  const double ph = h * s;
  if (centre) {
    // In the middle of the main window's work area; dx, dy shift a further Server info window (06 S0).
    x = area->left + (max_w_phys - pw) / 2 + dx * s;
    y = area->top + (max_h_phys - ph) / 2 + dy * s;
  } else if (!kept) {
    // Beside the main window, touching it (S50, S53f): at its right edge, same top; left of it when there is no room.
    x = main.right;
    if (x + pw > area->right) x = main.left - pw;
    y = main.top;
  }
  if (x + pw > area->right) x = area->right - pw;
  if (x < area->left) x = area->left;
  if (y + ph > area->bottom) y = area->bottom - ph;
  if (y < area->top) y = area->top;
  return {x, y, w, h, s};
}

// The main window (S51): its kept place when that lies on a monitor, else the middle of [fallback]; never larger than
// the work area it lands on (S53b).
inline Placed PlaceMain(double x, double y, double w, double h, const std::vector<PlaceRect>& works,
                        const PlaceRect& fallback) {
  const PlaceRect dummy{0, 0, 0, 0};
  const bool centre = FindWorkArea(x, y, w, works) == nullptr;
  return PlaceWindow(x, y, w, h, centre, 0, 0, works, fallback, dummy);
}

// The smallest visible size (logical px) a window may take on [work] (S53b): the app's minimum, cut to the work area.
inline void FitMinimum(double& min_w, double& min_h, const PlaceRect& work) {
  const double s = work.SafeScale();
  const double ww = (work.right - work.left) / s, wh = (work.bottom - work.top) / s;
  if (ww > 0 && min_w > ww) min_w = ww;
  if (wh > 0 && min_h > wh) min_h = wh;
}

// Converts a placed visible window plus logical shadow margins into the physical outer window rect.
// Round-half-down for origin and round-half-up for size guarantees vis_x + vis_w <= area.right with zero drift.
inline PhysicalRect OuterWindowRect(const Placed& p, double ml, double mt, double mr, double mb) {
  const double s = (p.scale > 0.25 && p.scale <= 16.0) ? p.scale : 1.0;
  const int pm_l = static_cast<int>(std::floor(ml * s + 0.5));
  const int pm_t = static_cast<int>(std::floor(mt * s + 0.5));
  const int pm_r = static_cast<int>(std::floor(mr * s + 0.5));
  const int pm_b = static_cast<int>(std::floor(mb * s + 0.5));
  const int vis_x = static_cast<int>(std::ceil(p.x - 0.5));
  const int vis_y = static_cast<int>(std::ceil(p.y - 0.5));
  const int vis_w = static_cast<int>(std::floor(p.w * s + 0.5));
  const int vis_h = static_cast<int>(std::floor(p.h * s + 0.5));
  return {vis_x - pm_l, vis_y - pm_t, vis_w + pm_l + pm_r, vis_h + pm_t + pm_b};
}

// Inverse of OuterWindowRect: recovers physical visible top-left (x, y) and logical visible size (w, h)
// from an outer physical window rect [left, top, right, bottom] at [scale].
inline Placed VisibleFromOuter(int left, int top, int right, int bottom,
                               double ml, double mt, double mr, double mb, double scale) {
  const double s = (scale > 0.25 && scale <= 16.0) ? scale : 1.0;
  const int pm_l = static_cast<int>(std::floor(ml * s + 0.5));
  const int pm_t = static_cast<int>(std::floor(mt * s + 0.5));
  const int pm_r = static_cast<int>(std::floor(mr * s + 0.5));
  const int pm_b = static_cast<int>(std::floor(mb * s + 0.5));
  const int vis_l = left + pm_l;
  const int vis_t = top + pm_t;
  const int vis_r = right - pm_r;
  const int vis_b = bottom - pm_b;
  const double vw = vis_r > vis_l ? (vis_r - vis_l) / s : 0.0;
  const double vh = vis_b > vis_t ? (vis_b - vis_t) / s : 0.0;
  return {static_cast<double>(vis_l), static_cast<double>(vis_t), vw, vh, s};
}

#endif  // RUNNER_WINDOW_PLACE_H_
