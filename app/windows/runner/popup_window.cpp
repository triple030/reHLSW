#include "popup_window.h"

#include <dwmapi.h>
#include <flutter/standard_method_codec.h>
#include <windowsx.h>

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>

#include "frameless.h"
#include "utils.h"
#include "view_window.h"
#include "win32_window.h"

namespace {

constexpr wchar_t kPopupClassName[] = L"REHLSW_POPUP_WINDOW";
constexpr wchar_t kPopupProp[] = L"rehlsw.popup";

constexpr DWORD kDwmwaWindowCornerPreference = 33;
constexpr DWORD kDwmwcpDoNotRound = 1;
constexpr DWORD kDwmwaBorderColor = 34;
constexpr COLORREF kDwmwaColorNone = 0xFFFFFFFE;

bool NativePopupsDisabledByEnv() {
  char* v = nullptr;
  size_t n = 0;
  bool disabled = false;
  if (_dupenv_s(&v, &n, "REHLSW_NATIVE_POPUPS") == 0 && v != nullptr) {
    disabled = (std::strcmp(v, "0") == 0);
    free(v);
  }
  return disabled;
}

bool EnsurePopupClassRegistered(WNDPROC proc) {
  static bool registered = false;
  if (registered) {
    return true;
  }
  WNDCLASSW wc{};
  wc.style = CS_HREDRAW | CS_VREDRAW;
  wc.lpfnWndProc = proc;
  wc.hInstance = ::GetModuleHandleW(nullptr);
  wc.hIcon = nullptr;
  wc.hCursor = ::LoadCursorW(nullptr, IDC_ARROW);
  wc.hbrBackground = nullptr;
  wc.lpszClassName = kPopupClassName;
  if (::RegisterClassW(&wc) != 0 || ::GetLastError() == ERROR_CLASS_ALREADY_EXISTS) {
    registered = true;
    return true;
  }
  return false;
}

bool HasKey(const flutter::EncodableMap& map, const char* key) {
  return map.find(flutter::EncodableValue(std::string(key))) != map.end();
}

double MapDouble(const flutter::EncodableMap& map, const char* key,
                 double fallback) {
  auto it = map.find(flutter::EncodableValue(std::string(key)));
  if (it == map.end()) {
    return fallback;
  }
  if (const double* d = std::get_if<double>(&it->second)) {
    return *d;
  }
  if (const int32_t* i = std::get_if<int32_t>(&it->second)) {
    return static_cast<double>(*i);
  }
  if (const int64_t* l = std::get_if<int64_t>(&it->second)) {
    return static_cast<double>(*l);
  }
  return fallback;
}

int64_t MapInt(const flutter::EncodableMap& map, const char* key,
               int64_t fallback) {
  auto it = map.find(flutter::EncodableValue(std::string(key)));
  if (it == map.end()) {
    return fallback;
  }
  if (const int32_t* i = std::get_if<int32_t>(&it->second)) {
    return static_cast<int64_t>(*i);
  }
  if (const int64_t* l = std::get_if<int64_t>(&it->second)) {
    return *l;
  }
  if (const double* d = std::get_if<double>(&it->second)) {
    if (std::isfinite(*d) && *d >= -1e15 && *d <= 1e15) {
      return static_cast<int64_t>(*d);
    }
  }
  return fallback;
}

bool MapBool(const flutter::EncodableMap& map, const char* key, bool fallback) {
  auto it = map.find(flutter::EncodableValue(std::string(key)));
  if (it == map.end()) {
    return fallback;
  }
  if (const bool* b = std::get_if<bool>(&it->second)) {
    return *b;
  }
  return fallback;
}

PopupPlaced ComputePlacement(HWND coord_hwnd, double anchor_left,
                             double anchor_top, double anchor_right,
                             double anchor_bottom, double width, double height,
                             const PopupMargins& margins, bool prefer_above,
                             bool is_submenu) {
  static constexpr double kMaxCoord = 1000000.0;
  auto sanitize_coord = [](double v, double fallback) -> double {
    if (!std::isfinite(v)) {
      v = fallback;
    }
    return std::clamp(v, -kMaxCoord, kMaxCoord);
  };
  POINT origin = {0, 0};
  ::ClientToScreen(coord_hwnd, &origin);
  const double owner_scale = GetWindowDpi(coord_hwnd) / 96.0;
  const double safe_al = sanitize_coord(anchor_left, 0.0);
  const double safe_at = sanitize_coord(anchor_top, 0.0);
  const double safe_ar = sanitize_coord(anchor_right, safe_al);
  const double safe_ab = sanitize_coord(anchor_bottom, safe_at);
  const PopupAnchor phys_anchor{
      sanitize_coord(origin.x + safe_al * owner_scale,
                     static_cast<double>(origin.x)),
      sanitize_coord(origin.y + safe_at * owner_scale,
                     static_cast<double>(origin.y)),
      sanitize_coord(origin.x + safe_ar * owner_scale,
                     static_cast<double>(origin.x)),
      sanitize_coord(origin.y + safe_ab * owner_scale,
                     static_cast<double>(origin.y)),
  };
  const POINT anchor_tl{
      static_cast<LONG>(std::floor(phys_anchor.left + 0.5)),
      static_cast<LONG>(std::floor(phys_anchor.top + 0.5)),
  };
  HMONITOR mon = ::MonitorFromPoint(anchor_tl, MONITOR_DEFAULTTONEAREST);
  const PlaceRect work = GetMonitorWorkArea(mon);
  return PlacePopup(phys_anchor, width, height, margins, prefer_above,
                    is_submenu, work);
}

void ApplyPopupDwmStyle(HWND hwnd) {
  Frameless::ApplyTransparentAccent(hwnd);
  DWMNCRENDERINGPOLICY ncrp = DWMNCRP_DISABLED;
  ::DwmSetWindowAttribute(hwnd, DWMWA_NCRENDERING_POLICY, &ncrp, sizeof(ncrp));
  DWORD corner = kDwmwcpDoNotRound;
  ::DwmSetWindowAttribute(hwnd, kDwmwaWindowCornerPreference, &corner,
                          sizeof(corner));
  COLORREF border = kDwmwaColorNone;
  ::DwmSetWindowAttribute(hwnd, kDwmwaBorderColor, &border, sizeof(border));
}

}  // namespace

