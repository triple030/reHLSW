#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>

#include <map>
#include <memory>
#include <string>

#include "frameless.h"
#include "popup_window.h"
#include "tray_icon.h"
#include "view_window.h"
#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Own frame (no system frame), see frameless.h.
  std::unique_ptr<Frameless> frameless_;

  // System tray icon (notification area) for close-to-tray; null in offscreen check runs.
  std::unique_ptr<TrayIcon> tray_;
  static constexpr UINT_PTR kExitFallbackTimer = 0x5108;
  static constexpr UINT kExitFallbackMs = 3500;
  bool exiting_ = false;
  bool close_pending_ = false;
  // 13 S45b: the app said before its first frame that the start plan keeps this window in the tray
  bool start_hidden_ = false;
  // 13 S43: once the app sent its tray menu, a click and Open reHLSW go to the app (it opens the start window)
  bool click_to_app_ = false;

  // Further windows of the same engine by kind (Games), see view_window.h.
  std::map<std::string, std::unique_ptr<ViewWindow>> views_;

  // Pooled native OS popup windows (menus, dropdowns, submenus), see popup_window.h.
  std::unique_ptr<PopupManager> popup_manager_;

  // openWindow {engine, kind, title, width, height, x, y}: the view id of the window (an open one is brought up).
  bool OpenWindow(const flutter::EncodableValue* args, Frameless::Result& result);

  void RestoreFromTray();
  // user: the close button (13 S43a: the tray notice may show), else a hide by the program
  // False when there is no tray icon to hide into (the window stays).
  bool HideToTray(bool user = false);
  void BeginExit();

  // Check runs: window rects and whether this process is in the foreground, into the shot's log.
  void LogOffscreen();
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
