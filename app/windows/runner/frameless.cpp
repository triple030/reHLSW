#include "frameless.h"
#include "drop_files.h"
#include "frame_bounds.h"
#include "popup_window.h"
#include "text_bound.h"
#include "utils.h"

#include "view_steps.h"
#include "win32_window.h"
#include "window_place.h"
#include "window_snap.h"

#include <dwmapi.h>
#include <shellapi.h>
#include <flutter/standard_method_codec.h>
#include <windowsx.h>

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <map>
#include <string>
#include <vector>

namespace {

constexpr wchar_t kFramelessProp[] = L"rehlsw.frameless";

// Every open window of this process (13 S53f); all live on the one UI thread.
std::vector<const Frameless*>& OpenWindows() {
  static std::vector<const Frameless*> open;
  return open;
}

// Undocumented user32 accent API (Windows 10): per-pixel transparent window.
struct AccentPolicy {
  int state;
  int flags;
  DWORD gradient;
  int animation;
};
struct CompositionData {
  int attribute;
  PVOID data;
  SIZE_T size;
};
using SetCompositionFn = BOOL(WINAPI*)(HWND, CompositionData*);

// REHLSW_FRAME bits: 1 extend DWM frame, 2 transparent accent, 4 no DWM frame.
int FrameMode() {
  char* v = nullptr;
  size_t n = 0;
  int mode = 2;
  if (_dupenv_s(&v, &n, "REHLSW_FRAME") == 0 && v != nullptr) {
    mode = std::atoi(v);
    free(v);
  }
  return mode;
}

bool HasWindowCompositionAttribute() {
  static const bool has_attr = []() -> bool {
    HMODULE user32 = ::GetModuleHandleW(L"user32.dll");
    return user32 != nullptr &&
           ::GetProcAddress(user32, "SetWindowCompositionAttribute") != nullptr;
  }();
  return has_attr;
}

bool HasDirectComposition() {
  static const bool has_dcomp = []() -> bool {
    HMODULE dcomp = ::LoadLibraryExW(L"dcomp.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (dcomp == nullptr) {
      return false;
    }
    const bool ok = ::GetProcAddress(dcomp, "DCompositionCreateDevice") != nullptr;
    ::FreeLibrary(dcomp);
    return ok;
  }();
  return has_dcomp;
}

void ApplyTransparentAccentImpl(HWND hwnd) {
  HMODULE user32 = GetModuleHandle(L"user32.dll");
  auto set = reinterpret_cast<SetCompositionFn>(
      GetProcAddress(user32, "SetWindowCompositionAttribute"));
  if (set != nullptr) {
    AccentPolicy accent = {2 /* transparent gradient */, 2, 0x00000000, 0};
    CompositionData data = {19 /* accent policy */, &accent, sizeof(accent)};
    set(hwnd, &data);
  }
}

void MakeTransparent(HWND hwnd, bool composited) {
  const int mode = FrameMode();
  if (mode & 4) {
    DWMNCRENDERINGPOLICY policy = DWMNCRP_DISABLED;
    DwmSetWindowAttribute(hwnd, DWMWA_NCRENDERING_POLICY, &policy, sizeof(policy));
  }
  if (mode & 1) {
    MARGINS margins = {-1, -1, -1, -1};
    DwmExtendFrameIntoClientArea(hwnd, &margins);
  }
  if ((mode & 2) && composited) {
    ApplyTransparentAccentImpl(hwnd);
  }
}

flutter::EncodableValue SizeValue(LONG w, LONG h) {
  return flutter::EncodableValue(flutter::EncodableMap{
      {flutter::EncodableValue("width"), flutter::EncodableValue(static_cast<int32_t>(w))},
      {flutter::EncodableValue("height"), flutter::EncodableValue(static_cast<int32_t>(h))},
  });
}

bool TryArg(const flutter::EncodableMap& map, const char* key, double* out) {
  auto it = map.find(flutter::EncodableValue(std::string(key)));
  if (it == map.end()) {
    return false;
  }
  if (const double* d = std::get_if<double>(&it->second)) {
    *out = *d;
    return true;
  }
  if (const int32_t* i = std::get_if<int32_t>(&it->second)) {
    *out = static_cast<double>(*i);
    return true;
  }
  if (const int64_t* l = std::get_if<int64_t>(&it->second)) {
    *out = static_cast<double>(*l);
    return true;
  }
  return false;
}

double Arg(const flutter::EncodableMap& map, const char* key, double fallback) {
  double v = fallback;
  return TryArg(map, key, &v) ? v : fallback;
}

}  // namespace

