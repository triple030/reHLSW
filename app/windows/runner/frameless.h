#ifndef RUNNER_FRAMELESS_H_
#define RUNNER_FRAMELESS_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>
#include <shellapi.h>

#include "cloak_cap.h"
#include "window_snap.h"

#include <functional>
#include <memory>
#include <optional>
#include <string>

// Frameless window per design: no system frame, transparent shadow margin drawn
// by Flutter, resize band across the visible edge, drag and caption commands from
// Dart over the channel "rehlsw/window" (the main window) or "rehlsw/window/VIEW" (other windows of the same engine).
class Frameless {
 public:
  using Result = std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>;

  Frameless(HWND window, HWND child, flutter::BinaryMessenger* messenger,
            const std::string& channel = "rehlsw/window");
  ~Frameless();

  // Handles a message of the top-level window; nullopt passes it on.
  std::optional<LRESULT> Handle(HWND hwnd, UINT message, WPARAM wparam,
                                LPARAM lparam);

  // Methods this class does not know (openWindow, tray calls of the main window); false: not implemented.
  std::function<bool(const std::string& method, const flutter::EncodableValue* args, Result& result)> extra;

  // Sends an event from the runner to Dart over this window's channel.
  void Notify(const std::string& method, const flutter::EncodableValue& arg);

  // 13 S52m: a WM_CLOSE the app did not ask for ("close") while the app answers closes itself ("askClose"): told to
  // the app as "closeAsked"; true: the window stays.
  bool CloseToApp();

  // Live size: while a size is dragged the Flutter view is sized in steps of kViewStep physical px, never smaller than
  // the client area, so the engine does not make a new surface and wait for its frame at every pixel; the app lays out
  // at the client size sent as "clientSize". At rest the view is the client area. Off until the app asks ("liveSize").
  // True: the child was sized here.
  bool SizeChild(int width, int height);

  // Cloaks the window before showing/restoring when Smooth Window Rendering is on so DWM never flashes the stale buffer.
  void PrepareRestore();

  // 13 S52c: a further window opens unseen until the app says its content is drawn ("uncloak"), at the latest after [ms]
  // (13 S52h: held on a thread pool timer, so also while the window's own thread is blocked).
  void CloakUntilReady(UINT ms);

  // Called before the Flutter view exists (WM_NCCALCSIZE during creation).
  // Check runs: no size limit from the screen.
  static void OpenMaxTrack(MINMAXINFO* info);
  static std::optional<LRESULT> HandleEarly(HWND hwnd, UINT message,
                                            WPARAM wparam, LPARAM lparam);
  // True when DWM composition, SetWindowCompositionAttribute, and DirectComposition are all available.
  static bool SupportsTransparency();
  // Applies per-pixel transparent window accent policy matching Frameless windows.
  static void ApplyTransparentAccent(HWND hwnd);

 private:
  LRESULT HitTest(POINT screen) const;
  // 13 S53f: the window rect a move ([move]) or a size drag of [edges] gives from the drag start, stuck to the other
  // shown windows.
  void Snap(RECT* rect, bool move, int edges);
  // Shown in normal state (not hidden, minimized, maximized or cloaked): a window others stick to.
  bool Shown() const;
  // Physical px: the shadow margins, and the visible part of a window rect.
  RECT Margins() const;
  RECT VisibleOf(const RECT& window) const;
  // Physical px: the smallest window rect (the app's minimum plus the shadow margins, cut to the work area: 13 S53b).
  SIZE MinTrack() const;
  // Files dropped on the window or its view (08 G50).
  void Dropped(HDROP drop);
  double Scale() const;
  void NotifyMaximized();
  void Cloak(bool on);
  // 13 S52n: a window of a fixed size (setFrame with grip 0)
  void SetFixed(bool on);
  // The view back to the exact client size after a drag.
  void Settle();
  static LRESULT CALLBACK ChildProc(HWND hwnd, UINT message, WPARAM wparam,
                                    LPARAM lparam);

  static constexpr UINT_PTR kUncloakTimer = 0x5109;
  static constexpr UINT_PTR kSettleTimer = 0x510A;
  static constexpr int kViewStep = 256;
  static constexpr UINT kSettleMs = 200;
  // 13 S53f: logical px; an edge closer than this to another sticks to it.
  static constexpr double kSnapPx = 6;

  HWND window_;
  HWND child_;
  WNDPROC child_proc_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  // Logical px: shadow margins and the resize band each side of the edge.
  double left_ = 0, top_ = 0, right_ = 0, bottom_ = 0, grip_ = 6;
  double req_left_ = 0, req_top_ = 0, req_right_ = 0, req_bottom_ = 0;
  // Smallest visible window; small until the app sets its own (the start size is never clamped).
  double min_w_ = 200, min_h_ = 200;
  bool composited_ = SupportsTransparency();
  bool maximized_ = false;
  bool minimized_ = false;
  bool fixed_ = false;
  // 08 GD5a: sizable in height only (the width stays)
  bool lock_w_ = false;
  bool styled_lock_ = false;
  bool ask_close_ = false;
  bool app_close_ = false;
  bool hidden_ = false;
  bool smooth_ = false;
  bool cloaked_ = false;
  // the window waits for its first content (13 S52c): Smooth Window Rendering never shows it early
  bool ready_cloak_ = false;
  CloakCap cap_;
  bool live_ = false;
  bool sizing_ = false;
  // 13 S53f: the pointer, the window rect and the DPI where the current drag began
  bool drag_ = false;
  DragStart drag_start_ = {{0, 0, 0, 0}, 0, 0, 0};
  ULONGLONG last_size_ = 0;
};

#endif  // RUNNER_FRAMELESS_H_
