#include "flutter_window.h"

#include <algorithm>
#include <cmath>
#include <flutter/standard_method_codec.h>

#include <cstdio>
#include <optional>
#include <thread>

#include "flutter/generated_plugin_registrant.h"
#include "text_bound.h"
#include "utils.h"
#include "window_place.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  frameless_ = std::make_unique<Frameless>(
      GetHandle(), flutter_controller_->view()->GetNativeWindow(),
      flutter_controller_->engine()->messenger());
  popup_manager_ = std::make_unique<PopupManager>(
      flutter_controller_->engine()->messenger(),
      [this](int64_t owner_view_id) -> PopupManager::OwnerHandles {
        if (owner_view_id == 0 ||
            (flutter_controller_ &&
             owner_view_id == flutter_controller_->view_id())) {
          HWND child = (flutter_controller_ && flutter_controller_->view())
                           ? flutter_controller_->view()->GetNativeWindow()
                           : nullptr;
          return {GetHandle(), child};
        }
        for (const auto& kv : views_) {
          if (!kv.second->closed() && kv.second->GetHandle() != nullptr &&
              kv.second->view_id() == owner_view_id) {
            return {kv.second->GetHandle(), kv.second->child_hwnd()};
          }
        }
        return {nullptr, nullptr};
      });
  size_child = [this](int w, int h) { return frameless_ && frameless_->SizeChild(w, h); };
  frameless_->extra = [this](const std::string& m, const flutter::EncodableValue* args, Frameless::Result& result) {
    if (m == "openWindow") {
      return OpenWindow(args, result);
    }
    if (m == "startHidden") {
      if (Frameless::SupportsTransparency()) {
        start_hidden_ = true;
      }
      result->Success();
      return true;
    }
    if (m == "setTrayMenu") {
      // 13 S45c: the entries come from the app (translated); the runner only shows them
      if (tray_ && args != nullptr) {
        if (const auto* list = std::get_if<flutter::EncodableList>(args)) {
          std::vector<TrayIcon::Entry> entries;
          for (const auto& v : *list) {
            const auto* map = std::get_if<flutter::EncodableMap>(&v);
            if (map == nullptr || entries.size() >= 24) {
              continue;
            }
            auto str = [&](const char* k) -> std::string {
              auto it = map->find(flutter::EncodableValue(std::string(k)));
              return it != map->end() && std::holds_alternative<std::string>(it->second) ? std::get<std::string>(it->second) : std::string();
            };
            auto it = map->find(flutter::EncodableValue(std::string("checked")));
            const bool checked = it != map->end() && std::holds_alternative<bool>(it->second) && std::get<bool>(it->second);
            TrayIcon::Entry e;
            e.id = BoundUtf8(str("id"), 40);
            e.label = Utf8ToWide(BoundUtf8(str("label"), 160));
            e.checked = checked;
            entries.push_back(e);
          }
          tray_->SetMenu(entries);
          click_to_app_ = true;
        }
      }
      result->Success();
      return true;
    }
    if (m == "hideToTray") {
      // 13 S41a: the app closes its other windows only when this one went to the tray
      result->Success(flutter::EncodableValue(HideToTray()));
      return true;
    }
    if (m == "exitApp") {
      exiting_ = true;
      close_pending_ = false;
      if (tray_) {
        tray_->Remove();
      }
      if (GetHandle() != nullptr) {
        KillTimer(GetHandle(), kExitFallbackTimer);
        ShowWindow(GetHandle(), SW_HIDE);
        PostMessageW(GetHandle(), kDestroyWindowMsg, 0, 0);
      }
      result->Success();
      return true;
    }
    return false;
  };

  if (!Win32Window::offscreen) {
    tray_ = std::make_unique<TrayIcon>(GetHandle(), [this](const std::string& action) {
      if (action == "lost") {
        RestoreFromTray();
        return;
      }
      if (action == "toggle") {
        HWND h = GetHandle();
        if (h != nullptr && IsWindowVisible(h) && !IsIconic(h)) {
          HideToTray();
        } else if (click_to_app_ && frameless_) {
          frameless_->Notify("trayAction", flutter::EncodableValue(std::string("trayClick")));
        } else {
          RestoreFromTray();
        }
        return;
      }
      if (action == "open" && click_to_app_ && frameless_) {
        frameless_->Notify("trayAction", flutter::EncodableValue(std::string("trayClick")));
        return;
      }
      if (action == "open" || action == "servers" ||
          (!Frameless::SupportsTransparency() && (action == "games" || action == "settings"))) {
        RestoreFromTray();
      } else if (action == "exit") {
        if (tray_) {
          tray_->Remove();
        }
        if (!close_pending_ && !exiting_) {
          if (frameless_) {
            close_pending_ = true;
            frameless_->Notify("trayAction", flutter::EncodableValue(std::string("exit")));
            // Fallback if Dart does not respond within 3500 ms so Exit never hangs.
            SetTimer(GetHandle(), kExitFallbackTimer, kExitFallbackMs, nullptr);
          } else {
            BeginExit();
          }
        }
        return;
      }
      if (frameless_) {
        frameless_->Notify("trayAction", flutter::EncodableValue(action));
      }
    });
    tray_->Show();
  }

  if (Win32Window::offscreen && !Win32Window::offscreen_log.empty()) {
    SetTimer(GetHandle(), 0x5107, 1000, nullptr);  // the check-run log, once a second
  }

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    // 13 S45b: a start into the tray never shows the window, not even for one frame
    if (start_hidden_ && tray_ && tray_->active() && !Win32Window::offscreen) {
      return;
    }
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

