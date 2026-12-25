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
class TrayIcon {
 public:
  // Called with one of: "open", "servers", "games", "settings", "exit".
  using ActionCallback = std::function<void(const std::string& action)>;

  TrayIcon(HWND window, ActionCallback on_action);
  ~TrayIcon();

  bool active() const { return added_; }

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


  // Handles tray callback and TaskbarCreated messages; returns nullopt if unhandled.
  std::optional<LRESULT> Handle(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam);

 private:
  void ShowContextMenu(HWND hwnd);
  bool AddIcon();

  HWND window_;
  ActionCallback on_action_;
  HICON icon_ = nullptr;
  UINT taskbar_created_msg_ = 0;
  bool added_ = false;
  std::vector<Entry> entries_;
  std::shared_ptr<bool> alive_ = std::make_shared<bool>(true);
};

#endif  // RUNNER_TRAY_ICON_H_
