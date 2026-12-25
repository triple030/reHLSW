#include "view_window.h"

#include <cstdio>
#include <string>
#include <type_traits>

#include "modal_tracker.h"
#include "popup_window.h"

namespace flutter_multiview {
namespace {
// Private Flutter Windows engine multi-view ABI (verified against Flutter 3.50.1).
// FlutterDesktopEngineForId and FlutterDesktopEngineCreateViewController are internal
// exports not declared in flutter_windows.h, and ViewControllerProperties carries no
// struct-size field. Re-verify the exact struct layout and symbol signatures in Flutter's
// engine/src/flutter/shell/platform/windows/public/flutter_windows_internal.h whenever
// upgrading the pinned Flutter SDK version.
struct ViewControllerProperties {
  int width;
  int height;
};
static_assert(std::is_standard_layout_v<ViewControllerProperties>,
              "ViewControllerProperties must remain standard layout for C ABI calls");
static_assert(sizeof(ViewControllerProperties) == sizeof(int) * 2,
              "ViewControllerProperties ABI size mismatch (expected 2 ints)");

using EngineForIdFn = FlutterDesktopEngineRef (*)(int64_t);
using CreateViewControllerFn = FlutterDesktopViewControllerRef (*)(
    FlutterDesktopEngineRef, const ViewControllerProperties*);

struct MultiviewApi {
  EngineForIdFn engine_for_id = nullptr;
  CreateViewControllerFn create_view_controller = nullptr;
  bool verified = false;
};

const MultiviewApi& ResolveApi() {
  static const MultiviewApi api = []() -> MultiviewApi {
    MultiviewApi out;
    HMODULE mod = GetModuleHandleW(L"flutter_windows.dll");
    if (mod == nullptr) {
      OutputDebugStringA(
          "reHLSW: flutter_windows.dll not loaded; multi-view ABI unavailable\n");
      std::fprintf(
          stderr,
          "reHLSW: flutter_windows.dll not loaded; multi-view ABI unavailable\n");
      return out;
    }
    auto engine_fn = reinterpret_cast<EngineForIdFn>(
        GetProcAddress(mod, "FlutterDesktopEngineForId"));
    auto create_fn = reinterpret_cast<CreateViewControllerFn>(
        GetProcAddress(mod, "FlutterDesktopEngineCreateViewController"));
    // Require both private symbols and public multi-view getter to exist together so a
    // partial or renamed ABI on a future Flutter upgrade fails loudly instead of calling
    // mismatched exports.
    bool has_view_id =
        GetProcAddress(mod, "FlutterDesktopViewControllerGetViewId") != nullptr;
    if (!engine_fn || !create_fn || !has_view_id) {
      const char* msg =
          "reHLSW: flutter_windows.dll multi-view ABI guard failed "
          "(missing FlutterDesktopEngineForId / "
          "FlutterDesktopEngineCreateViewController / "
          "FlutterDesktopViewControllerGetViewId); disabling multi-view\n";
      OutputDebugStringA(msg);
      std::fprintf(stderr, "%s", msg);
      return out;
    }
    out.engine_for_id = engine_fn;
    out.create_view_controller = create_fn;
    out.verified = true;
    return out;
  }();
  return api;
}
}  // namespace

bool IsAvailable() {
  return ResolveApi().verified;
}

FlutterDesktopEngineRef EngineForId(int64_t engine_id) {
  const auto& api = ResolveApi();
  if (!api.verified || engine_id < 0) {
    return nullptr;
  }
  return api.engine_for_id(engine_id);
}

FlutterDesktopEngineRef FindPrimaryEngine() {
  const auto& api = ResolveApi();
  if (!api.verified) {
    return nullptr;
  }
  for (int64_t id : {int64_t{1}, int64_t{0}, int64_t{2}, int64_t{3}, int64_t{4}}) {
    if (FlutterDesktopEngineRef engine = api.engine_for_id(id)) {
      return engine;
    }
  }
  return nullptr;
}

FlutterDesktopViewControllerRef CreateViewController(
    FlutterDesktopEngineRef engine, int width, int height) {
  const auto& api = ResolveApi();
  if (!api.verified || engine == nullptr || width < 0 || height < 0) {
    return nullptr;
  }
  ViewControllerProperties props = {width, height};
  return api.create_view_controller(engine, &props);
}
}  // namespace flutter_multiview

namespace {
// Open modal dialogs per owner window (13 S52a): the owner comes back when its last dialog closes.
ModalTracker<HWND>& ModalState() {
  static ModalTracker<HWND> tracker;
  return tracker;
}

bool IsOwnWindow(HWND hwnd) {
  if (hwnd == nullptr || !IsWindow(hwnd)) {
    return false;
  }
  DWORD pid = 0;
  GetWindowThreadProcessId(hwnd, &pid);
  return pid == GetCurrentProcessId();
}

void ReenableOwner(HWND o) {
  if (IsOwnWindow(o)) {
    EnableWindow(o, TRUE);
    if (!Win32Window::offscreen) {
      SetForegroundWindow(o);
    }
  }
}
}  // namespace

