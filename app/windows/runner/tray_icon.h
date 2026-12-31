#ifndef RUNNER_TRAY_ICON_H_
#define RUNNER_TRAY_ICON_H_

#include <windows.h>
#include <shellapi.h>

#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <vector>

// Windows notification area (system tray) icon for the main window.
// Handles left-click restore, right-click context menu and Explorer restarts.
// Hosts shell notifications and TrackPopupMenuEx on a dedicated, always-enabled
// hidden top-level helper HWND so modal dialogs disabling the main window never
// disable tray interaction or swallow first-click exit.
class TrayIcon {
 public:
  // Called with one of: "open", "servers", "games", "settings", "exit", "toggle", "lost".
  using ActionCallback = std::function<void(const std::string& action)>;

  // Test hook replacing TrackPopupMenuEx when set.
  using PopupRunner = std::function<UINT(HMENU menu, POINT pt, HWND owner)>;

  TrayIcon(HWND window, ActionCallback on_action);
  ~TrayIcon();

  bool active() const { return added_; }
  HWND helper_hwnd() const { return helper_hwnd_; }
  bool menu_open() const { return menu_open_; }

  // Adds the icon to the Windows notification area; returns false if Shell_NotifyIconW fails.
  bool Show();

  // Removes the icon from the Windows notification area.
  void Remove();

  // One menu entry from the app: an empty id is a group line.
  struct Entry {
    std::string id;
    std::wstring label;
    bool checked = false;
  };

  // The menu as the app sent it (13 S45c); before that the built-in English one.
  void SetMenu(const std::vector<Entry>& entries) { entries_ = entries; }

  // Replaces TrackPopupMenuEx in unit tests.
  void SetPopupRunnerForTest(PopupRunner runner) { popup_runner_ = std::move(runner); }

  // Handles tray callback and TaskbarCreated messages; returns nullopt if unhandled.
  std::optional<LRESULT> Handle(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam);

 private:
  static LRESULT CALLBACK HelperWndProc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) noexcept;
  void CreateHelperWindow();
  void DestroyHelperWindow();
  HWND TargetHwnd() const { return helper_hwnd_ != nullptr ? helper_hwnd_ : window_; }
  std::optional<LRESULT> HandleMessage(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam);
  void ShowContextMenu(HWND hwnd, POINT at);
  bool AddIcon();

  HWND window_;
  HWND helper_hwnd_ = nullptr;
  ActionCallback on_action_;
  PopupRunner popup_runner_;
  HICON icon_ = nullptr;
  UINT taskbar_created_msg_ = 0;
  bool added_ = false;
  bool menu_open_ = false;
  bool menu_pending_ = false;
  POINT pending_menu_pos_ = {};
  std::vector<Entry> entries_;
  std::shared_ptr<bool> alive_ = std::make_shared<bool>(true);
};

#endif  // RUNNER_TRAY_ICON_H_