Frameless::Frameless(HWND window, HWND child,
                     flutter::BinaryMessenger* messenger,
                     const std::string& channel)
    : window_(window), child_(child) {
  OpenWindows().push_back(this);
  SetProp(window_, kFramelessProp, this);
  SetProp(child_, kFramelessProp, this);
  child_proc_ = reinterpret_cast<WNDPROC>(SetWindowLongPtr(
      child_, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(ChildProc)));
  MakeTransparent(window_, composited_);
  maximized_ = IsZoomed(window_) != 0;

  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, channel,
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    const std::string& m = call.method_name();
    if (m == "setFrame") {
      if (const auto* map = std::get_if<flutter::EncodableMap>(call.arguments())) {
        req_left_ = SanitizeFrameMargin(Arg(*map, "left", req_left_), req_left_);
        req_top_ = SanitizeFrameMargin(Arg(*map, "top", req_top_), req_top_);
        req_right_ = SanitizeFrameMargin(Arg(*map, "right", req_right_), req_right_);
        req_bottom_ = SanitizeFrameMargin(Arg(*map, "bottom", req_bottom_), req_bottom_);
        if (composited_) {
          left_ = req_left_;
          top_ = req_top_;
          right_ = req_right_;
          bottom_ = req_bottom_;
        } else {
          left_ = top_ = right_ = bottom_ = 0;
        }
        grip_ = SanitizeFrameGrip(Arg(*map, "grip", grip_), grip_);
        double raw_min_w = 0.0;
        double raw_min_h = 0.0;
        const bool has_min_w = TryArg(*map, "minWidth", &raw_min_w);
        const bool has_min_h = TryArg(*map, "minHeight", &raw_min_h);
        ApplyFrameMinSize(has_min_w, raw_min_w, has_min_h, raw_min_h, min_w_, min_h_);
        const auto lw = map->find(flutter::EncodableValue(std::string("lockWidth")));
        if (lw != map->end() && std::holds_alternative<bool>(lw->second)) {
          lock_w_ = std::get<bool>(lw->second);
        } else {
          lock_w_ = Arg(*map, "lockWidth", lock_w_ ? 1 : 0) > 0;
        }
        SetFixed(grip_ <= 0);
      }
      NotifyMaximized();
      result->Success(flutter::EncodableValue(composited_));
    } else if (m == "setSize") {
      // visible size in logical px, plus the shadow margins; the top left stays unless centred or given (x, y: 13 S51)
      if (const auto* map = std::get_if<flutter::EncodableMap>(call.arguments())) {
        double w = Arg(*map, "width", 0), h = Arg(*map, "height", 0);
        if (w >= 100 && h >= 100 && w <= 10000 && h <= 10000) {
          bool centre = false;
          const auto ce = map->find(flutter::EncodableValue(std::string("centre")));
          if (ce != map->end() && std::holds_alternative<bool>(ce->second)) {
            centre = std::get<bool>(ce->second);
          }
          const double ax = Arg(*map, "x", -100000), ay = Arg(*map, "y", -100000);
          if (!Win32Window::offscreen) {
            HMONITOR mon = ::MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST);
            const PlaceRect own = GetMonitorWorkArea(mon);
            // Keep within the work area: centred, at the given place, or clamped in place.
            Placed p{};
            if (centre || ax > -99999) {
              const std::vector<PlaceRect> works = GetAllMonitorWorkAreas();
              p = PlaceMain(ax > -99999 ? ax : -100000, ay, w, h, works, own);
            } else {
              RECT r;
              GetWindowRect(window_, &r);
              const RECT vis = VisibleOf(r);
              const double s = own.SafeScale();
              const double max_w = (own.right - own.left) / s;
              const double max_h = (own.bottom - own.top) / s;
              double cw = w;
              double ch = h;
              if (max_w >= 200 && cw > max_w) cw = max_w;
              if (max_h >= 200 && ch > max_h) ch = max_h;
              const double pw = cw * s;
              const double ph = ch * s;
              double px = static_cast<double>(vis.left);
              double py = static_cast<double>(vis.top);
              if (px + pw > own.right) px = own.right - pw;
              if (px < own.left) px = own.left;
              if (py + ph > own.bottom) py = own.bottom - ph;
              if (py < own.top) py = own.top;
              p = Placed{px, py, cw, ch, s};
            }
            const PhysicalRect outer = OuterWindowRect(p, left_, top_, right_, bottom_);
            const UINT dpi_before = GetWindowDpi(window_);
            SetWindowPos(window_, nullptr, outer.x, outer.y, outer.w, outer.h, SWP_NOZORDER | SWP_NOACTIVATE);
            // Moving onto a monitor with a different DPI fires WM_DPICHANGED, whose suggested rect scales the
            // already-scaled size again; re-apply our target rect once the window is at its new DPI.
            if (GetWindowDpi(window_) != dpi_before) {
              SetWindowPos(window_, nullptr, outer.x, outer.y, outer.w, outer.h, SWP_NOZORDER | SWP_NOACTIVATE);
            }
          } else {
            const double s = Scale();
            const RECT m_px = Margins();
            const int cx = static_cast<int>(std::floor(w * s + 0.5)) + m_px.left + m_px.right;
            const int cy = static_cast<int>(std::floor(h * s + 0.5)) + m_px.top + m_px.bottom;
            SetWindowPos(window_, nullptr, 0, 0, cx, cy, SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
          }
        }
      }
      result->Success();
    } else if (m == "startDrag") {
      ReleaseCapture();
      SendMessage(window_, WM_SYSCOMMAND, SC_MOVE | HTCAPTION, 0);
      result->Success();
    } else if (m == "minimize") {
      ShowWindow(window_, SW_MINIMIZE);
      result->Success();
    } else if (m == "toggleMaximize") {
      ShowWindow(window_, IsZoomed(window_) ? SW_RESTORE : SW_MAXIMIZE);
      result->Success();
    } else if (m == "close") {
      // the app's own close: never asked back (13 S52m)
      app_close_ = true;
      PostMessage(window_, WM_CLOSE, 0, 0);
      result->Success();
    } else if (m == "setTitle") {
      // 13 S45c: the taskbar name in the language in use (UTF-8, cut to 160 bytes, control characters left out)
      const auto* t = std::get_if<std::string>(call.arguments());
      if (t != nullptr && !t->empty()) {
        std::wstring w = Utf8ToWide(BoundUtf8(*t, 160));
        w.erase(std::remove_if(w.begin(), w.end(), [](wchar_t c) { return c < 0x20; }), w.end());
        if (!w.empty()) {
          SetWindowTextW(window_, w.c_str());
        }
      }
      result->Success();
    } else if (m == "askClose") {
      const auto* on = std::get_if<bool>(call.arguments());
      ask_close_ = on != nullptr && *on;
      result->Success();
    } else if (m == "setSmooth") {
      if (const auto* b = call.arguments() ? std::get_if<bool>(call.arguments()) : nullptr) {
        smooth_ = *b;
        if (!smooth_ && cloaked_ && !ready_cloak_) {
          Cloak(false);
        }
      }
      result->Success();
    } else if (m == "liveSize") {
      // the app lays out at the client size from now on: answer it at once
      live_ = true;
      RECT r;
      GetClientRect(window_, &r);
      result->Success(SizeValue(r.right, r.bottom));
    } else if (m == "uncloak") {
      Cloak(false);
      result->Success();
    } else if (m == "acceptFiles") {
      // 08 G50: this window takes dropped files while the app listens
      const auto* on = std::get_if<bool>(call.arguments());
      const BOOL take = on != nullptr && *on ? TRUE : FALSE;
      DragAcceptFiles(window_, take);
      DragAcceptFiles(child_, take);
      result->Success();
    } else if (m == "handle") {
      // the owner of a file dialog this window opens (13 S52i)
      result->Success(flutter::EncodableValue(static_cast<int64_t>(reinterpret_cast<intptr_t>(window_))));
    } else if (m == "activate") {
      if ((GetWindowLongPtr(window_, GWL_EXSTYLE) & WS_EX_NOACTIVATE) != 0) {
        result->Success();  // check runs never take the focus
        return;
      }
      if (IsIconic(window_) || !IsWindowVisible(window_)) {
        PrepareRestore();
      }
      ShowWindow(window_, IsIconic(window_) ? SW_RESTORE : SW_SHOW);
      BringWindowToTop(window_);
      SetForegroundWindow(window_);
      result->Success();
    } else if (!(extra && extra(m, call.arguments(), result))) {
      result->NotImplemented();
    }
  });
  // Recompute the client area without the system frame.
  SetWindowPos(window_, nullptr, 0, 0, 0, 0,
               SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER |
                   SWP_NOACTIVATE);
}

