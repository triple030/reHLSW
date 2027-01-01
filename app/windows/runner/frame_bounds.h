#ifndef RUNNER_FRAME_BOUNDS_H_
#define RUNNER_FRAME_BOUNDS_H_

#include <cmath>

// Validation helpers for Frameless::setFrame numeric parameters.
// Kept pure C++ (no Flutter or HWND dependencies) so unit tests compile standalone.
inline constexpr double kMaxFrameMargin = 500.0;
inline constexpr double kMaxFrameGrip = 100.0;
inline constexpr double kMinFrameWidth = 100.0;
inline constexpr double kMinFrameHeight = 80.0;
inline constexpr double kMaxFrameMinDim = 4000.0;

// Accepts finite margins in [0, 500]; preserves fallback otherwise.
inline double SanitizeFrameMargin(double value, double fallback) {
  if (std::isfinite(value) && value >= 0.0 && value <= kMaxFrameMargin) {
    return value;
  }
  return fallback;
}

// Accepts finite resize grip in [0, 100]; preserves fallback otherwise (0 = fixed dialog).
inline double SanitizeFrameGrip(double value, double fallback) {
  if (std::isfinite(value) && value >= 0.0 && value <= kMaxFrameGrip) {
    return value;
  }
  return fallback;
}

// Atomically validates and applies (minWidth, minHeight) in [100..4000] x [80..4000].
// Preserves the existing pair if either value is missing, non-finite, or out of range.
inline bool ApplyFrameMinSize(bool has_width, double raw_width,
                              bool has_height, double raw_height,
                              double& min_width, double& min_height) {
  if (!has_width || !has_height) {
    return false;
  }
  if (!std::isfinite(raw_width) || !std::isfinite(raw_height)) {
    return false;
  }
  if (raw_width < kMinFrameWidth || raw_width > kMaxFrameMinDim ||
      raw_height < kMinFrameHeight || raw_height > kMaxFrameMinDim) {
    return false;
  }
  min_width = raw_width;
  min_height = raw_height;
  return true;
}

#endif  // RUNNER_FRAME_BOUNDS_H_