ViewWindow::ViewWindow(FlutterDesktopEngineRef engine, flutter::BinaryMessenger* messenger)
    : engine_(engine), messenger_(messenger) {}

ViewWindow::~ViewWindow() {
  HWND self = modal_self_ != nullptr ? modal_self_ : GetHandle();
  ReleaseOwner();
  OwnerDestroyed(self);
  DropView();
}

bool ViewWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }
  // Win32Window::Create runs Destroy (and so OnDestroy) first: open again.
  closed_ = false;
  modal_self_ = GetHandle();
  RECT frame = GetClientArea();
  controller_ = flutter_multiview::CreateViewController(
      engine_, frame.right - frame.left, frame.bottom - frame.top);
  if (controller_ == nullptr) {
    return false;
  }
  view_id_ = FlutterDesktopViewControllerGetViewId(controller_);
  HWND child = FlutterDesktopViewGetHWND(FlutterDesktopViewControllerGetView(controller_));
  child_hwnd_ = child;
  SetChildContent(child);
  frameless_ = std::make_unique<Frameless>(GetHandle(), child, messenger_, "rehlsw/window/" + std::to_string(view_id_));
  size_child = [this](int w, int h) { return frameless_ && frameless_->SizeChild(w, h); };
  // 13 S52c: unseen until the app has drawn its content (uncloak), 1.5 s at most
  frameless_->CloakUntilReady(1500);
  Show();
  return true;
}

void ViewWindow::SetModalOwner(HWND owner) {
  HWND self = GetHandle();
  if (!IsOwnWindow(self) || !IsOwnWindow(owner) || owner == self) {
    return;
  }
  HWND prev = nullptr;
  if (!ModalState().Attach(self, owner, &prev)) {
    return;
  }
  modal_self_ = self;
  if (prev != nullptr) {
    ReenableOwner(prev);
  }
  SetWindowLongPtr(self, GWLP_HWNDPARENT, reinterpret_cast<LONG_PTR>(owner));
  EnableWindow(owner, FALSE);
}

void ViewWindow::ReleaseOwner() {
  HWND self = modal_self_ != nullptr ? modal_self_ : GetHandle();
  modal_self_ = nullptr;
  if (self == nullptr) {
    return;
  }
  auto res = ModalState().Release(self);
  if (res.reenable != nullptr) {
    ReenableOwner(res.reenable);
  }
}

void ViewWindow::OwnerDestroyed(HWND owner) {
  if (owner == nullptr) {
    return;
  }
  auto detached = ModalState().OwnerDestroyed(owner);
  for (HWND child : detached) {
    if (IsOwnWindow(child)) {
      SetWindowLongPtr(child, GWLP_HWNDPARENT, 0);
    }
  }
}

void ViewWindow::OnDestroy() {
  HWND self = modal_self_ != nullptr ? modal_self_ : GetHandle();
  PopupManager::NotifyOwnerDestroyed(self);
  ReleaseOwner();
  OwnerDestroyed(self);
  DropView();
  closed_ = true;
  Win32Window::OnDestroy();
}

void ViewWindow::DropView() {
  frameless_ = nullptr;
  child_hwnd_ = nullptr;
  // Cleared before the destroy call: destroying the view sends this window messages (WM_PARENTNOTIFY as the view's
  // HWND goes), and MessageHandler must not pass them to the half destroyed controller (access violation in
  // flutter_windows.dll, 0xc000041d).
  FlutterDesktopViewControllerRef c = controller_;
  controller_ = nullptr;
  if (c != nullptr) {
    // The engine removes the view; Dart sees it gone.
    FlutterDesktopViewControllerDestroy(c);
  }
}

LRESULT ViewWindow::MessageHandler(HWND hwnd, UINT const message, WPARAM const wparam, LPARAM const lparam) noexcept {
  bool popup_handled = false;
  LRESULT popup_result = 0;
  PopupManager::HandleOwnerMessage(hwnd, message, wparam, lparam, &popup_handled, &popup_result);
  if (popup_handled) {
    return popup_result;
  }
  if (message == WM_CLOSE) {
    // 13 S52m: a dialog window closed by the system asks its dialog first (its Escape)
    if (frameless_ && frameless_->CloseToApp()) {
      return 0;
    }
    // The owner comes back first (activation goes to it, not to another program); then the Flutter view, while its
    // top-level window still stands; then the window.
    PopupManager::NotifyOwnerDestroyed(hwnd);
    ReleaseOwner();
    DropView();
    DestroyWindow(hwnd);
    return 0;
  }
  if (frameless_) {
    if (auto r = frameless_->Handle(hwnd, message, wparam, lparam)) {
      return *r;
    }
  }
  if (controller_ != nullptr) {
    LRESULT result = 0;
    if (FlutterDesktopViewControllerHandleTopLevelWindowProc(controller_, hwnd, message, wparam, lparam, &result)) {
      return result;
    }
  }
  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
