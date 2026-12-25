#ifndef RUNNER_POPUP_PLACE_H_
#define RUNNER_POPUP_PLACE_H_

#include <algorithm>
#include <cmath>
#include <cstdint>

#include "window_place.h"

// Anchor rect in physical virtual-screen px (Win32) or GDK screen px (X11).
struct PopupAnchor {
  double left, top, right, bottom;
};

// Transparent shadow margins around the visible popup surface, in logical px.
struct PopupMargins {
  double left = 0.0, top = 0.0, right = 0.0, bottom = 0.0;
};

// Outer popup window rect (including shadow margins) and placement metadata.
struct PopupPlaced {
  int x, y, w, h;
  double max_content_h;
  bool flipped_above;
  bool flipped_left;
  double scale;
};

// Computes the outer popup window rect inside [work_area] (physical screen px
// with DPI [scale]). Content size and shadow margins are in logical px.
// Pure math with no OS calls so it can be unit-tested standalone.
inline PopupPlaced PlacePopup(const PopupAnchor& anchor, double content_w,
                              double content_h, const PopupMargins& margins,
                              bool prefer_above, bool is_submenu,
                              const PlaceRect& work_area) {
  const double s = work_area.SafeScale();

  const double cw = !(content_w >= 1.0)
                        ? 1.0
                        : (content_w > 10000.0 ? 10000.0 : content_w);
  const double ch = !(content_h >= 1.0)
                        ? 1.0
                        : (content_h > 10000.0 ? 10000.0 : content_h);

  auto clamp_margin = [](double v) -> double {
    return !(v > 0.0) ? 0.0 : (v > 500.0 ? 500.0 : v);
  };
  const int pm_l = static_cast<int>(std::floor(clamp_margin(margins.left) * s + 0.5));
  const int pm_t = static_cast<int>(std::floor(clamp_margin(margins.top) * s + 0.5));
  const int pm_r = static_cast<int>(std::floor(clamp_margin(margins.right) * s + 0.5));
  const int pm_b = static_cast<int>(std::floor(clamp_margin(margins.bottom) * s + 0.5));

  static constexpr double kMaxCoord = 1000000.0;
  auto clamp_coord = [](double v, double fallback) -> double {
    if (!std::isfinite(v)) {
      v = fallback;
    }
    return std::clamp(v, -kMaxCoord, kMaxCoord);
  };

  const double work_l = clamp_coord(work_area.left, 0.0);
  const double work_t = clamp_coord(work_area.top, 0.0);
  const double work_r_raw =
      std::isfinite(work_area.right)
          ? std::clamp(work_area.right, -kMaxCoord, kMaxCoord)
          : work_l + 1.0;
  const double work_b_raw =
      std::isfinite(work_area.bottom)
          ? std::clamp(work_area.bottom, -kMaxCoord, kMaxCoord)
          : work_t + 1.0;
  const double work_r = work_r_raw > work_l + 1.0 ? work_r_raw : work_l + 1.0;
  const double work_b = work_b_raw > work_t + 1.0 ? work_b_raw : work_t + 1.0;

  const int work_l_i = static_cast<int>(std::floor(work_l + 0.5));
  const int work_t_i = static_cast<int>(std::floor(work_t + 0.5));
  const int work_r_i = static_cast<int>(std::floor(work_r + 0.5));
  const int work_b_i = static_cast<int>(std::floor(work_b + 0.5));
  const int work_w_i = std::max(1, work_r_i - work_l_i);
  const int work_h_i = std::max(1, work_b_i - work_t_i);

  const double al = clamp_coord(anchor.left, work_l);
  const double at = clamp_coord(anchor.top, work_t);
  const double ar = clamp_coord(anchor.right, al);
  const double ab = clamp_coord(anchor.bottom, at);

  const int req_w = std::max(1, static_cast<int>(std::ceil(cw * s)));
  const int req_h = std::max(1, static_cast<int>(std::ceil(ch * s)));

  int vis_h = 1;
  int vis_y = work_t_i;
  bool flipped_above = false;

  if (!is_submenu) {
    const double gap_px = std::floor(2.0 * s + 0.5);
    const double min_h_px = std::floor(60.0 * s + 0.5);
    const double room_below = work_b - ab - gap_px;
    const double room_above = at - work_t - gap_px;

    const bool above =
        (prefer_above && (room_above >= min_h_px || room_above > room_below)) ||
        (!prefer_above && ch * s > room_below && room_above > room_below);
    flipped_above = above;

    const double chosen_room = above ? room_above : room_below;
    const double raw_h =
        std::min(static_cast<double>(req_h), std::max(min_h_px, chosen_room));
    vis_h = std::clamp(static_cast<int>(std::floor(raw_h)), 1, work_h_i);

    const double raw_y = above ? (at - gap_px - vis_h) : (ab + gap_px);
    vis_y = std::clamp(static_cast<int>(std::floor(raw_y + 0.5)), work_t_i,
                       work_b_i - vis_h);
  } else {
    vis_h = std::clamp(req_h, 1, work_h_i);
    vis_y = std::clamp(static_cast<int>(std::floor(at + 0.5)), work_t_i,
                       work_b_i - vis_h);
  }

  const int vis_w = std::clamp(req_w, 1, work_w_i);
  int vis_x = work_l_i;
  bool flipped_left = false;

  if (!is_submenu) {
    vis_x = std::clamp(static_cast<int>(std::floor(al + 0.5)), work_l_i,
                       work_r_i - vis_w);
  } else {
    const int64_t right_x = static_cast<int64_t>(std::floor(ar + 0.5));
    const int64_t left_x = static_cast<int64_t>(std::floor(al + 0.5)) -
                           static_cast<int64_t>(vis_w);
    const int64_t work_l_64 = static_cast<int64_t>(work_l_i);
    const int64_t work_r_64 = static_cast<int64_t>(work_r_i);
    const int64_t max_x_64 = work_r_64 - static_cast<int64_t>(vis_w);
    if (right_x + static_cast<int64_t>(vis_w) > work_r_64 &&
        left_x >= work_l_64) {
      vis_x = static_cast<int>(std::clamp(left_x, work_l_64, max_x_64));
      flipped_left = true;
    } else {
      vis_x = static_cast<int>(std::clamp(right_x, work_l_64, max_x_64));
    }
  }

  return PopupPlaced{
      vis_x - pm_l,
      vis_y - pm_t,
      vis_w + pm_l + pm_r,
      vis_h + pm_t + pm_b,
      static_cast<double>(vis_h) / s,
      flipped_above,
      flipped_left,
      s,
  };
}

#endif  // RUNNER_POPUP_PLACE_H_