// --- PopupWindow ---

PopupWindow::PopupWindow(PopupManager* manager, int slot)
    : manager_(manager), slot_(slot) {}

PopupWindow::~PopupWindow() {
  DropView();
}

bool PopupWindow::EnsureCreated(FlutterDesktopEngineRef engine,
                                const PopupPlaced& placed, HWND win32_owner) {
  if ((hwnd_ == nullptr && controller_ != nullptr) ||
      (hwnd_ != nullptr && !::IsWindow(hwnd_))) {
    DropView();
  }
  if (hwnd_ != nullptr && controller_ != nullptr) {
    return true;
  }
  if (hwnd_ != nullptr) {
    DropView();
  }
  if (!EnsurePopupClassRegistered(&PopupWindow::WndProc)) {
    return false;
  }
  DWORD ex_style = WS_EX_TOOLWINDOW | WS_EX_TOPMOST;
  if (!focusable_) {
    ex_style |= WS_EX_NOACTIVATE;
  }
  const DWORD style = WS_POPUP | WS_CLIPSIBLINGS | WS_CLIPCHILDREN;
  HWND created = ::CreateWindowExW(
      ex_style, kPopupClassName, L"", style, placed.x, placed.y, placed.w,
      placed.h, win32_owner, nullptr, ::GetModuleHandleW(nullptr), this);
  if (created == nullptr) {
    return false;
  }
  hwnd_ = created;
  ApplyPopupDwmStyle(hwnd_);
  ::SetWindowPos(hwnd_, nullptr, 0, 0, 0, 0,
                 SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                     SWP_NOACTIVATE);

  controller_ =
      flutter_multiview::CreateViewController(engine, placed.w, placed.h);
  if (controller_ == nullptr) {
    HWND h = hwnd_;
    hwnd_ = nullptr;
    ::DestroyWindow(h);
    return false;
  }
  view_id_ = FlutterDesktopViewControllerGetViewId(controller_);
  child_ = FlutterDesktopViewGetHWND(
      FlutterDesktopViewControllerGetView(controller_));
  if (child_ == nullptr) {
    DropView();
    return false;
  }
  ::SetParent(child_, hwnd_);
  ::MoveWindow(child_, 0, 0, placed.w, placed.h, TRUE);
  ::SetPropW(child_, kPopupProp, this);
  child_proc_ = reinterpret_cast<WNDPROC>(::SetWindowLongPtrW(
      child_, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(&PopupWindow::ChildProc)));
  return true;
}

void PopupWindow::ApplyExStyleAndOwner(HWND win32_owner) {
  if (hwnd_ == nullptr) {
    return;
  }
  LONG_PTR ex = ::GetWindowLongPtrW(hwnd_, GWL_EXSTYLE);
  if (focusable_) {
    ex &= ~static_cast<LONG_PTR>(WS_EX_NOACTIVATE);
  } else {
    ex |= WS_EX_NOACTIVATE;
  }
  ::SetWindowLongPtrW(hwnd_, GWL_EXSTYLE, ex);
  ::SetWindowLongPtrW(hwnd_, GWLP_HWNDPARENT,
                      reinterpret_cast<LONG_PTR>(win32_owner));
}

