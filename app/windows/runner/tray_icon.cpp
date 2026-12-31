#include "tray_icon.h"

#include <cstring>

#include "resource.h"
#include "utils.h"

namespace {

constexpr UINT kTrayIconId = 1;
constexpr UINT kTrayCallbackMsg = WM_APP + 1;
constexpr UINT kShowMenuMsg = WM_APP + 2;
constexpr UINT kCmdBase = 2000;
constexpr const wchar_t kTrayHelperClassName[] = L"REHLSW_TRAY_HELPER_WINDOW";

struct MenuOpenGuard {
  std::weak_ptr<bool> alive;
  bool* flag;
  ~MenuOpenGuard() {
    if (!alive.expired() && flag != nullptr) {
      *flag = false;
    }
  }
};

}  // namespace

TrayIcon::TrayIcon(HWND window, ActionCallback on_action)
    : window_(window), on_action_(std::move(on_action)) {
  taskbar_created_msg_ = RegisterWindowMessageW(L"TaskbarCreated");
  CreateHelperWindow();
  const UINT dpi = GetWindowDpi(window_);
  icon_ = static_cast<HICON>(LoadImageW(
      GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
      GetMetricsForDpi(SM_CXSMICON, dpi), GetMetricsForDpi(SM_CYSMICON, dpi),
      LR_DEFAULTCOLOR));
}

TrayIcon::~TrayIcon() {
  if (alive_) {
    *alive_ = false;
    alive_.reset();
  }
  Remove();
  DestroyHelperWindow();
  if (icon_ != nullptr) {
    DestroyIcon(icon_);
    icon_ = nullptr;
  }
}

void TrayIcon::CreateHelperWindow() {
  HINSTANCE instance = GetModuleHandleW(nullptr);
  WNDCLASSW existing = {};
  if (!GetClassInfoW(instance, kTrayHelperClassName, &existing)) {
    WNDCLASSW wc = {};
    wc.lpfnWndProc = TrayIcon::HelperWndProc;
    wc.hInstance = instance;
    wc.lpszClassName = kTrayHelperClassName;
    RegisterClassW(&wc);
  }
  // Hidden top-level tool window (never HWND_MESSAGE): receives TaskbarCreated
  // broadcasts, supports SetForegroundWindow + TrackPopupMenuEx, and stays
  // enabled even when a modal dialog disables the main window.
  helper_hwnd_ = CreateWindowExW(
      WS_EX_TOOLWINDOW, kTrayHelperClassName, L"", WS_POPUP,
      0, 0, 0, 0, nullptr, nullptr, instance, this);
}

void TrayIcon::DestroyHelperWindow() {
  if (helper_hwnd_ != nullptr) {
    HWND h = helper_hwnd_;
    helper_hwnd_ = nullptr;
    SetWindowLongPtrW(h, GWLP_USERDATA, 0);
    DestroyWindow(h);
  }
}

// static
LRESULT CALLBACK TrayIcon::HelperWndProc(HWND hwnd, UINT message,
                                         WPARAM wparam,
                                         LPARAM lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto* cs = reinterpret_cast<CREATESTRUCTW*>(lparam);
    SetWindowLongPtrW(hwnd, GWLP_USERDATA,
                      reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
    return TRUE;
  }
  if (message == WM_NCDESTROY) {
    auto* self = reinterpret_cast<TrayIcon*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
    if (self != nullptr && self->helper_hwnd_ == hwnd) {
      // Unexpected external destruction of the helper window: invalidate handle
      // and recover the tray icon on the fallback main window or restore UI.
      self->helper_hwnd_ = nullptr;
      self->menu_pending_ = false;
      if (self->added_) {
        self->added_ = self->AddIcon();
        if (!self->added_ && self->on_action_) {
          const ActionCallback on_action = self->on_action_;
          on_action("lost");
        }
      }
    }
    return DefWindowProcW(hwnd, message, wparam, lparam);
  }
  auto* self = reinterpret_cast<TrayIcon*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  if (self != nullptr) {
    if (auto r = self->HandleMessage(hwnd, message, wparam, lparam)) {
      return *r;
    }
  }
  return DefWindowProcW(hwnd, message, wparam, lparam);
}

bool TrayIcon::Show() {
  if (added_) {
    return true;
  }
  added_ = AddIcon();
  return added_;
}

bool TrayIcon::AddIcon() {
  HWND target = TargetHwnd();
  if (target == nullptr) {
    return false;
  }
  NOTIFYICONDATAW nid = {};
  nid.cbSize = sizeof(nid);
  nid.hWnd = target;
  nid.uID = kTrayIconId;
  nid.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  nid.uCallbackMessage = kTrayCallbackMsg;
  nid.hIcon = icon_;
  wcscpy_s(nid.szTip, L"reHLSW");
  return Shell_NotifyIconW(NIM_ADD, &nid) != FALSE;
}

void TrayIcon::Remove() {
  if (!added_) {
    return;
  }
  HWND target = TargetHwnd();
  if (target != nullptr) {
    NOTIFYICONDATAW nid = {};
    nid.cbSize = sizeof(nid);
    nid.hWnd = target;
    nid.uID = kTrayIconId;
    Shell_NotifyIconW(NIM_DELETE, &nid);
  }
  added_ = false;
}