Frameless::~Frameless() {
  auto& open = OpenWindows();
  open.erase(std::remove(open.begin(), open.end(), this), open.end());
  cap_.Cancel();
  KillTimer(window_, kSettleTimer);
  if (cloaked_) {
    Cloak(false);
  }
  // The messenger outlives this window: a later call on its channel must not reach a deleted handler.
  if (channel_) {
    channel_->SetMethodCallHandler(nullptr);
  }
  if (child_proc_ != nullptr && IsWindow(child_)) {
    SetWindowLongPtr(child_, GWLP_WNDPROC,
                     reinterpret_cast<LONG_PTR>(child_proc_));
  }
  RemoveProp(child_, kFramelessProp);
  RemoveProp(window_, kFramelessProp);
}

bool Frameless::SizeChild(int width, int height) {
  if (!live_ || width <= 0 || height <= 0) {
    return false;
  }
  // a drag: inside the system's size loop, or sizes in quick turns (programmatic steps); else one exact step
  const ULONGLONG now = GetTickCount64();
  const bool drag = sizing_ || now - last_size_ < kSettleMs;
  last_size_ = now;
  RECT have = {};
  GetClientRect(child_, &have);
  int cw = width, ch = height;
  if (drag) {
    cw = ViewStep(have.right, width, kViewStep);
    ch = ViewStep(have.bottom, height, kViewStep);
    SetTimer(window_, kSettleTimer, kSettleMs, nullptr);
  }
  Notify("clientSize", SizeValue(width, height));
  if (cw != have.right || ch != have.bottom) {
    // a new surface: the engine waits for its first frame
    MoveWindow(child_, 0, 0, cw, ch, TRUE);
  }
  return true;
}