void PopupWindow::ApplyMarginsAndPlace(const PopupPlaced& placed,
                                       bool show_window) {
  const double s = placed.scale;
  auto clamp_margin = [](double v) -> double {
    return !(v > 0.0) ? 0.0 : (v > 500.0 ? 500.0 : v);
  };
  pm_l_ = static_cast<int>(std::floor(clamp_margin(margins_.left) * s + 0.5));
  pm_t_ = static_cast<int>(std::floor(clamp_margin(margins_.top) * s + 0.5));
  pm_r_ = static_cast<int>(std::floor(clamp_margin(margins_.right) * s + 0.5));
  pm_b_ = static_cast<int>(std::floor(clamp_margin(margins_.bottom) * s + 0.5));

  const UINT dpi_before = GetWindowDpi(hwnd_);
  UINT flags = SWP_NOACTIVATE;
  if (show_window) {
    flags |= SWP_SHOWWINDOW;
  }
  placing_ = true;
  ::SetWindowPos(hwnd_, HWND_TOPMOST, placed.x, placed.y, placed.w, placed.h,
                 flags);
  if (GetWindowDpi(hwnd_) != dpi_before) {
    ::SetWindowPos(hwnd_, HWND_TOPMOST, placed.x, placed.y, placed.w, placed.h,
                   SWP_NOACTIVATE);
  }
  placing_ = false;
  if (child_ != nullptr) {
    ::MoveWindow(child_, 0, 0, placed.w, placed.h, TRUE);
  }
}

void PopupWindow::CloakForReveal() {
  if (hwnd_ == nullptr) {
    return;
  }
  cloaked_ = true;
  BOOL on = TRUE;
  ::DwmSetWindowAttribute(hwnd_, DWMWA_CLOAK, &on, sizeof(on));
  ::SetTimer(hwnd_, kUncloakTimer, kCloakCapMs, nullptr);
  cloak_cap_.Start(hwnd_, kCloakCapMs);
}

void PopupWindow::Uncloak() {
  cloak_cap_.Cancel();
  if (hwnd_ != nullptr) {
    ::KillTimer(hwnd_, kUncloakTimer);
    if (cloaked_) {
      BOOL off = FALSE;
      ::DwmSetWindowAttribute(hwnd_, DWMWA_CLOAK, &off, sizeof(off));
    }
  }
  cloaked_ = false;
}

bool PopupWindow::Open(FlutterDesktopEngineRef engine, const OpenParams& params,
                       PopupPlaced* out_placed) {
  if (engine == nullptr || params.coord_hwnd == nullptr ||
      !::IsWindow(params.coord_hwnd)) {
    return false;
  }
  owner_hwnd_ = params.owner_top_hwnd;
  owner_view_id_ = params.owner_view_id;
  parent_slot_ = params.parent_slot;
  anchor_left_ = params.anchor_left;
  anchor_top_ = params.anchor_top;
  anchor_right_ = params.anchor_right;
  anchor_bottom_ = params.anchor_bottom;
  width_ = params.width;
  height_ = params.height;
  margins_ = params.margins;
  prefer_above_ = params.prefer_above;
  is_submenu_ = params.is_submenu;
  focusable_ = params.focusable;

  const PopupPlaced placed = ComputePlacement(
      params.coord_hwnd, anchor_left_, anchor_top_, anchor_right_,
      anchor_bottom_, width_, height_, margins_, prefer_above_, is_submenu_);

  if (!EnsureCreated(engine, placed, params.win32_owner_hwnd)) {
    return false;
  }
  ApplyExStyleAndOwner(params.win32_owner_hwnd);
  revealed_ = false;
  active_ = true;
  CloakForReveal();
  ApplyMarginsAndPlace(placed, true);
  if (out_placed != nullptr) {
    *out_placed = placed;
  }
  return true;
}

bool PopupWindow::Resize(HWND coord_hwnd, double width, double height,
                         bool has_anchor, double anchor_left, double anchor_top,
                         double anchor_right, double anchor_bottom,
                         PopupPlaced* out_placed) {
  if (!active_ || hwnd_ == nullptr || coord_hwnd == nullptr ||
      !::IsWindow(coord_hwnd)) {
    return false;
  }
  width_ = width;
  height_ = height;
  if (has_anchor) {
    anchor_left_ = anchor_left;
    anchor_top_ = anchor_top;
    anchor_right_ = anchor_right;
    anchor_bottom_ = anchor_bottom;
  }
  const PopupPlaced placed = ComputePlacement(
      coord_hwnd, anchor_left_, anchor_top_, anchor_right_, anchor_bottom_,
      width_, height_, margins_, prefer_above_, is_submenu_);
  ApplyMarginsAndPlace(placed, false);
  if (out_placed != nullptr) {
    *out_placed = placed;
  }
  return true;
}

