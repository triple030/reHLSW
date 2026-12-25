// Unit tests for ModalTracker (13 S52a).
#include "modal_tracker.h"

#include <cstdint>
#include <cstdio>
#include <cstdlib>

#define CHECK(cond, msg)                                                 \
  do {                                                                   \
    if (!(cond)) {                                                       \
      std::fprintf(stderr, "FAIL line %d: %s\n", __LINE__, msg);         \
      return 1;                                                          \
    }                                                                    \
  } while (0)

int main() {
  using H = std::uintptr_t;

  // 1. Multiple dialogs on one owner: owner comes back only when the last closes.
  {
    ModalTracker<H> t;
    CHECK(t.Attach(101, 1), "first dialog attaches");
    CHECK(t.Attach(102, 1), "second dialog attaches");
    CHECK(t.CountFor(1) == 2, "two dialogs counted");
    CHECK(t.Release(101).reenable == 0, "owner stays disabled while second is open");
    CHECK(t.Release(102).reenable == 1, "owner re-enabled after last dialog closes");
    CHECK(t.TrackedOwners() == 0, "no stale entries");
  }

  // 2. Owner destroyed while modal dialog is open + HWND reuse hazard.
  {
    ModalTracker<H> t;
    CHECK(t.Attach(201, 10), "dialog attached to owner 10");
    auto detached = t.OwnerDestroyed(10);
    CHECK(detached.size() == 1 && detached[0] == 201, "dialog detached when owner destroyed");
    CHECK(t.TrackedOwners() == 0, "destroyed owner removed from map");
    CHECK(t.OwnerOf(201) == 0, "orphaned dialog no longer points at destroyed owner");
    // Simulate Windows reusing HWND 10 for a brand-new window, then closing the old dialog.
    CHECK(t.Release(201).reenable == 0, "closing orphaned dialog must never touch reused HWND 10");
  }

  // 3. Double Attach on the same dialog must not double-count or leak the prior owner.
  {
    ModalTracker<H> t;
    CHECK(t.Attach(301, 20), "first attach");
    CHECK(!t.Attach(301, 20), "duplicate attach to same owner is a no-op");
    CHECK(t.CountFor(20) == 1, "count stays 1");
    H prev = 0;
    CHECK(t.Attach(301, 21, &prev), "re-attach to new owner");
    CHECK(prev == 20, "previous owner returned for re-enable");
    CHECK(t.CountFor(20) == 0, "previous owner cleared");
    CHECK(t.CountFor(21) == 1, "new owner counted");
    CHECK(t.Release(301).reenable == 21, "new owner re-enabled on close");
    CHECK(t.TrackedOwners() == 0, "no stale entries after re-attach");
  }

  // 4. Cycle prevention: A modal to B and B modal to A must be refused.
  {
    ModalTracker<H> t;
    CHECK(t.Attach(401, 400), "401 modal to 400");
    CHECK(t.Attach(402, 401), "402 modal to 401");
    CHECK(!t.Attach(400, 402), "cycle 400 -> 402 -> 401 -> 400 refused");
    CHECK(t.CountFor(402) == 0, "cycle left no entry");
  }

  std::printf("modal_tracker_test: all checks passed\n");
  return 0;
}