void Frameless::Settle() {
  KillTimer(window_, kSettleTimer);
  RECT c = {}, have = {};
  GetClientRect(window_, &c);
  GetClientRect(child_, &have);
  if (!live_ || c.right <= 0 || c.bottom <= 0 || (c.right == have.right && c.bottom == have.bottom)) {
    return;
  }
  // at rest the view is the client area again: same surface and pixels as before the drag
  Notify("clientSize", SizeValue(c.right, c.bottom));
  MoveWindow(child_, 0, 0, c.right, c.bottom, TRUE);
}

double Frameless::Scale() const {
  return GetWindowDpi(window_) / 96.0;
}

bool Frameless::SupportsTransparency() {
  BOOL enabled = FALSE;
  if (FAILED(::DwmIsCompositionEnabled(&enabled)) || !enabled) {
    return false;
  }
  if (!HasWindowCompositionAttribute()) {
    return false;
  }
  return HasDirectComposition();
}

void Frameless::ApplyTransparentAccent(HWND hwnd) {
  if (hwnd != nullptr && SupportsTransparency()) {
    ApplyTransparentAccentImpl(hwnd);
  }
}

void Frameless::NotifyMaximized() {
  maximized_ = IsZoomed(window_) != 0;
  if (channel_) {
    channel_->InvokeMethod("maximized", std::make_unique<flutter::EncodableValue>(maximized_));
  }
}

bool Frameless::CloseToApp() {
  if (!ask_close_ || app_close_ || channel_ == nullptr) {
    return false;
  }
  Notify("closeAsked", flutter::EncodableValue(true));
  return true;
}