void PopupWindow::Reveal() {
  if (!active_ || hwnd_ == nullptr) {
    return;
  }
  if (focusable_) {
    ::ShowWindow(hwnd_, SW_SHOW);
    ::SetWindowPos(hwnd_, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE);
    ::SetForegroundWindow(hwnd_);
    if (child_ != nullptr) {
      ::SetFocus(child_);
    }
  } else {
    ::ShowWindow(hwnd_, SW_SHOWNOACTIVATE);
    ::SetWindowPos(hwnd_, HWND_TOPMOST, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
  }
  Uncloak();
  revealed_ = true;
}

void PopupWindow::Hide() {
  active_ = false;
  revealed_ = false;
  owner_hwnd_ = nullptr;
  if (hwnd_ != nullptr && ::IsWindow(hwnd_)) {
    ::ShowWindow(hwnd_, SW_HIDE);
    ::SetWindowLongPtrW(hwnd_, GWLP_HWNDPARENT, 0);
  }
  Uncloak();
}

void PopupWindow::ClearOwner() {
  owner_hwnd_ = nullptr;
  if (hwnd_ != nullptr && ::IsWindow(hwnd_)) {
    ::SetWindowLongPtrW(hwnd_, GWLP_HWNDPARENT, 0);
  }
}

void PopupWindow::DropView() {
  active_ = false;
  revealed_ = false;
  owner_hwnd_ = nullptr;
  Uncloak();
  if (child_ != nullptr && ::IsWindow(child_)) {
    if (child_proc_ != nullptr) {
      ::SetWindowLongPtrW(child_, GWLP_WNDPROC,
                          reinterpret_cast<LONG_PTR>(child_proc_));
    }
    ::RemovePropW(child_, kPopupProp);
  }
  child_proc_ = nullptr;
  child_ = nullptr;

  // Null controller_ before destroying so WM_PARENTNOTIFY during teardown
  // cannot re-enter the half-destroyed controller.
  FlutterDesktopViewControllerRef c = controller_;
  controller_ = nullptr;
  if (c != nullptr) {
    FlutterDesktopViewControllerDestroy(c);
  }
  view_id_ = 0;

  if (hwnd_ != nullptr) {
    HWND h = hwnd_;
    hwnd_ = nullptr;
    if (::IsWindow(h)) {
      ::SetWindowLongPtrW(h, GWLP_USERDATA, 0);
      ::DestroyWindow(h);
    }
  }
}

bool PopupWindow::OwnsHwnd(HWND h) const {
  if (h == nullptr || hwnd_ == nullptr) {
    return false;
  }
  return h == hwnd_ || h == child_ || ::IsChild(hwnd_, h) != FALSE;
}

LRESULT PopupWindow::HitTest(POINT screen_pt) const {
  RECT r = {};
  if (hwnd_ == nullptr || !::GetWindowRect(hwnd_, &r)) {
    return HTCLIENT;
  }
  const LONG x = screen_pt.x - r.left;
  const LONG y = screen_pt.y - r.top;
  const LONG w = r.right - r.left;
  const LONG h = r.bottom - r.top;
  if (x < pm_l_ || y < pm_t_ || x >= w - pm_r_ || y >= h - pm_b_) {
    return HTTRANSPARENT;
  }
  return HTCLIENT;
}

LRESULT PopupWindow::MessageHandler(HWND hwnd, UINT message, WPARAM wparam,
                                    LPARAM lparam) noexcept {
  switch (message) {
    case WM_NCCALCSIZE:
      if (wparam == TRUE) {
        return 0;
      }
      break;
    case WM_ERASEBKGND:
      return 1;
    case WM_MOUSEACTIVATE:
      return focusable_ ? MA_ACTIVATE : MA_NOACTIVATE;
    case WM_NCHITTEST: {
      POINT pt = {GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
      return HitTest(pt);
    }
    case WM_DPICHANGED: {
      if (controller_ != nullptr) {
        LRESULT result = 0;
        FlutterDesktopViewControllerHandleTopLevelWindowProc(
            controller_, hwnd, message, wparam, lparam, &result);
      }
      if (!placing_ && active_) {
        if (manager_ != nullptr) {
          manager_->DismissSlotFromNative(slot_, "dpiChanged");
        } else {
          Hide();
        }
      }
      return 0;
    }
    case WM_TIMER:
      if (wparam == kUncloakTimer) {
        Uncloak();
        revealed_ = active_;
        return 0;
      }
      break;
    case WM_ACTIVATE: {
      if (focusable_ && revealed_ && LOWORD(wparam) == WA_INACTIVE) {
        HWND other = reinterpret_cast<HWND>(lparam);
        if (manager_ != nullptr && !manager_->IsActivePopupHwnd(other)) {
          manager_->DismissSlotFromNative(slot_, "blur");
        }
      } else if (focusable_ && LOWORD(wparam) != WA_INACTIVE &&
                 child_ != nullptr) {
        ::SetFocus(child_);
      }
      return 0;
    }
    case WM_SIZE: {
      if (child_ != nullptr) {
        RECT rc = {};
        ::GetClientRect(hwnd, &rc);
        ::MoveWindow(child_, 0, 0, rc.right - rc.left, rc.bottom - rc.top,
                     TRUE);
      }
      return 0;
    }
    case WM_CLOSE: {
      if (manager_ != nullptr) {
        manager_->DismissSlotFromNative(slot_, "blur");
      } else {
        Hide();
      }
      return 0;
    }
    case WM_DESTROY: {
      Uncloak();
      hwnd_ = nullptr;
      DropView();
      return ::DefWindowProcW(hwnd, message, wparam, lparam);
    }
    case WM_NCDESTROY:
      cloak_cap_.Cancel();
      ::KillTimer(hwnd, kUncloakTimer);
      ::SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
      hwnd_ = nullptr;
      DropView();
      return ::DefWindowProcW(hwnd, message, wparam, lparam);
  }

  if (controller_ != nullptr) {
    LRESULT result = 0;
    if (FlutterDesktopViewControllerHandleTopLevelWindowProc(
            controller_, hwnd, message, wparam, lparam, &result)) {
      return result;
    }
  }
  return ::DefWindowProcW(hwnd, message, wparam, lparam);
}

// static
LRESULT CALLBACK PopupWindow::WndProc(HWND hwnd, UINT message, WPARAM wparam,
                                      LPARAM lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto* cs = reinterpret_cast<CREATESTRUCTW*>(lparam);
    ::SetWindowLongPtrW(hwnd, GWLP_USERDATA,
                        reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
    ::EnableNonClientDpiScaling(hwnd);
    auto* self = static_cast<PopupWindow*>(cs->lpCreateParams);
    if (self != nullptr) {
      self->hwnd_ = hwnd;
    }
  } else if (auto* self = reinterpret_cast<PopupWindow*>(
                 ::GetWindowLongPtrW(hwnd, GWLP_USERDATA))) {
    return self->MessageHandler(hwnd, message, wparam, lparam);
  }
  return ::DefWindowProcW(hwnd, message, wparam, lparam);
}

// static
LRESULT CALLBACK PopupWindow::ChildProc(HWND hwnd, UINT message, WPARAM wparam,
                                        LPARAM lparam) {
  auto* self = static_cast<PopupWindow*>(::GetPropW(hwnd, kPopupProp));
  if (self == nullptr) {
    return ::DefWindowProcW(hwnd, message, wparam, lparam);
  }
  if (message == WM_NCHITTEST) {
    POINT pt = {GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
    if (self->HitTest(pt) == HTTRANSPARENT) {
      return HTTRANSPARENT;
    }
  } else if (message == WM_MOUSEACTIVATE) {
    return self->focusable_ ? MA_ACTIVATE : MA_NOACTIVATE;
  }
  return ::CallWindowProcW(self->child_proc_, hwnd, message, wparam, lparam);
}

// --- PopupManager ---

PopupManager* PopupManager::instance_ = nullptr;

PopupManager::PopupManager(flutter::BinaryMessenger* messenger,
                           OwnerLookupFn lookup_owner)
    : lookup_owner_(std::move(lookup_owner)) {
  instance_ = this;
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "rehlsw/popup", &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const auto& call, auto result) { OnMethodCall(call, std::move(result)); });
}

PopupManager::~PopupManager() {
  if (instance_ == this) {
    instance_ = nullptr;
  }
  if (channel_) {
    channel_->SetMethodCallHandler(nullptr);
    channel_.reset();
  }
  // Destroy child slot (1) before parent slot (0).
  slots_[1].reset();
  slots_[0].reset();
}

void PopupManager::OnMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call, Result result) {
  const std::string& m = call.method_name();
  if (m == "openPopup") {
    HandleOpen(call.arguments(), std::move(result));
  } else if (m == "resizePopup") {
    HandleResize(call.arguments(), std::move(result));
  } else if (m == "revealPopup") {
    HandleReveal(call.arguments(), std::move(result));
  } else if (m == "hidePopup") {
    HandleHide(call.arguments(), std::move(result));
  } else {
    result->NotImplemented();
  }
}

