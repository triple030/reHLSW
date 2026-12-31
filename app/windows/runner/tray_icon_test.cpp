// Unit tests for TrayIcon hidden helper HWND, modal independence, and menu re-entrancy guard.
#include "tray_icon.cpp"

#include <cstdio>
#include <memory>
#include <string>
#include <vector>

// Minimal DPI stubs so tray_icon.cpp links without Flutter runner headers.
UINT GetWindowDpi(HWND /*hwnd*/) { return 96; }
int GetMetricsForDpi(int index, UINT /*dpi*/) { return GetSystemMetrics(index); }

#define CHECK(cond, msg)                                         \
  do {                                                           \
    if (!(cond)) {                                               \
      std::fprintf(stderr, "FAIL line %d: %s\n", __LINE__, msg); \
      return 1;                                                  \
    }                                                            \
  } while (0)

namespace {

void PumpMessages(HWND hwnd) {
  MSG msg = {};
  while (PeekMessageW(&msg, hwnd, 0, 0, PM_REMOVE)) {
    TranslateMessage(&msg);
    DispatchMessageW(&msg);
  }
}

UINT FindCommandByLabel(HMENU menu, const wchar_t* wanted) {
  const int count = GetMenuItemCount(menu);
  for (int i = 0; i < count; i++) {
    wchar_t buf[128] = {};
    MENUITEMINFOW mii = {};
    mii.cbSize = sizeof(mii);
    mii.fMask = MIIM_ID | MIIM_STRING;
    mii.dwTypeData = buf;
    mii.cch = static_cast<UINT>(std::size(buf));
    if (GetMenuItemInfoW(menu, static_cast<UINT>(i), TRUE, &mii) &&
        wcscmp(buf, wanted) == 0) {
      return mii.wID;
    }
  }
  return 0;
}

}  // namespace

int main() {
  WNDCLASSW wc = {};
  wc.lpfnWndProc = DefWindowProcW;
  wc.hInstance = GetModuleHandleW(nullptr);
  wc.lpszClassName = L"REHLSW_TRAY_TEST_MAIN";
  RegisterClassW(&wc);

  HWND main_hwnd = CreateWindowExW(
      WS_EX_TOOLWINDOW, L"REHLSW_TRAY_TEST_MAIN", L"main", WS_POPUP,
      -32000, -32000, 100, 100, nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
  CHECK(main_hwnd != nullptr, "main test window created");

  // 1. Dedicated helper HWND stays enabled when modal dialog disables main window,
  //    and duplicate WM_RBUTTONUP + WM_CONTEXTMENU opens popup exactly once and exits on first click.
  {
    std::vector<std::string> actions;
    int popup_calls = 0;
    HWND popup_owner = nullptr;

    TrayIcon tray(main_hwnd, [&](const std::string& action) { actions.push_back(action); });
    HWND helper = tray.helper_hwnd();
    CHECK(helper != nullptr, "helper HWND created");
    CHECK(helper != main_hwnd, "helper HWND is distinct from main window");
    CHECK(!IsWindowVisible(helper), "helper HWND stays hidden");
    CHECK(IsWindowEnabled(helper) != FALSE, "helper HWND starts enabled");

    // Simulate a modal dialog disabling the main FlutterWindow.
    EnableWindow(main_hwnd, FALSE);
    CHECK(IsWindowEnabled(main_hwnd) == FALSE, "main window disabled");
    CHECK(IsWindowEnabled(helper) != FALSE, "helper HWND remains enabled while main window is disabled");

    // Main window Handle() must return nullopt when helper window is active (no double TaskbarCreated).
    const UINT tb_msg = RegisterWindowMessageW(L"TaskbarCreated");
    CHECK(!tray.Handle(main_hwnd, tb_msg, 0, 0).has_value(), "main window ignores TaskbarCreated when helper active");

    bool saw_menu_open = false;
    tray.SetPopupRunnerForTest([&](HMENU menu, POINT /*pt*/, HWND owner) -> UINT {
      popup_calls++;
      popup_owner = owner;
      saw_menu_open = tray.menu_open();
      // Simulate re-entrant WM_RBUTTONUP / WM_CONTEXTMENU arriving while popup is active.
      SendMessageW(helper, WM_APP + 1, 0, WM_RBUTTONUP);
      SendMessageW(helper, WM_APP + 1, 0, WM_CONTEXTMENU);
      // Simulate left-click while popup is active (must not fire toggle).
      SendMessageW(helper, WM_APP + 1, 0, WM_LBUTTONUP);
      return FindCommandByLabel(menu, L"Exit reHLSW");
    });

    // Simulate Windows Shell sending both WM_RBUTTONUP and WM_CONTEXTMENU on one right-click.
    SendMessageW(helper, WM_APP + 1, 0, WM_RBUTTONUP);
    SendMessageW(helper, WM_APP + 1, 0, WM_CONTEXTMENU);
    // Popup launch must be deferred via PostMessageW, not synchronous inside the callback.
    CHECK(popup_calls == 0, "popup launch is deferred until posted message is dispatched");
    PumpMessages(helper);

    CHECK(saw_menu_open, "menu_open_ is true while popup is open");
    CHECK(popup_calls == 1, "popup opened exactly once for duplicate right-click/context-menu");
    CHECK(popup_owner == helper, "TrackPopupMenuEx runs on helper HWND, not disabled main window");
    CHECK(!tray.menu_open(), "menu_open_ cleared after popup closes");
    CHECK(actions.size() == 1 && actions[0] == "exit", "Exit action fires on first click");

    // Unsolicited WM_CLOSE to the helper HWND must be consumed so the helper window stays alive.
    SendMessageW(helper, WM_CLOSE, 0, 0);
    CHECK(IsWindow(helper) && tray.helper_hwnd() == helper, "helper HWND ignores unsolicited WM_CLOSE");

    // Unexpected external DestroyWindow clears helper_hwnd_ cleanly.
    DestroyWindow(helper);
    CHECK(tray.helper_hwnd() == nullptr, "unexpected helper destruction clears stale helper_hwnd_");

    EnableWindow(main_hwnd, TRUE);
  }

  // 2. Destroying TrayIcon while the popup runner is open must not UAF and destroys helper HWND.
  {
    std::vector<std::string> actions;
    auto tray = std::make_unique<TrayIcon>(main_hwnd, [&](const std::string& action) { actions.push_back(action); });
    HWND helper = tray->helper_hwnd();
    CHECK(helper != nullptr && IsWindow(helper), "helper HWND alive");

    tray->SetPopupRunnerForTest([&](HMENU menu, POINT /*pt*/, HWND /*owner*/) -> UINT {
      const UINT id = FindCommandByLabel(menu, L"Exit reHLSW");
      tray.reset();
      return id;
    });

    SendMessageW(helper, WM_APP + 1, 0, WM_RBUTTONUP);
    PumpMessages(helper);

    CHECK(!IsWindow(helper), "helper HWND destroyed cleanly on TrayIcon destruction");
    CHECK(actions.empty(), "callback not invoked after TrayIcon destroyed during popup");
  }

  DestroyWindow(main_hwnd);
  std::printf("tray_icon_test: all checks passed\n");
  return 0;
}
