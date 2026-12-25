// Hand test of CloakCap (13 S52c, S52h): a cloaked window shows at its cap even while its own thread is blocked, which
// a WM_TIMER of that thread (the cap before) does not do. The window lies far outside every screen and never activates.
// Build: cl /nologo /EHsc /W4 /WX /std:c++17 cloak_cap_test.cpp dwmapi.lib user32.lib && cloak_cap_test.exe
#include "cloak_cap.h"

#include <cstdio>

#define CHECK(cond, msg)                                         \
  do {                                                           \
    if (!(cond)) {                                               \
      std::fprintf(stderr, "FAIL line %d: %s\n", __LINE__, msg); \
      return 1;                                                  \
    }                                                            \
  } while (0)

namespace {

bool Cloaked(HWND w) {
  DWORD c = 0;
  DwmGetWindowAttribute(w, DWMWA_CLOAKED, &c, sizeof(c));
  return c != 0;
}

struct Owner {
  HWND hwnd = nullptr;
  CloakCap* cap = nullptr;
  bool use_cap = true;  // false: the old cap, a WM_TIMER of the owner thread
  UINT cap_ms = 300;
  DWORD block_ms = 1500;
  HANDLE ready = CreateEventW(nullptr, TRUE, FALSE, nullptr);
  HANDLE blocked_done = CreateEventW(nullptr, TRUE, FALSE, nullptr);
};

LRESULT CALLBACK Proc(HWND h, UINT m, WPARAM w, LPARAM l) {
  if (m == WM_TIMER && w == 1) {
    BOOL off = FALSE;
    DwmSetWindowAttribute(h, DWMWA_CLOAK, &off, sizeof(off));
    KillTimer(h, 1);
    return 0;
  }
  return DefWindowProcW(h, m, w, l);
}

// The window's own thread: makes the window cloaked, starts its cap, then is blocked (no message is handled), as the
// platform thread is while the engine waits for the raster thread.
DWORD WINAPI OwnerThread(void* p) {
  auto* o = static_cast<Owner*>(p);
  o->hwnd = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, L"CloakCapTest", L"cloak cap test", WS_POPUP, -32000,
                            -32000, 200, 120, nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
  BOOL on = TRUE;
  DwmSetWindowAttribute(o->hwnd, DWMWA_CLOAK, &on, sizeof(on));
  ShowWindow(o->hwnd, SW_SHOWNOACTIVATE);
  if (o->use_cap) {
    o->cap->Start(o->hwnd, o->cap_ms);
  } else {
    SetTimer(o->hwnd, 1, o->cap_ms, nullptr);
  }
  SetEvent(o->ready);
  Sleep(o->block_ms);
  SetEvent(o->blocked_done);
  MSG msg;
  while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
    DispatchMessageW(&msg);
  }
  return 0;
}

// Runs one owner; returns whether the window was shown at cap + 300 ms while its thread was still blocked.
int Run(bool use_cap, bool cancel, bool* shown_while_blocked, bool* cloaked_first) {
  CloakCap cap;
  Owner o;
  o.cap = &cap;
  o.use_cap = use_cap;
  HANDLE t = CreateThread(nullptr, 0, OwnerThread, &o, 0, nullptr);
  WaitForSingleObject(o.ready, 5000);
  *cloaked_first = Cloaked(o.hwnd);
  if (cancel) {
    cap.Cancel();
  }
  Sleep(o.cap_ms + 300);
  const bool still_blocked = WaitForSingleObject(o.blocked_done, 0) == WAIT_TIMEOUT;
  *shown_while_blocked = still_blocked && !Cloaked(o.hwnd);
  WaitForSingleObject(t, 10000);
  CloseHandle(t);
  cap.Cancel();
  DestroyWindow(o.hwnd);
  CloseHandle(o.ready);
  CloseHandle(o.blocked_done);
  return 0;
}

}  // namespace

int main() {
  WNDCLASSW wc = {};
  wc.lpfnWndProc = Proc;
  wc.hInstance = GetModuleHandleW(nullptr);
  wc.lpszClassName = L"CloakCapTest";
  RegisterClassW(&wc);

  bool shown = false, first = false;
  // the cap before: a WM_TIMER of the window's thread; blocked, it never comes (this is how a window stayed unseen)
  Run(false, false, &shown, &first);
  CHECK(first, "the window starts cloaked");
  CHECK(!shown, "a WM_TIMER cap cannot show the window while its thread is blocked");

  // CloakCap: shown at its moment, its thread still blocked
  Run(true, false, &shown, &first);
  CHECK(first, "the window starts cloaked");
  CHECK(shown, "CloakCap shows the window while its thread is blocked");

  // cancelled (the app showed it, or the window goes): the cap never fires
  Run(true, true, &shown, &first);
  CHECK(!shown, "a cancelled cap does not show the window");

  // many caps started and cancelled at once (a hidden window of this test): never a callback after Cancel returned
  HWND quiet = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, L"CloakCapTest", L"quiet", WS_POPUP, -32000, -32000,
                               10, 10, nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
  for (int i = 0; i < 200; i++) {
    CloakCap c;
    c.Start(quiet, i % 3);
    if (i % 2 == 0) {
      Sleep(1);
    }
    c.Cancel();
    const bool after = c.fired();
    Sleep(4);
    CHECK(c.fired() == after, "no callback after Cancel returned");
  }
  DestroyWindow(quiet);
  std::printf("cloak_cap_test: all passed\n");
  return 0;
}