void PopupManager::HandleOpen(const flutter::EncodableValue* args,
                              Result result) {
  if (NativePopupsDisabledByEnv() || Win32Window::offscreen ||
      !Frameless::SupportsTransparency() || !flutter_multiview::IsAvailable()) {
    result->Success();
    return;
  }
  const auto* map =
      args == nullptr ? nullptr : std::get_if<flutter::EncodableMap>(args);
  if (map == nullptr) {
    result->Success();
    return;
  }
  const int slot = static_cast<int>(MapInt(*map, "slot", -1));
  if (slot < 0 || slot > 1) {
    result->Success();
    return;
  }

  FlutterDesktopEngineRef engine = nullptr;
  if (HasKey(*map, "engine")) {
    engine = flutter_multiview::EngineForId(MapInt(*map, "engine", -1));
  }
  if (engine == nullptr) {
    engine = flutter_multiview::FindPrimaryEngine();
  }
  if (engine == nullptr) {
    result->Success();
    return;
  }

  const int64_t owner_view_id = MapInt(*map, "ownerViewId", 0);
  const int parent_slot = static_cast<int>(MapInt(*map, "parentSlot", -1));
  const OwnerHandles owner = lookup_owner_ ? lookup_owner_(owner_view_id)
                                           : OwnerHandles{};
  if (owner.top == nullptr || owner.child == nullptr ||
      !::IsWindow(owner.top) || !::IsWindow(owner.child)) {
    result->Success();
    return;
  }

  HWND coord_hwnd = owner.child;
  HWND win32_owner = owner.top;
  if (parent_slot == 0 && slot == 1 && slots_[0] &&
      slots_[0]->hwnd() != nullptr && slots_[0]->child_hwnd() != nullptr) {
    coord_hwnd = slots_[0]->child_hwnd();
    win32_owner = slots_[0]->hwnd();
  }

  if (slot == 0 && slots_[1] && slots_[1]->active()) {
    HideSlotInternal(1);
    EmitDismissed(1, "reposition");
  }

  if (!slots_[slot]) {
    slots_[slot] = std::make_unique<PopupWindow>(this, slot);
  }

  PopupWindow::OpenParams p;
  p.slot = slot;
  p.owner_view_id = owner_view_id;
  p.parent_slot = parent_slot;
  p.owner_top_hwnd = owner.top;
  p.win32_owner_hwnd = win32_owner;
  p.coord_hwnd = coord_hwnd;
  p.anchor_left = MapDouble(*map, "anchorLeft", 0.0);
  p.anchor_top = MapDouble(*map, "anchorTop", 0.0);
  p.anchor_right = MapDouble(*map, "anchorRight", p.anchor_left);
  p.anchor_bottom = MapDouble(*map, "anchorBottom", p.anchor_top);
  p.width = MapDouble(*map, "width", 100.0);
  p.height = MapDouble(*map, "height", 100.0);
  p.margins = PopupMargins{
      MapDouble(*map, "marginLeft", 0.0),
      MapDouble(*map, "marginTop", 0.0),
      MapDouble(*map, "marginRight", 0.0),
      MapDouble(*map, "marginBottom", 0.0),
  };
  p.prefer_above = MapBool(*map, "preferAbove", false);
  p.is_submenu = MapBool(*map, "isSubmenu", false);
  p.focusable = MapBool(*map, "focusable", false);

  PopupPlaced placed{};
  if (!slots_[slot]->Open(engine, p, &placed)) {
    result->Success();
    return;
  }

  result->Success(flutter::EncodableValue(flutter::EncodableMap{
      {flutter::EncodableValue("viewId"),
       flutter::EncodableValue(slots_[slot]->view_id())},
      {flutter::EncodableValue("maxHeight"),
       flutter::EncodableValue(placed.max_content_h)},
      {flutter::EncodableValue("flippedAbove"),
       flutter::EncodableValue(placed.flipped_above)},
      {flutter::EncodableValue("flippedLeft"),
       flutter::EncodableValue(placed.flipped_left)},
  }));
}

