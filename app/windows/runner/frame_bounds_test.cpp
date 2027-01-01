// Unit tests for Frameless::setFrame numeric validation helpers.
// Build: cl /nologo /EHsc /W4 /WX /std:c++17 frame_bounds_test.cpp && frame_bounds_test.exe
#include "frame_bounds.h"

#include <cstdio>
#include <limits>

#define CHECK(cond, msg)                                                 \
  do {                                                                   \
    if (!(cond)) {                                                       \
      std::fprintf(stderr, "FAIL line %d: %s\n", __LINE__, msg);         \
      return 1;                                                          \
    }                                                                    \
  } while (0)

int main() {
  const double nan = std::numeric_limits<double>::quiet_NaN();
  const double pos_inf = std::numeric_limits<double>::infinity();
  const double neg_inf = -std::numeric_limits<double>::infinity();

  // 1. Margin validation: accepts [0, 500], preserves fallback on invalid input.
  CHECK(SanitizeFrameMargin(0.0, 40.0) == 0.0, "zero margin accepted");
  CHECK(SanitizeFrameMargin(40.5, 12.0) == 40.5, "fractional margin accepted");
  CHECK(SanitizeFrameMargin(500.0, 40.0) == 500.0, "max margin 500 accepted");
  CHECK(SanitizeFrameMargin(-0.01, 40.0) == 40.0, "negative margin keeps fallback");
  CHECK(SanitizeFrameMargin(500.01, 40.0) == 40.0, "oversized margin keeps fallback");
  CHECK(SanitizeFrameMargin(nan, 28.0) == 28.0, "NaN margin keeps fallback");
  CHECK(SanitizeFrameMargin(pos_inf, 28.0) == 28.0, "+Inf margin keeps fallback");
  CHECK(SanitizeFrameMargin(neg_inf, 28.0) == 28.0, "-Inf margin keeps fallback");

  // 2. Grip validation: accepts [0, 100], never turns invalid negative grip into 0 (fixed dialog).
  CHECK(SanitizeFrameGrip(0.0, 6.0) == 0.0, "zero grip accepted for fixed dialog");
  CHECK(SanitizeFrameGrip(6.5, 6.0) == 6.5, "fractional grip accepted");
  CHECK(SanitizeFrameGrip(100.0, 6.0) == 100.0, "max grip 100 accepted");
  CHECK(SanitizeFrameGrip(-1.0, 6.0) == 6.0, "negative grip keeps fallback");
  CHECK(SanitizeFrameGrip(100.1, 6.0) == 6.0, "oversized grip keeps fallback");
  CHECK(SanitizeFrameGrip(nan, 6.0) == 6.0, "NaN grip keeps fallback");
  CHECK(SanitizeFrameGrip(pos_inf, 6.0) == 6.0, "+Inf grip keeps fallback");
  CHECK(SanitizeFrameGrip(neg_inf, 6.0) == 6.0, "-Inf grip keeps fallback");

  // 3. Atomic min size validation: accepts [100..4000] x [80..4000], rejects entire pair if either is bad or missing.
  {
    double w = 1000.0;
    double h = 600.0;
    CHECK(ApplyFrameMinSize(true, 100.0, true, 80.0, w, h), "lower endpoints accepted");
    CHECK(w == 100.0 && h == 80.0, "lower endpoints applied");

    CHECK(ApplyFrameMinSize(true, 4000.0, true, 4000.0, w, h), "upper endpoints accepted");
    CHECK(w == 4000.0 && h == 4000.0, "upper endpoints applied");

    CHECK(ApplyFrameMinSize(true, 540.5, true, 440.25, w, h), "fractional min size accepted");
    CHECK(w == 540.5 && h == 440.25, "fractional min size applied");

    CHECK(!ApplyFrameMinSize(false, 600.0, true, 300.0, w, h), "missing width rejected");
    CHECK(w == 540.5 && h == 440.25, "missing width preserves pair");

    CHECK(!ApplyFrameMinSize(true, 600.0, false, 300.0, w, h), "missing height rejected");
    CHECK(w == 540.5 && h == 440.25, "missing height preserves pair");

    CHECK(!ApplyFrameMinSize(true, 99.9, true, 300.0, w, h), "too-small width rejected");
    CHECK(w == 540.5 && h == 440.25, "too-small width preserves pair");

    CHECK(!ApplyFrameMinSize(true, 600.0, true, 79.9, w, h), "too-small height rejected");
    CHECK(w == 540.5 && h == 440.25, "too-small height preserves pair");

    CHECK(!ApplyFrameMinSize(true, 4000.1, true, 300.0, w, h), "oversized width rejected");
    CHECK(w == 540.5 && h == 440.25, "oversized width preserves pair");

    CHECK(!ApplyFrameMinSize(true, 600.0, true, 4000.1, w, h), "oversized height rejected");
    CHECK(w == 540.5 && h == 440.25, "oversized height preserves pair");

    CHECK(!ApplyFrameMinSize(true, nan, true, 300.0, w, h), "NaN width rejected");
    CHECK(w == 540.5 && h == 440.25, "NaN width preserves pair");

    CHECK(!ApplyFrameMinSize(true, 600.0, true, pos_inf, w, h), "+Inf height rejected");
    CHECK(w == 540.5 && h == 440.25, "+Inf height preserves pair");

    CHECK(!ApplyFrameMinSize(true, neg_inf, true, 300.0, w, h), "-Inf width rejected");
    CHECK(w == 540.5 && h == 440.25, "-Inf width preserves pair");
  }

  std::printf("frame_bounds_test: all checks passed\n");
  return 0;
}
