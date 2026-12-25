#ifndef RUNNER_POPUP_WINDOW_H_
#define RUNNER_POPUP_WINDOW_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter_windows.h>
#include <windows.h>

#include <functional>
#include <memory>
#include <string>

#include "cloak_cap.h"
#include "popup_place.h"

class PopupManager;

// Pooled native WS_POPUP window hosting a secondary FlutterView for menus,
// dropdowns, and submenus so they can extend beyond the owner window frame.
class PopupWindow {
 public:
  struct OpenParams {
    int slot = 0;
    int64_t owner_view_id = 0;
    int parent_slot = -1;
    HWND owner_top_hwnd = nullptr;
    HWND win32_owner_hwnd = nullptr;
    HWND coord_hwnd = nullptr;
    double anchor_left = 0.0;
    double anchor_top = 0.0;
    double anchor_right = 0.0;
    double anchor_bottom = 0.0;
    double width = 100.0;
    double height = 100.0;
    PopupMargins margins{};
    bool prefer_above = false;
    bool is_submenu = false;
    bool focusable = false;
  };

  PopupWindow(PopupManager* manager, int slot);
  ~PopupWindow();

  PopupWindow(const PopupWindow&) = delete;
  PopupWindow& operator=(const PopupWindow&) = delete;

  bool Open(FlutterDesktopEngineRef engine, const OpenParams& params,
            PopupPlaced* out_placed);
  bool Resize(HWND coord_hwnd, double width, double height,
              bool has_anchor, double anchor_left, double anchor_top,
              double anchor_right, double anchor_bottom,
              PopupPlaced* out_placed);
  void Reveal();
  void Hide();
  void ClearOwner();
  void DropView();

  HWND hwnd() const { return hwnd_; }
  HWND child_hwnd() const { return child_; }
  HWND owner_hwnd() const { return owner_hwnd_; }
  int64_t owner_view_id() const { return owner_view_id_; }
  int64_t view_id() const { return view_id_; }
  int slot() const { return slot_; }
  int parent_slot() const { return parent_slot_; }
  bool active() const { return active_; }
  bool revealed() const { return revealed_; }
  bool focusable() const { return focusable_; }
  bool OwnsHwnd(HWND h) const;

 private:
  static constexpr UINT_PTR kUncloakTimer = 0x5110;
  static constexpr UINT kCloakCapMs = 250;

  bool EnsureCreated(FlutterDesktopEngineRef engine, const PopupPlaced& placed,
                     HWND win32_owner);
  void ApplyMarginsAndPlace(const PopupPlaced& placed, bool show_window);
  void ApplyExStyleAndOwner(HWND win32_owner);
  void CloakForReveal();
  void Uncloak();
  LRESULT HitTest(POINT screen_pt) const;
  LRESULT MessageHandler(HWND hwnd, UINT message, WPARAM wparam,
                         LPARAM lparam) noexcept;

  static LRESULT CALLBACK WndProc(HWND hwnd, UINT message, WPARAM wparam,
                                  LPARAM lparam) noexcept;
  static LRESULT CALLBACK ChildProc(HWND hwnd, UINT message, WPARAM wparam,
                                    LPARAM lparam);

  PopupManager* manager_;
  int slot_;
  HWND hwnd_ = nullptr;
  HWND child_ = nullptr;
  WNDPROC child_proc_ = nullptr;
  FlutterDesktopViewControllerRef controller_ = nullptr;
  int64_t view_id_ = 0;

  HWND owner_hwnd_ = nullptr;
  int64_t owner_view_id_ = 0;
  int parent_slot_ = -1;

  double anchor_left_ = 0.0;
  double anchor_top_ = 0.0;
  double anchor_right_ = 0.0;
  double anchor_bottom_ = 0.0;
  double width_ = 100.0;
  double height_ = 100.0;
  PopupMargins margins_{};
  bool prefer_above_ = false;
  bool is_submenu_ = false;
  bool focusable_ = false;

  int pm_l_ = 0;
  int pm_t_ = 0;
  int pm_r_ = 0;
  int pm_b_ = 0;

  bool active_ = false;
  bool revealed_ = false;
  bool placing_ = false;
  bool cloaked_ = false;
  CloakCap cloak_cap_;
};

// Manages the 2-slot native popup pool and the "rehlsw/popup" platform channel.
class PopupManager {
 public:
  struct OwnerHandles {
    HWND top = nullptr;
    HWND child = nullptr;
  };
  using OwnerLookupFn = std::function<OwnerHandles(int64_t owner_view_id)>;

  PopupManager(flutter::BinaryMessenger* messenger, OwnerLookupFn lookup_owner);
  ~PopupManager();

  PopupManager(const PopupManager&) = delete;
  PopupManager& operator=(const PopupManager&) = delete;

  // Hooks owner top-level and child messages for dismissal and wheel forwarding.
  static void HandleOwnerMessage(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp,
                                 bool* handled, LRESULT* result);

  // Hides any popups belonging to [owner_hwnd] when that window is destroyed.
  static void NotifyOwnerDestroyed(HWND owner_hwnd);

  bool IsActivePopupHwnd(HWND h) const;
  bool IsFocusablePopupHwnd(HWND h) const;
  void DismissSlotFromNative(int slot, const char* reason);

 private:
  using Result = std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>;

  void OnMethodCall(const flutter::MethodCall<flutter::EncodableValue>& call,
                    Result result);
  void HandleOpen(const flutter::EncodableValue* args, Result result);
  void HandleResize(const flutter::EncodableValue* args, Result result);
  void HandleReveal(const flutter::EncodableValue* args, Result result);
  void HandleHide(const flutter::EncodableValue* args, Result result);

  void HandleOwnerMessageImpl(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp,
                              bool* handled, LRESULT* result);
  void OwnerDestroyedImpl(HWND owner_hwnd);

  bool HasActivePopup() const;
  bool HasVisiblePopup() const;
  PopupWindow* FindVisiblePopupForHwnd(HWND h) const;
  void HideSlotInternal(int slot);
  void DismissAll(const char* reason);
  void DismissForOwner(HWND owner_hwnd, const char* reason);
  void EmitDismissed(int slot, const char* reason);

  static PopupManager* instance_;

  OwnerLookupFn lookup_owner_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::unique_ptr<PopupWindow> slots_[2];
};

#endif  // RUNNER_POPUP_WINDOW_H_