void PopupManager::HandleResize(const flutter::EncodableValue* args,
                                Result result) {
  const auto* map =
      args == nullptr ? nullptr : std::get_if<flutter::EncodableMap>(args);
  if (map == nullptr) {
    result->Success();
    return;
  }
  const int slot = static_cast<int>(MapInt(*map, "slot", -1));
  if (slot < 0 || slot > 1 || !slots_[slot] || !slots_[slot]->active()) {
    result->Success();
    return;
  }

  HWND coord_hwnd = nullptr;
  if (slots_[slot]->parent_slot() == 0 && slot == 1 && slots_[0] &&
      slots_[0]->child_hwnd() != nullptr) {
    coord_hwnd = slots_[0]->child_hwnd();
  } else if (lookup_owner_) {
    coord_hwnd = lookup_owner_(slots_[slot]->owner_view_id()).child;
  }
  if (coord_hwnd == nullptr || !::IsWindow(coord_hwnd)) {
    result->Success();
    return;
  }

  const double width = MapDouble(*map, "width", 100.0);
  const double height = MapDouble(*map, "height", 100.0);
  const bool has_anchor =
      HasKey(*map, "anchorLeft") || HasKey(*map, "anchorTop") ||
      HasKey(*map, "anchorRight") || HasKey(*map, "anchorBottom");
  const double al = MapDouble(*map, "anchorLeft", 0.0);
  const double at = MapDouble(*map, "anchorTop", 0.0);
  const double ar = MapDouble(*map, "anchorRight", al);
  const double ab = MapDouble(*map, "anchorBottom", at);

  PopupPlaced placed{};
  if (!slots_[slot]->Resize(coord_hwnd, width, height, has_anchor, al, at, ar,
                            ab, &placed)) {
    result->Success();
    return;
  }

  result->Success(flutter::EncodableValue(flutter::EncodableMap{
      {flutter::EncodableValue("maxHeight"),
       flutter::EncodableValue(placed.max_content_h)},
      {flutter::EncodableValue("flippedAbove"),
       flutter::EncodableValue(placed.flipped_above)},
      {flutter::EncodableValue("flippedLeft"),
       flutter::EncodableValue(placed.flipped_left)},
  }));
}

