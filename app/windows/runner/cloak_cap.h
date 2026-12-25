#ifndef RUNNER_CLOAK_CAP_H_
#define RUNNER_CLOAK_CAP_H_

#include <windows.h>
#include <dwmapi.h>

// 13 S52c, S52h: the latest moment a cloaked window shows, held on a thread pool timer. A window's own thread (the
// platform thread, which is also the app's UI thread) can be blocked for seconds: closing another window waits for the
// raster thread, which a graphics driver can hold. A WM_TIMER of that thread then never comes; this timer does not
// need it: DwmSetWindowAttribute takes the cloak off from any thread of the process.
class CloakCap {
 public:
  CloakCap() = default;
  CloakCap(const CloakCap&) = delete;
  CloakCap& operator=(const CloakCap&) = delete;
  ~CloakCap() { Cancel(); }

  // Shows [hwnd] after [ms] unless Cancel came first; a second Start moves the moment.
  bool Start(HWND hwnd, UINT ms) {
    if (timer_ == nullptr) {
      timer_ = CreateThreadpoolTimer(&CloakCap::Fire, this, nullptr);
      if (timer_ == nullptr) {
        return false;
      }
    } else {
      SetThreadpoolTimer(timer_, nullptr, 0, 0);
      WaitForThreadpoolTimerCallbacks(timer_, TRUE);
    }
    hwnd_ = hwnd;
    InterlockedExchange(&fired_, 0);
    // negative: relative, in 100 ns units
    ULARGE_INTEGER due;
    due.QuadPart = static_cast<ULONGLONG>(-static_cast<LONGLONG>(ms) * 10000);
    FILETIME ft;
    ft.dwLowDateTime = due.LowPart;
    ft.dwHighDateTime = due.HighPart;
    SetThreadpoolTimer(timer_, &ft, 0, 0);
    return true;
  }

  // The app showed the window, or it goes: the timer never fires after this returns.
  void Cancel() {
    if (timer_ == nullptr) {
      hwnd_ = nullptr;
      return;
    }
    SetThreadpoolTimer(timer_, nullptr, 0, 0);
    WaitForThreadpoolTimerCallbacks(timer_, TRUE);
    CloseThreadpoolTimer(timer_);
    timer_ = nullptr;
    hwnd_ = nullptr;
  }

  // The cap took the cloak off (tests).
  bool fired() const { return fired_ != 0; }

 private:
  static void CALLBACK Fire(PTP_CALLBACK_INSTANCE, PVOID self, PTP_TIMER) {
    auto* c = static_cast<CloakCap*>(self);
    if (c->hwnd_ && ::IsWindow(c->hwnd_)) {
      BOOL off = FALSE;
      ::DwmSetWindowAttribute(c->hwnd_, DWMWA_CLOAK, &off, sizeof(off));
    }
    c->hwnd_ = nullptr;
    InterlockedExchange(&c->fired_, 1);
  }

  PTP_TIMER timer_ = nullptr;
  HWND hwnd_ = nullptr;
  volatile LONG fired_ = 0;
};

#endif  // RUNNER_CLOAK_CAP_H_