void TrayIcon::ShowContextMenu(HWND hwnd, POINT at) {
  if (menu_open_) {
    return;
  }
  HMENU menu = CreatePopupMenu();
  if (menu == nullptr) {
    return;
  }
  // TrackPopupMenuEx runs a nested modal message loop: snapshot callback, entry IDs,
  // and liveness so destroying TrayIcon or mutating entries_ during the menu never UAFs.
  const std::weak_ptr<bool> alive = alive_;
  const ActionCallback on_action = on_action_;
  const PopupRunner popup_runner = popup_runner_;
  std::vector<std::string> ids;
  if (!entries_.empty()) {
    ids.reserve(entries_.size());
    for (size_t i = 0; i < entries_.size(); i++) {
      const auto& e = entries_[i];
      ids.push_back(e.id);
      if (e.id.empty()) {
        AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
      } else {
        AppendMenuW(menu, MF_STRING | (e.checked ? MF_CHECKED : 0),
                    kCmdBase + static_cast<UINT>(i), e.label.c_str());
      }
    }
    if (entries_.front().id == "open") {
      SetMenuDefaultItem(menu, kCmdBase, FALSE);
    }
  } else {
    const Entry defaults[] = {
        {"open", L"Open reHLSW", false},
        {"", L"", false},
        {"servers", L"Servers", false},
        {"games", L"Games", false},
        {"settings", L"Settings", false},
        {"", L"", false},
        {"exit", L"Exit reHLSW", false},
    };
    ids.reserve(std::size(defaults));
    for (size_t i = 0; i < std::size(defaults); i++) {
      ids.push_back(defaults[i].id);
      if (defaults[i].id.empty()) {
        AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
      } else {
        AppendMenuW(menu, MF_STRING, kCmdBase + static_cast<UINT>(i),
                    defaults[i].label.c_str());
      }
    }
    SetMenuDefaultItem(menu, kCmdBase, FALSE);
  }

  UINT chosen = 0;
  {
    menu_open_ = true;
    MenuOpenGuard guard{alive, &menu_open_};
    if (popup_runner) {
      chosen = popup_runner(menu, at, hwnd);
    } else {
      // Required by Win32 so clicking outside the popup menu dismisses it immediately
      // and Windows 10/11 overflow flyout hands focus cleanly on the first click.
      SetForegroundWindow(hwnd);
      chosen = TrackPopupMenuEx(
          menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON,
          at.x, at.y, hwnd, nullptr);
      if (!alive.expired()) {
        PostMessageW(hwnd, WM_NULL, 0, 0);
      }
    }
  }
  DestroyMenu(menu);

  if (alive.expired() || !on_action || chosen < kCmdBase) {
    return;
  }
  const size_t idx = static_cast<size_t>(chosen - kCmdBase);
  if (idx < ids.size() && !ids[idx].empty()) {
    on_action(ids[idx]);
  }
}

std::optional<LRESULT> TrayIcon::Handle(HWND hwnd, UINT message,
                                        WPARAM wparam, LPARAM lparam) {
  // When the dedicated helper window exists, it owns tray messages and
  // TaskbarCreated broadcasts; avoid double-handling on the main window.
  if (helper_hwnd_ != nullptr && hwnd != helper_hwnd_) {
    return std::nullopt;
  }
  return HandleMessage(hwnd, message, wparam, lparam);
}

std::optional<LRESULT> TrayIcon::HandleMessage(HWND hwnd, UINT message,
                                               WPARAM /*wparam*/, LPARAM lparam) {
  if (message == WM_CLOSE && hwnd == helper_hwnd_) {
    // Consume unsolicited external WM_CLOSE so the hidden helper window stays alive.
    return 0;
  }
  if (taskbar_created_msg_ != 0 && message == taskbar_created_msg_) {
    if (added_) {
      // Explorer restarted: restore the icon, or show the window if impossible.
      added_ = AddIcon();
      if (!added_ && on_action_) {
        const ActionCallback on_action = on_action_;
        on_action("lost");
      }
    }
    return 0;
  }
  if (message == kShowMenuMsg) {
    menu_pending_ = false;
    if (!menu_open_) {
      ShowContextMenu(hwnd, pending_menu_pos_);
    }
    return 0;
  }
  if (message != kTrayCallbackMsg) {
    return std::nullopt;
  }
  const UINT event = LOWORD(lparam);
  if (event == WM_LBUTTONUP) {
    if (!menu_open_ && on_action_) {
      const ActionCallback on_action = on_action_;
      on_action("toggle");
    }
    return 0;
  }
  if (event == WM_RBUTTONUP || event == WM_CONTEXTMENU) {
    if (!menu_open_ && !menu_pending_) {
      GetCursorPos(&pending_menu_pos_);
      menu_pending_ = true;
      if (!PostMessageW(hwnd, kShowMenuMsg, 0, 0)) {
        menu_pending_ = false;
        ShowContextMenu(hwnd, pending_menu_pos_);
      }
    }
    return 0;
  }
  return 0;
}
