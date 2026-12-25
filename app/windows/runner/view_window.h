#ifndef RUNNER_VIEW_WINDOW_H_
#define RUNNER_VIEW_WINDOW_H_

#include <flutter/binary_messenger.h>
#include <flutter_windows.h>

#include <memory>
#include <string>

#include "frameless.h"
#include "win32_window.h"

// Encapsulates the Flutter Windows multi-view C ABI behind dynamic runtime lookup in
// flutter_windows.dll so future Flutter SDK upgrades cannot break link-time builds and
// gracefully fall back to the Dart in-window overlay if the private symbols change.
namespace flutter_multiview {
bool IsAvailable();
FlutterDesktopEngineRef EngineForId(int64_t engine_id);
FlutterDesktopEngineRef FindPrimaryEngine();
FlutterDesktopViewControllerRef CreateViewController(
    FlutterDesktopEngineRef engine, int width, int height);
}  // namespace flutter_multiview

// A further top-level window (Games) showing a second view of the same engine: one process, one Dart isolate, shared
// core state. Own frame as the main window, its own channel "rehlsw/window/VIEW".
class ViewWindow : public Win32Window {
 public:
  ViewWindow(FlutterDesktopEngineRef engine, flutter::BinaryMessenger* messenger);
  virtual ~ViewWindow();

  // The view id of this window (0 before it exists).
  int64_t view_id() const { return view_id_; }

  // Native HWND of the hosted Flutter view child (nullptr before creation / after drop).
  HWND child_hwnd() const { return child_hwnd_; }

  // The window was closed (it is gone; the owner drops it).
  bool closed() const { return closed_; }

  // Modal to [owner] (13 S52a): the owner is disabled and stays below until this window closes.
  void SetModalOwner(HWND owner);

  // Clears modal tracking when an owner window is destroyed while dialogs may still be open.
  static void OwnerDestroyed(HWND owner);


 protected:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam, LPARAM const lparam) noexcept override;

 private:
  // Removes the Flutter view (and the frame handler) before the window itself goes.
  void DropView();

  // Enables and activates the modal owner again; before this window goes, so activation returns to the owner.
  void ReleaseOwner();
  HWND modal_self_ = nullptr;

  FlutterDesktopEngineRef engine_;
  flutter::BinaryMessenger* messenger_;
  FlutterDesktopViewControllerRef controller_ = nullptr;
  HWND child_hwnd_ = nullptr;
  int64_t view_id_ = 0;
  bool closed_ = false;
  std::unique_ptr<Frameless> frameless_;
};

#endif  // RUNNER_VIEW_WINDOW_H_
