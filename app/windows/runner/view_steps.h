#ifndef RUNNER_VIEW_STEPS_H_
#define RUNNER_VIEW_STEPS_H_

#include <climits>

// Size of the Flutter view while a window size is dragged (13 S53e, frameless.cpp): grows at once to the next multiple
// of [step] physical px, shrinks only when two steps are left over; never smaller than [want]. Pure, tested by hand
// with view_steps_test.cpp. A broken size (want or step not above 0, want near INT_MAX) is given back unchanged.
inline int ViewStep(int have, int want, int step) {
  if (step <= 0 || step > INT_MAX / 4 || want <= 0 || want > INT_MAX - step) {
    return want;
  }
  // have - want cannot overflow (want above 0); a broken have (below want) grows
  if (have < want || have - want > 2 * step) {
    return (want + step - 1) / step * step;
  }
  return have;
}

#endif  // RUNNER_VIEW_STEPS_H_