void PopupManager::HandleReveal(const flutter::EncodableValue* args,
                                Result result) {
  const auto* map =
      args == nullptr ? nullptr : std::get_if<flutter::EncodableMap>(args);
  if (map != nullptr) {
    const int slot = static_cast<int>(MapInt(*map, "slot", -1));
    if (slot >= 0 && slot <= 1 && slots_[slot]) {
      slots_[slot]->Reveal();
    }
  }
  result->Success();
}

void PopupManager::HandleHide(const flutter::EncodableValue* args,
                              Result result) {
  const auto* map =
      args == nullptr ? nullptr : std::get_if<flutter::EncodableMap>(args);
  if (map != nullptr) {
    const int slot = static_cast<int>(MapInt(*map, "slot", -1));
    if (slot < 0) {
      HideSlotInternal(1);
      HideSlotInternal(0);
    } else if (slot <= 1) {
      if (slot == 0 && slots_[1] && slots_[1]->active() &&
          slots_[1]->parent_slot() == 0) {
        HideSlotInternal(1);
      }
      HideSlotInternal(slot);
    }
  }
  result->Success();
}

void PopupManager::HideSlotInternal(int slot) {
  if (slot >= 0 && slot <= 1 && slots_[slot]) {
    slots_[slot]->Hide();
  }
}

bool PopupManager::HasActivePopup() const {
  return (slots_[0] && slots_[0]->active()) ||
         (slots_[1] && slots_[1]->active());
}

bool PopupManager::HasVisiblePopup() const {
  return (slots_[0] && slots_[0]->active() && slots_[0]->revealed()) ||
         (slots_[1] && slots_[1]->active() && slots_[1]->revealed());
}

bool PopupManager::IsActivePopupHwnd(HWND h) const {
  if (h == nullptr) {
    return false;
  }
  for (int i = 0; i < 2; ++i) {
    if (slots_[i] && slots_[i]->active() && slots_[i]->OwnsHwnd(h)) {
      return true;
    }
  }
  return false;
}

bool PopupManager::IsFocusablePopupHwnd(HWND h) const {
  if (h == nullptr) {
    return false;
  }
  for (int i = 0; i < 2; ++i) {
    if (slots_[i] && slots_[i]->active() && slots_[i]->focusable() &&
        slots_[i]->OwnsHwnd(h)) {
      return true;
    }
  }
  return false;
}

PopupWindow* PopupManager::FindVisiblePopupForHwnd(HWND h) const {
  if (h == nullptr) {
    return nullptr;
  }
  for (int i = 1; i >= 0; --i) {
    if (slots_[i] && slots_[i]->active() && slots_[i]->revealed() &&
        slots_[i]->OwnsHwnd(h)) {
      return slots_[i].get();
    }
  }
  return nullptr;
}

void PopupManager::DismissSlotFromNative(int slot, const char* reason) {
  if (slot < 0 || slot > 1 || !slots_[slot] || !slots_[slot]->active()) {
    return;
  }
  bool hid_both = false;
  if (slot == 0 && slots_[1] && slots_[1]->active() &&
      slots_[1]->parent_slot() == 0) {
    HideSlotInternal(1);
    hid_both = true;
  }
  HideSlotInternal(slot);
  EmitDismissed(hid_both ? -1 : slot, reason);
}

void PopupManager::DismissAll(const char* reason) {
  if (!HasActivePopup()) {
    return;
  }
  HideSlotInternal(1);
  HideSlotInternal(0);
  EmitDismissed(-1, reason);
}

void PopupManager::DismissForOwner(HWND owner_hwnd, const char* reason) {
  if (owner_hwnd == nullptr) {
    return;
  }
  bool hid0 = false;
  bool hid1 = false;
  if (slots_[1] && slots_[1]->active() &&
      slots_[1]->owner_hwnd() == owner_hwnd) {
    HideSlotInternal(1);
    hid1 = true;
  }
  if (slots_[0] && slots_[0]->active() &&
      slots_[0]->owner_hwnd() == owner_hwnd) {
    HideSlotInternal(0);
    hid0 = true;
  }
  if (hid0 && hid1) {
    EmitDismissed(-1, reason);
  } else if (hid0) {
    EmitDismissed(0, reason);
  } else if (hid1) {
    EmitDismissed(1, reason);
  }
}