namespace {

double Num(const flutter::EncodableMap& map, const char* key, double fallback) {
  auto it = map.find(flutter::EncodableValue(std::string(key)));
  if (it == map.end()) {
    return fallback;
  }
  if (const double* d = std::get_if<double>(&it->second)) {
    return *d;
  }
  if (const int32_t* i = std::get_if<int32_t>(&it->second)) {
    return *i;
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

}  // namespace

bool FlutterWindow::OpenWindow(const flutter::EncodableValue* args, Frameless::Result& result) {
  const auto* map = args == nullptr ? nullptr : std::get_if<flutter::EncodableMap>(args);
  if (map == nullptr) {
    result->Error("args", "openWindow needs a map");
    return true;
  }
  std::string kind = "window";
  auto k = map->find(flutter::EncodableValue(std::string("kind")));
  if (k != map->end() && std::holds_alternative<std::string>(k->second)) {
    kind = std::get<std::string>(k->second);
  }
  if (kind.size() > 32) {
    result->Error("args", "kind too long");
    return true;
  }
  // A closed window leaves nothing behind: kinds such as info:N or options:N are never opened again under one name.
  for (auto gone = views_.begin(); gone != views_.end();) {
    if (gone->second->closed() && gone->second->GetHandle() == nullptr) {
      gone = views_.erase(gone);
    } else {
      ++gone;
    }
  }
  auto open = views_.find(kind);
  if (open != views_.end() && !open->second->closed() && open->second->GetHandle() != nullptr) {
    HWND h = open->second->GetHandle();
    if (!Win32Window::offscreen) {
      if (IsIconic(h)) {
        ShowWindow(h, SW_RESTORE);
      }
      SetForegroundWindow(h);
    }
    result->Success(flutter::EncodableValue(open->second->view_id()));
    return true;
  }
  if (open != views_.end()) {
    views_.erase(open);
  }
  if (!Frameless::SupportsTransparency() && !Win32Window::offscreen) {
    result->Success();
    return true;
  }
  FlutterDesktopEngineRef engine = flutter_multiview::EngineForId(MapInt(*map, "engine", -1));
  if (engine == nullptr) {
    result->Error("engine", "no engine");
    return true;
  }
  // Visible size in logical px, plus the shadow margins (40, 28, 40, 56); x, y in physical virtual-screen px.
  double w = Num(*map, "width", 290), h = Num(*map, "height", 640);
  double x = Num(*map, "x", -100000), y = Num(*map, "y", -100000);
  const UINT main_dpi = GetWindowDpi(GetHandle());
  const double scale = main_dpi / 96.0;
  bool centre = false;
  auto ce = map->find(flutter::EncodableValue(std::string("centre")));
  if (ce != map->end() && std::holds_alternative<bool>(ce->second)) {
    centre = std::get<bool>(ce->second);
  }
  const bool transparent = Frameless::SupportsTransparency();
  const double ml = transparent ? 40 : 0;
  const double mt = transparent ? 28 : 0;
  const double mr = transparent ? 40 : 0;
  const double mb = transparent ? 56 : 0;
  RECT r;
  GetWindowRect(GetHandle(), &r);
  Placed placed;
  if (Win32Window::offscreen) {
    // Check runs stay off every monitor, beside the main window.
    placed = Placed{static_cast<double>(r.right) + std::floor(200.0 * scale + 0.5) + std::floor(ml * scale + 0.5),
                    static_cast<double>(r.top) + std::floor(mt * scale + 0.5), w, h, scale};
  } else {
    // Kept place on any monitor, else centred or beside the main window (window_place.h, 13 S50 to S53).
    HMONITOR main_mon = ::MonitorFromWindow(GetHandle(), MONITOR_DEFAULTTONEAREST);
    const PlaceRect main_work = GetMonitorWorkArea(main_mon);
    const std::vector<PlaceRect> works = GetAllMonitorWorkAreas();
    const Placed main_vis = VisibleFromOuter(r.left, r.top, r.right, r.bottom, ml, mt, mr, mb, scale);
    const PlaceRect main{main_vis.x, main_vis.y, main_vis.x + main_vis.w * scale, main_vis.y + main_vis.h * scale, scale};
    placed = PlaceWindow(x, y, w, h, centre, Num(*map, "dx", 0), Num(*map, "dy", 0), works, main_work, main);
  }
  const PhysicalRect outer = OuterWindowRect(placed, ml, mt, mr, mb);
  auto view = std::make_unique<ViewWindow>(engine, flutter_controller_->engine()->messenger());
  // Window title (taskbar): UTF-8 from the app (translated, 13 S45c), at most 160 bytes, control characters dropped.
  std::wstring title = L"Games";
  auto ti = map->find(flutter::EncodableValue(std::string("title")));
  if (ti != map->end() && std::holds_alternative<std::string>(ti->second)) {
    const std::string& t = std::get<std::string>(ti->second);
    if (!t.empty()) {
      std::wstring named = Utf8ToWide(BoundUtf8(t, 160));
      if (!named.empty()) {
        title = named;
      }
    }
  }
  if (!view->CreatePhysical(title, Win32Window::Point(outer.x, outer.y),
                            Win32Window::Size(static_cast<unsigned int>(outer.w),
                                              static_cast<unsigned int>(outer.h)))) {
    result->Error("create", "window not created");
    return true;
  }
  const int64_t id = view->view_id();
  // modalOwner (13 S52a): 0 = the main window, N = the window of view N; missing = not modal.
  const double modal = Num(*map, "modalOwner", -1);
  if (modal >= 0) {
    HWND owner = nullptr;
    if (modal == 0) {
      owner = GetHandle();
    } else {
      for (auto& v : views_) {
        if (!v.second->closed() && v.second->GetHandle() != nullptr && static_cast<double>(v.second->view_id()) == modal) {
          owner = v.second->GetHandle();
        }
      }
    }
    view->SetModalOwner(owner);
  }
  views_[kind] = std::move(view);
  result->Success(flutter::EncodableValue(id));
  return true;
}

void FlutterWindow::LogOffscreen() {
  FILE* f = nullptr;
  if (fopen_s(&f, Win32Window::offscreen_log.c_str(), "a") != 0 || f == nullptr) {
    return;
  }
  const int vx = GetSystemMetrics(SM_XVIRTUALSCREEN), vy = GetSystemMetrics(SM_YVIRTUALSCREEN);
  const int vw = GetSystemMetrics(SM_CXVIRTUALSCREEN), vh = GetSystemMetrics(SM_CYVIRTUALSCREEN);
  HWND fg = GetForegroundWindow();
  DWORD fg_pid = 0;
  GetWindowThreadProcessId(fg, &fg_pid);
  auto line = [&](const char* name, HWND h) {
    RECT r;
    GetWindowRect(h, &r);
    const bool outside = r.left >= vx + vw || r.right <= vx || r.top >= vy + vh || r.bottom <= vy;
    fprintf(f, "%s rect %ld,%ld,%ld,%ld virtual %d,%d,%d,%d outside=%d exstyle=0x%lx\n", name, r.left, r.top, r.right, r.bottom, vx, vy,
            vw, vh, outside ? 1 : 0, static_cast<unsigned long>(GetWindowLongPtr(h, GWL_EXSTYLE)));
  };
  line("main", GetHandle());
  for (auto& v : views_) {
    if (!v.second->closed() && v.second->GetHandle() != nullptr) {
      line(v.first.c_str(), v.second->GetHandle());
    }
  }
  fprintf(f, "foreground of this process=%d\n", fg_pid == GetCurrentProcessId() ? 1 : 0);
  fclose(f);
}

void FlutterWindow::RestoreFromTray() {
  HWND h = GetHandle();
  if (h == nullptr) {
    return;
  }
  const bool was_hidden_or_minimized = !IsWindowVisible(h) || IsIconic(h);
  if (was_hidden_or_minimized && frameless_) {
    frameless_->PrepareRestore();
  }
  if (was_hidden_or_minimized) {
    ShowWindow(h, IsIconic(h) ? SW_RESTORE : SW_SHOW);
  }
  BringWindowToTop(h);
  SetForegroundWindow(h);
}

bool FlutterWindow::HideToTray(bool user) {
  HWND h = GetHandle();
  if (h == nullptr || !tray_ || !tray_->active()) {
    return false;
  }
  if (!Frameless::SupportsTransparency()) {
    bool has_secondary = false;
    for (const auto& kv : views_) {
      if (kv.second && !kv.second->closed() &&
          kv.second->GetHandle() != nullptr &&
          IsWindow(kv.second->GetHandle())) {
        has_secondary = true;
        break;
      }
    }
    if (!has_secondary) {
      return false;
    }
  }
  if (popup_manager_) {
    popup_manager_->DismissForOwner(h, "ownerClosed");
  }
  ShowWindow(h, SW_HIDE);
  if (frameless_) {
    frameless_->Notify("trayAction", flutter::EncodableValue(std::string(user ? "closedToTray" : "hiddenToTray")));
  }
  return true;
}

void FlutterWindow::BeginExit() {
  exiting_ = true;
  close_pending_ = false;
  if (tray_) {
    tray_->Remove();
  }
  HWND h = GetHandle();
  if (h != nullptr) {
    KillTimer(h, kExitFallbackTimer);
    ShowWindow(h, SW_HIDE);
    DestroyWindow(h);
  }
}

void FlutterWindow::OnDestroy() {
  // Guard against Flutter/Dart IO thread-pool deadlocks during shutdown after long sessions: if normal teardown
  // does not finish within 2 seconds after the main window is destroyed, exit the process so instance.lock is freed.
  // Only arm when a controller actually exists (Win32Window::Create calls Destroy before creating the window).
  if (flutter_controller_) {
    std::thread([]() {
      ::Sleep(2000);
      ::ExitProcess(EXIT_SUCCESS);
    }).detach();
  }

  tray_ = nullptr;
  popup_manager_ = nullptr;
  ViewWindow::OwnerDestroyed(GetHandle());
  views_.clear();
  frameless_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (tray_) {
    if (auto r = tray_->Handle(hwnd, message, wparam, lparam)) {
      return *r;
    }
  }
  if (message == kDestroyWindowMsg) {
    BeginExit();
    return 0;
  }
  if (message == WM_CLOSE && exiting_) {
    DestroyWindow(hwnd);
    return 0;
  }
  if (message == WM_CLOSE && !Win32Window::offscreen && !exiting_) {
    if (close_pending_) {
      return 0;
    }
    if (tray_ && tray_->active() && HideToTray(true)) {
      return 0;
    }
    if (frameless_) {
      close_pending_ = true;
      if (tray_) {
        tray_->Remove();
      }
      frameless_->Notify("trayAction", flutter::EncodableValue(std::string("exit")));
      SetTimer(hwnd, kExitFallbackTimer, kExitFallbackMs, nullptr);
      return 0;
    }
    BeginExit();
    return 0;
  }
  if (message == WM_ENDSESSION && wparam != 0) {
    const bool already_requested = close_pending_ || exiting_;
    exiting_ = true;
    close_pending_ = false;
    KillTimer(hwnd, kExitFallbackTimer);
    if (!already_requested && frameless_) {
      frameless_->Notify("trayAction", flutter::EncodableValue(std::string("exit")));
    }
    if (tray_) {
      tray_->Remove();
    }
  }
  bool popup_handled = false;
  LRESULT popup_result = 0;
  PopupManager::HandleOwnerMessage(hwnd, message, wparam, lparam,
                                   &popup_handled, &popup_result);
  if (popup_handled) {
    return popup_result;
  }
  if (frameless_) {
    if (auto r = frameless_->Handle(hwnd, message, wparam, lparam)) {
      return *r;
    }
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_TIMER:
      if (wparam == 0x5107) {
        LogOffscreen();
        return 0;
      }
      if (wparam == kExitFallbackTimer) {
        KillTimer(hwnd, kExitFallbackTimer);
        BeginExit();
        return 0;
      }
      break;
    case WM_FONTCHANGE:
      if (flutter_controller_ && flutter_controller_->engine()) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