void Frameless::SetFixed(bool on) {
  if (on == fixed_ && lock_w_ == styled_lock_) {
    return;
  }
  fixed_ = on;
  styled_lock_ = lock_w_;
  // no size frame and no maximize box: no size drag, no Win+Up, no snap to the top or half the screen
  LONG_PTR style = GetWindowLongPtr(window_, GWL_STYLE);
  style = on ? (style & ~static_cast<LONG_PTR>(WS_THICKFRAME | WS_MAXIMIZEBOX)) : (style | WS_THICKFRAME | WS_MAXIMIZEBOX);
  if (lock_w_ && !on) {
    style &= ~static_cast<LONG_PTR>(WS_MAXIMIZEBOX);
  }
  SetWindowLongPtr(window_, GWL_STYLE, style);
  SetWindowPos(window_, nullptr, 0, 0, 0, 0, SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
}

void Frameless::Notify(const std::string& method, const flutter::EncodableValue& arg) {
  if (channel_) {
    channel_->InvokeMethod(method, std::make_unique<flutter::EncodableValue>(arg));
  }
}

void Frameless::CloakUntilReady(UINT ms) {
  cloaked_ = true;
  ready_cloak_ = true;
  BOOL v = TRUE;
  DwmSetWindowAttribute(window_, DWMWA_CLOAK, &v, sizeof(v));
  // the WM_TIMER keeps the state here; the cap shows the window also while this thread is blocked (13 S52h)
  SetTimer(window_, kUncloakTimer, ms, nullptr);
  cap_.Start(window_, ms);
}

void Frameless::Cloak(bool on) {
  if (!on) {
    ready_cloak_ = false;
    cap_.Cancel();
  }
  if (cloaked_ == on) {
    return;
  }
  cloaked_ = on;
  BOOL v = on ? TRUE : FALSE;
  DwmSetWindowAttribute(window_, DWMWA_CLOAK, &v, sizeof(v));
  if (on) {
    SetTimer(window_, kUncloakTimer, 120, nullptr);
  } else {
    KillTimer(window_, kUncloakTimer);
  }
}

void Frameless::PrepareRestore() {
  if (smooth_) {
    Cloak(true);
  }
}

LRESULT Frameless::HitTest(POINT pt) const {
  if (IsZoomed(window_)) {
    return HTCLIENT;
  }
  RECT r;
  GetWindowRect(window_, &r);
  const double s = Scale();
  const RECT m = Margins();
  // Visible window inside the shadow margins.
  const LONG vl = r.left + m.left;
  const LONG vt = r.top + m.top;
  const LONG vr = r.right - m.right;
  const LONG vb = r.bottom - m.bottom;
  const LONG g = static_cast<LONG>(std::floor(grip_ * s + 0.5));
  const LONG corner = 2 * g;
  if (pt.x < vl - g || pt.x >= vr + g || pt.y < vt - g || pt.y >= vb + g) {
    return HTNOWHERE;  // shadow
  }
  // 08 GD5a: a window sized in height only has no side edges
  const bool l = !lock_w_ && pt.x < vl + g;
  const bool rr = !lock_w_ && pt.x >= vr - g;
  const bool t = pt.y < vt + g;
  const bool b = pt.y >= vb - g;
  const bool lc = !lock_w_ && pt.x < vl + corner;
  const bool rc = !lock_w_ && pt.x >= vr - corner;
  const bool tc = pt.y < vt + corner;
  const bool bc = pt.y >= vb - corner;
  if ((t && lc) || (l && tc)) return HTTOPLEFT;
  if ((t && rc) || (rr && tc)) return HTTOPRIGHT;
  if ((b && lc) || (l && bc)) return HTBOTTOMLEFT;
  if ((b && rc) || (rr && bc)) return HTBOTTOMRIGHT;
  if (l) return HTLEFT;
  if (rr) return HTRIGHT;
  if (t) return HTTOP;
  if (b) return HTBOTTOM;
  return HTCLIENT;
}

SIZE Frameless::MinTrack() const {
  const double s = Scale();
  // never more than the work area of the window's monitor (13 S53b)
  double mw = min_w_, mh = min_h_;
  if (!Win32Window::offscreen) {
    HMONITOR mon = ::MonitorFromWindow(window_, MONITOR_DEFAULTTONEAREST);
    if (mon != nullptr) {
      FitMinimum(mw, mh, GetMonitorWorkArea(mon));
    }
  }
  const RECT m = Margins();
  return {static_cast<LONG>(std::floor(mw * s + 0.5)) + m.left + m.right,
          static_cast<LONG>(std::floor(mh * s + 0.5)) + m.top + m.bottom};
}

RECT Frameless::Margins() const {
  // the same rounding as HitTest and OuterWindowRect: the visible edge a user sees and grabs
  const double s = Scale();
  return {static_cast<LONG>(std::floor(left_ * s + 0.5)), static_cast<LONG>(std::floor(top_ * s + 0.5)),
          static_cast<LONG>(std::floor(right_ * s + 0.5)), static_cast<LONG>(std::floor(bottom_ * s + 0.5))};
}

RECT Frameless::VisibleOf(const RECT& window) const {
  const RECT m = Margins();
  return {window.left + m.left, window.top + m.top, window.right - m.right, window.bottom - m.bottom};
}

bool Frameless::Shown() const {
  if (cloaked_ || !IsWindowVisible(window_) || IsIconic(window_) || IsZoomed(window_)) {
    return false;
  }
  // cloaked by the system too: on another virtual desktop
  DWORD cloaked = 0;
  return FAILED(DwmGetWindowAttribute(window_, DWMWA_CLOAKED, &cloaked, sizeof(cloaked))) || !cloaked;
}

void Frameless::Snap(RECT* rect, bool move, int edges) {
  if (!move && lock_w_) {
    edges &= ~(kSnapLeft | kSnapRight);
  }
  if (rect == nullptr || !sizing_ || Win32Window::offscreen || (!move && edges == 0) || IsZoomed(window_) ||
      IsIconic(window_)) {
    return;
  }
  // a move by keyboard (no mouse button held) never sticks
  const int button = GetSystemMetrics(SM_SWAPBUTTON) ? VK_RBUTTON : VK_LBUTTON;
  POINT now;
  if (!(GetAsyncKeyState(button) & 0x8000) || !GetCursorPos(&now)) {
    return;
  }
  const int dpi_now = static_cast<int>(GetWindowDpi(window_));
  if (!drag_) {
    // A drag that started while maximized (Aero Snap restore) begins from the first restored rect.
    if (!move) {
      return;
    }
    drag_start_ = DragStart{SnapRect{rect->left, rect->top, rect->right, rect->bottom}, now.x, now.y, dpi_now};
    drag_ = true;
    return;
  }
  // onto a monitor of another DPI the system has moved and sized the window: the start is taken again from it
  RECT actual;
  if (GetWindowRect(window_, &actual) &&
      RebaseDrag(drag_start_, dpi_now, SnapRect{actual.left, actual.top, actual.right, actual.bottom}, now.x, now.y)) {
    *rect = actual;
    return;
  }
  // A move whose size changed (e.g. restored from maximized): take the new rect as start and keep the OS rect.
  if (move && RebaseDrag(drag_start_, dpi_now, SnapRect{rect->left, rect->top, rect->right, rect->bottom}, now.x, now.y,
                         true)) {
    return;
  }
  // the rect from the drag start and the pointer's way, never the stuck rect of the last step: it comes off again
  const RECT margins = Margins();
  const SIZE min = MinTrack();
  const SnapRect raw = DragRect(drag_start_.rect, now.x - drag_start_.px, now.y - drag_start_.py, move ? 0 : edges, min.cx, min.cy);
  *rect = {raw.left, raw.top, raw.right, raw.bottom};
  const RECT v = VisibleOf(*rect);
  const SnapRect self{v.left, v.top, v.right, v.bottom};
  // only the own windows: never the screen edges or other programs
  const SnapRect work{0, 0, 0, 0};
  std::vector<SnapRect> others;
  for (const Frameless* o : OpenWindows()) {
    RECT r;
    if (o == this || !o->Shown() || !GetWindowRect(o->window_, &r)) {
      continue;
    }
    const RECT ov = o->VisibleOf(r);
    others.push_back({ov.left, ov.top, ov.right, ov.bottom});
  }
  const int dist = static_cast<int>(kSnapPx * Scale() + 0.5);
  if (move) {
    const SnapRect m = SnapMove(self, work, others, dist);
    OffsetRect(rect, m.left - self.left, m.top - self.top);
    return;
  }
  const SnapRect n = SnapSize(self, edges, work, others, dist, min.cx - margins.left - margins.right,
                              min.cy - margins.top - margins.bottom);
  *rect = {n.left - margins.left, n.top - margins.top, n.right + margins.right, n.bottom + margins.bottom};
}

void Frameless::OpenMaxTrack(MINMAXINFO* info) {
  // Check runs (offscreen) may be larger than the work area; real windows keep the system limit.
  if (Win32Window::offscreen) {
    info->ptMaxTrackSize.x = 16000;
    info->ptMaxTrackSize.y = 16000;
  }
}

std::optional<LRESULT> Frameless::HandleEarly(HWND hwnd, UINT message,
                                              WPARAM wparam, LPARAM lparam) {
  if (message == WM_NCCALCSIZE && wparam == TRUE) {
    // Client area = whole window; when maximized keep it on the monitor.
    if (IsZoomed(hwnd)) {
      auto* p = reinterpret_cast<NCCALCSIZE_PARAMS*>(lparam);
      const UINT dpi = GetWindowDpi(hwnd);
      const int fx = GetMetricsForDpi(SM_CXFRAME, dpi) +
                     GetMetricsForDpi(SM_CXPADDEDBORDER, dpi);
      const int fy = GetMetricsForDpi(SM_CYFRAME, dpi) +
                     GetMetricsForDpi(SM_CXPADDEDBORDER, dpi);
      p->rgrc[0].left += fx;
      p->rgrc[0].right -= fx;
      p->rgrc[0].top += fy;
      p->rgrc[0].bottom -= fy;
    }
    return 0;
  }
  if (message == WM_GETMINMAXINFO && Win32Window::offscreen) {
    // Before the Frameless exists (window creation): the check run size is never cut to the screen.
    OpenMaxTrack(reinterpret_cast<MINMAXINFO*>(lparam));
    return 0;
  }
  if (message == WM_NCACTIVATE) {
    // No system frame to repaint.
    return DefWindowProc(hwnd, message, wparam, -1);
  }
  return std::nullopt;
}

std::optional<LRESULT> Frameless::Handle(HWND hwnd, UINT message,
                                         WPARAM wparam, LPARAM lparam) {
  switch (message) {
    case WM_NCHITTEST: {
      POINT pt = {GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
      return HitTest(pt);
    }
    case WM_DROPFILES: {
      Dropped(reinterpret_cast<HDROP>(wparam));
      return 0;
    }
    case WM_GETMINMAXINFO: {
      // Smallest window (the app's setFrame: Servers 1000 x 600, Games 240 x 300) plus the shadow margins.
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      const SIZE min = MinTrack();
      info->ptMinTrackSize.x = min.cx;
      info->ptMinTrackSize.y = min.cy;
      OpenMaxTrack(info);
      if (lock_w_) {
        info->ptMaxTrackSize.x = min.cx;
      }
      return 0;
    }
    case WM_MOVING: {
      // the system's move loop proposes each rect from the drag start, so a stuck rect never adds up
      Snap(reinterpret_cast<RECT*>(lparam), true, 0);
      return std::nullopt;
    }
    case WM_SIZING: {
      Snap(reinterpret_cast<RECT*>(lparam), false, SizingEdges(static_cast<int>(wparam)));
      return std::nullopt;
    }
    case WM_ENTERSIZEMOVE: {
      sizing_ = true;
      // 13 S53f: every step of the drag is the start rect plus the pointer's way (maximized waits for restore)
      POINT at = {};
      RECT rect = {};
      drag_ = !IsZoomed(window_) && GetCursorPos(&at) && GetWindowRect(window_, &rect);
      if (drag_) {
        drag_start_ = DragStart{SnapRect{rect.left, rect.top, rect.right, rect.bottom}, at.x, at.y,
                                static_cast<int>(GetWindowDpi(window_))};
      }
      return std::nullopt;
    }
    case WM_EXITSIZEMOVE: {
      sizing_ = false;
      drag_ = false;
      Settle();
      // The visible top left (physical virtual-screen px) and visible size (logical px at current DPI),
      // for windows that remember their place and size.
      if (!IsZoomed(window_) && channel_) {
        RECT r;
        GetWindowRect(window_, &r);
        const Placed vis = VisibleFromOuter(r.left, r.top, r.right, r.bottom, left_, top_, right_, bottom_, Scale());
        channel_->InvokeMethod("moved", std::make_unique<flutter::EncodableValue>(flutter::EncodableMap{
                                            {flutter::EncodableValue("x"), flutter::EncodableValue(vis.x)},
                                            {flutter::EncodableValue("y"), flutter::EncodableValue(vis.y)},
                                            {flutter::EncodableValue("width"), flutter::EncodableValue(vis.w)},
                                            {flutter::EncodableValue("height"), flutter::EncodableValue(vis.h)},
                                        }));
      }
      return std::nullopt;
    }
    case WM_SYSCOMMAND: {
      const WPARAM cmd = wparam & 0xFFF0;
      if (cmd == SC_RESTORE && minimized_) {
        PrepareRestore();
      }
      // 13 S52n: a window of a fixed size is neither sized nor maximized by the system (keys, system menu)
      if ((fixed_ && cmd == SC_SIZE) || ((fixed_ || lock_w_) && cmd == SC_MAXIMIZE)) {
        return 0;
      }
      return std::nullopt;
    }
    case WM_TIMER: {
      if (wparam == kUncloakTimer) {
        Cloak(false);
        return 0;
      }
      if (wparam == kSettleTimer) {
        // a drag stood still: the exact size (in the system's size loop only once it ends)
        if (sizing_) {
          KillTimer(window_, kSettleTimer);
        } else {
          Settle();
        }
        return 0;
      }
      return std::nullopt;
    }
    case WM_SHOWWINDOW: {
      if (wparam == FALSE) {
        hidden_ = true;
      } else if (hidden_) {
        PrepareRestore();
        hidden_ = false;
        minimized_ = false;
        Notify("shown", flutter::EncodableValue(true));
      }
      return std::nullopt;
    }
    case WM_SIZE: {
      if (wparam == SIZE_MINIMIZED) {
        minimized_ = true;
        return std::nullopt;
      }
      if (minimized_) {
        PrepareRestore();
        minimized_ = false;
        hidden_ = false;
        Notify("shown", flutter::EncodableValue(true));
      }
      const bool max = wparam == SIZE_MAXIMIZED;
      if (max != maximized_) {
        NotifyMaximized();
      }
      return std::nullopt;
    }
    case WM_DWMCOMPOSITIONCHANGED: {
      const bool next = SupportsTransparency();
      if (next != composited_) {
        composited_ = next;
        if (composited_) {
          left_ = req_left_;
          top_ = req_top_;
          right_ = req_right_;
          bottom_ = req_bottom_;
          MakeTransparent(window_, composited_);
        } else {
          left_ = top_ = right_ = bottom_ = 0;
        }
        Notify("composited", flutter::EncodableValue(composited_));
      }
      return std::nullopt;
    }
  }
  return HandleEarly(hwnd, message, wparam, lparam);
}

// 08 G50, 16 X91c: the dropped paths (bounded, files only, UTF-8) to the app as "dropFiles"; the drop is always freed.
void Frameless::Dropped(HDROP drop) {
  std::vector<DropItem> items;
  const UINT count = DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
  for (UINT i = 0; i < count && i < 64 && items.size() < kMaxDropFiles; i++) {
    const UINT len = DragQueryFileW(drop, i, nullptr, 0);
    if (len == 0 || len > kMaxDropPath) {
      continue;
    }
    std::wstring path(len + 1, L'\0');
    if (DragQueryFileW(drop, i, path.data(), len + 1) != len) {
      continue;
    }
    path.resize(len);
    DropItem it;
    it.path = path;
    const DWORD a = GetFileAttributesW(path.c_str());
    it.missing = a == INVALID_FILE_ATTRIBUTES;
    it.directory = !it.missing && (a & FILE_ATTRIBUTE_DIRECTORY) != 0;
    it.reparse = !it.missing && (a & FILE_ATTRIBUTE_REPARSE_POINT) != 0;
    items.push_back(it);
  }
  DragFinish(drop);
  flutter::EncodableList out;
  for (const auto& p : DropPaths(items)) {
    out.push_back(flutter::EncodableValue(p));
  }
  if (!out.empty()) {
    Notify("dropFiles", flutter::EncodableValue(out));
  }
}

LRESULT CALLBACK Frameless::ChildProc(HWND hwnd, UINT message, WPARAM wparam,
                                      LPARAM lparam) {
  auto* self = static_cast<Frameless*>(GetProp(hwnd, kFramelessProp));
  if (self == nullptr) {
    return DefWindowProc(hwnd, message, wparam, lparam);
  }
  if (message == WM_DROPFILES) {
    self->Dropped(reinterpret_cast<HDROP>(wparam));
    return 0;
  }
  if (message == WM_NCHITTEST) {
    POINT pt = {GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
    // Edge band and shadow belong to the top-level window (resize cursors).
    if (self->HitTest(pt) != HTCLIENT) {
      return HTTRANSPARENT;
    }
  }
  if (message == WM_LBUTTONDOWN || message == WM_RBUTTONDOWN ||
      message == WM_MBUTTONDOWN || message == WM_MOUSEWHEEL ||
      message == WM_MOUSEHWHEEL) {
    bool popup_handled = false;
    LRESULT popup_result = 0;
    PopupManager::HandleOwnerMessage(self->window_, message, wparam, lparam,
                                     &popup_handled, &popup_result);
    if (popup_handled) {
      return popup_result;
    }
  }
  return CallWindowProc(self->child_proc_, hwnd, message, wparam, lparam);
}