void PopupManager::EmitDismissed(int slot, const char* reason) {
  if (!channel_) {
    return;
  }
  channel_->InvokeMethod(
      "dismissed",
      std::make_unique<flutter::EncodableValue>(flutter::EncodableMap{
          {flutter::EncodableValue("slot"),
           flutter::EncodableValue(static_cast<int32_t>(slot))},
          {flutter::EncodableValue("reason"),
           flutter::EncodableValue(std::string(reason))},
      }));
}

// static
void PopupManager::HandleOwnerMessage(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp,
                                      bool* handled, LRESULT* result) {
  if (instance_ != nullptr) {
    instance_->HandleOwnerMessageImpl(hwnd, msg, wp, lp, handled, result);
  }
}

// static
void PopupManager::NotifyOwnerDestroyed(HWND owner_hwnd) {
  if (instance_ != nullptr) {
    instance_->OwnerDestroyedImpl(owner_hwnd);
  }
}

void PopupManager::OwnerDestroyedImpl(HWND owner_hwnd) {
  if (owner_hwnd == nullptr) {
    return;
  }
  const LONG_PTR owner_ptr = reinterpret_cast<LONG_PTR>(owner_hwnd);
  bool hid[2] = {false, false};
  for (int i = 1; i >= 0; --i) {
    if (!slots_[i]) {
      continue;
    }
    HWND ph = slots_[i]->hwnd();
    const bool valid_hwnd = (ph != nullptr && ::IsWindow(ph));
    const bool win32_owned =
        valid_hwnd && (::GetWindowLongPtrW(ph, GWLP_HWNDPARENT) == owner_ptr);
    const bool logical_owned = (slots_[i]->owner_hwnd() == owner_hwnd);
    if (!logical_owned && !win32_owned) {
      continue;
    }
    if (slots_[i]->active()) {
      HideSlotInternal(i);
      hid[i] = true;
    } else {
      slots_[i]->ClearOwner();
    }
    if (valid_hwnd && ::IsWindow(ph)) {
      ::SetWindowLongPtrW(ph, GWLP_HWNDPARENT, 0);
    }
  }
  if (hid[0] && hid[1]) {
    EmitDismissed(-1, "ownerClosed");
  } else if (hid[0]) {
    EmitDismissed(0, "ownerClosed");
  } else if (hid[1]) {
    EmitDismissed(1, "ownerClosed");
  }
}

void PopupManager::HandleOwnerMessageImpl(HWND hwnd, UINT msg, WPARAM wp,
                                          LPARAM lp, bool* handled,
                                          LRESULT* result) {
  switch (msg) {
    case WM_NCACTIVATE: {
      if (wp == FALSE && IsFocusablePopupHwnd(reinterpret_cast<HWND>(lp))) {
        if (result != nullptr) {
          *result = ::DefWindowProcW(hwnd, msg, TRUE, -1);
        }
        if (handled != nullptr) {
          *handled = true;
        }
      }
      return;
    }
    case WM_ACTIVATEAPP: {
      if (wp == FALSE) {
        DismissAll("blur");
      }
      return;
    }
    case WM_ACTIVATE: {
      if (LOWORD(wp) == WA_INACTIVE) {
        HWND next = reinterpret_cast<HWND>(lp);
        if (!IsActivePopupHwnd(next)) {
          DismissForOwner(hwnd, "blur");
        }
      }
      return;
    }
    case WM_CANCELMODE:
    case WM_ENTERSIZEMOVE:
    case WM_MOVE:
    case WM_SIZE: {
      DismissForOwner(hwnd, "move");
      return;
    }
    case WM_SYSCOMMAND: {
      const WPARAM cmd = wp & 0xFFF0;
      if (cmd == SC_CLOSE) {
        DismissForOwner(hwnd, "ownerClosed");
      } else if (cmd == SC_MOVE || cmd == SC_SIZE || cmd == SC_MINIMIZE ||
                 cmd == SC_MAXIMIZE) {
        DismissAll("move");
      }
      return;
    }
    case WM_LBUTTONDOWN:
    case WM_RBUTTONDOWN:
    case WM_MBUTTONDOWN:
    case WM_NCLBUTTONDOWN:
    case WM_NCRBUTTONDOWN: {
      if (HasActivePopup()) {
        DismissAll("outside");
      }
      return;
    }
    case WM_MOUSEWHEEL:
    case WM_MOUSEHWHEEL: {
      if (HasVisiblePopup()) {
        POINT pt = {GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
        HWND target = ::WindowFromPoint(pt);
        if (PopupWindow* popup = FindVisiblePopupForHwnd(target)) {
          if (popup->child_hwnd() != nullptr) {
            ::SendMessageW(popup->child_hwnd(), msg, wp, lp);
            if (handled != nullptr) {
              *handled = true;
            }
            if (result != nullptr) {
              *result = 0;
            }
          }
        }
      }
      return;
    }
  }
}
