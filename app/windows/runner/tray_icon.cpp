#include "tray_icon.h"

#include <cstring>

#include "resource.h"
#include "utils.h"

namespace {

constexpr UINT kTrayIconId = 1;
constexpr UINT kTrayCallbackMsg = WM_APP + 1;

constexpr UINT kCmdOpen = 1001;
constexpr UINT kCmdServers = 1002;
constexpr UINT kCmdGames = 1003;
constexpr UINT kCmdSettings = 1004;
constexpr UINT kCmdExit = 1005;

}  // namespace

TrayIcon::TrayIcon(HWND window, ActionCallback on_action)
    : window_(window), on_action_(std::move(on_action)) {
  taskbar_created_msg_ = RegisterWindowMessageW(L"TaskbarCreated");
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
  if (icon_ != nullptr) {
    DestroyIcon(icon_);
    icon_ = nullptr;
  }
}

bool TrayIcon::Show() {
  if (added_) {
    return true;
  }
  added_ = AddIcon();
  return added_;
}

bool TrayIcon::AddIcon() {
  NOTIFYICONDATAW nid = {};
  nid.cbSize = sizeof(nid);
  nid.hWnd = window_;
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
  NOTIFYICONDATAW nid = {};
  nid.cbSize = sizeof(nid);
  nid.hWnd = window_;
  nid.uID = kTrayIconId;
  Shell_NotifyIconW(NIM_DELETE, &nid);
  added_ = false;
}

void TrayIcon::ShowContextMenu(HWND hwnd) {
  HMENU menu = CreatePopupMenu();
  if (menu == nullptr) {
    return;
  }
  // TrackPopupMenuEx runs a nested modal message loop: snapshot callback, entry IDs,
  // and liveness so destroying TrayIcon or mutating entries_ during the menu never UAFs.
  const std::weak_ptr<bool> alive = alive_;
  const ActionCallback on_action = on_action_;
  if (!entries_.empty()) {
    // the app's menu: command 2000 + index, the chosen id goes back as the action
    std::vector<std::string> ids;
    ids.reserve(entries_.size());
    for (size_t i = 0; i < entries_.size(); i++) {
      const auto& e = entries_[i];
      ids.push_back(e.id);
      if (e.id.empty()) {
        AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
      } else {
        AppendMenuW(menu, MF_STRING | (e.checked ? MF_CHECKED : 0), 2000 + static_cast<UINT>(i), e.label.c_str());
      }
    }
    if (entries_.front().id == "open") {
      SetMenuDefaultItem(menu, 2000, FALSE);
    }
    POINT at = {};
    GetCursorPos(&at);
    SetForegroundWindow(hwnd);
    const UINT chosen = TrackPopupMenuEx(menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, at.x, at.y, hwnd, nullptr);
    if (!alive.expired()) {
      PostMessageW(hwnd, WM_NULL, 0, 0);
    }
    DestroyMenu(menu);
    if (alive.expired() || !on_action) {
      return;
    }
    if (chosen >= 2000 && static_cast<size_t>(chosen - 2000) < ids.size()) {
      const std::string& id = ids[chosen - 2000];
      if (!id.empty()) {
        on_action(id);
      }
    }
    return;
  }
  AppendMenuW(menu, MF_STRING, kCmdOpen, L"Open reHLSW");
  SetMenuDefaultItem(menu, kCmdOpen, FALSE);
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kCmdServers, L"Servers");
  AppendMenuW(menu, MF_STRING, kCmdGames, L"Games");
  AppendMenuW(menu, MF_STRING, kCmdSettings, L"Settings");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kCmdExit, L"Exit reHLSW");

  POINT pt = {};
  GetCursorPos(&pt);
  // Required by Win32 so clicking outside the popup menu dismisses it immediately.
  SetForegroundWindow(hwnd);
  const UINT cmd = TrackPopupMenuEx(
      menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON, pt.x, pt.y, hwnd,
      nullptr);
  if (!alive.expired()) {
    PostMessageW(hwnd, WM_NULL, 0, 0);
  }
  DestroyMenu(menu);

  if (cmd == 0 || alive.expired() || !on_action) {
    return;
  }
  switch (cmd) {
    case kCmdOpen:
      on_action("open");
      break;
    case kCmdServers:
      on_action("servers");
      break;
    case kCmdGames:
      on_action("games");
      break;
    case kCmdSettings:
      on_action("settings");
      break;
    case kCmdExit:
      on_action("exit");
      break;
  }
}

std::optional<LRESULT> TrayIcon::Handle(HWND hwnd, UINT message,
                                        WPARAM /*wparam*/, LPARAM lparam) {
  if (taskbar_created_msg_ != 0 && message == taskbar_created_msg_) {
    if (added_) {
      // Explorer restarted: the icon back, or the window shown (a hidden window without an icon is unreachable)
      added_ = AddIcon();
      if (!added_ && on_action_) {
        on_action_("lost");
      }
    }
    return 0;
  }
  if (message != kTrayCallbackMsg) {
    return std::nullopt;
  }
  const UINT event = LOWORD(lparam);
  if (event == WM_LBUTTONUP) {
    if (on_action_) {
      on_action_("toggle");
    }
    return 0;
  }
  if (event == WM_RBUTTONUP || event == WM_CONTEXTMENU) {
    ShowContextMenu(hwnd);
    return 0;
  }
  return 0;
}
