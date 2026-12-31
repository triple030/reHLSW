#include "win32_window.h"

#include <dwmapi.h>
#include <flutter_windows.h>
#include <psapi.h>

#include <cmath>
#include <cstdio>
#include <cstdlib>

#include "frameless.h"
#include "resource.h"
#include "utils.h"

namespace {

/// Window attribute that enables dark mode window decorations.
///
/// Redefined in case the developer's machine has a Windows SDK older than
/// version 10.0.22000.0.
/// See: https://docs.microsoft.com/windows/win32/api/dwmapi/ne-dwmapi-dwmwindowattribute
#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

constexpr const wchar_t kWindowClassName[] = L"FLUTTER_RUNNER_WIN32_WINDOW";

/// Registry key for app theme preference.
///
/// A value of 0 indicates apps should use dark mode. A non-zero or missing
/// value indicates apps should use light mode.
constexpr const wchar_t kGetPreferredBrightnessRegKey[] =
  L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";
constexpr const wchar_t kGetPreferredBrightnessRegValue[] = L"AppsUseLightTheme";

// The number of Win32Window objects that currently exist.
static int g_active_window_count = 0;

// Scale helper to convert logical values to physical using passed in
// scale factor.
int Scale(int source, double scale_factor) {
  return static_cast<int>(std::floor(source * scale_factor + 0.5));
}

}  // namespace

// Manages the Win32Window's window class registration.
class WindowClassRegistrar {
 public:
  ~WindowClassRegistrar() = default;

  // Returns the singleton registrar instance.
  static WindowClassRegistrar* GetInstance() {
    if (!instance_) {
      instance_ = new WindowClassRegistrar();
    }
    return instance_;
  }

  // Returns the name of the window class, registering the class if it hasn't
  // previously been registered.
  const wchar_t* GetWindowClass();

  // Unregisters the window class. Should only be called if there are no
  // instances of the window.
  void UnregisterWindowClass();

 private:
  WindowClassRegistrar() = default;

  static WindowClassRegistrar* instance_;

  bool class_registered_ = false;
};

WindowClassRegistrar* WindowClassRegistrar::instance_ = nullptr;

const wchar_t* WindowClassRegistrar::GetWindowClass() {
  if (!class_registered_) {
    WNDCLASS window_class{};
    window_class.hCursor = LoadCursor(nullptr, IDC_ARROW);
    window_class.lpszClassName = kWindowClassName;
    window_class.style = CS_HREDRAW | CS_VREDRAW;
    window_class.cbClsExtra = 0;
    window_class.cbWndExtra = 0;
    window_class.hInstance = GetModuleHandle(nullptr);
    window_class.hIcon =
        LoadIcon(window_class.hInstance, MAKEINTRESOURCE(IDI_APP_ICON));
    window_class.hbrBackground = 0;
    window_class.lpszMenuName = nullptr;
    window_class.lpfnWndProc = Win32Window::WndProc;
    RegisterClass(&window_class);
    class_registered_ = true;
  }
  return kWindowClassName;
}

void WindowClassRegistrar::UnregisterWindowClass() {
  UnregisterClass(kWindowClassName, nullptr);
  class_registered_ = false;
}

Win32Window::Win32Window() {
  ++g_active_window_count;
}

Win32Window::~Win32Window() {
  --g_active_window_count;
  Destroy();
}

bool Win32Window::offscreen = false;
std::string Win32Window::offscreen_log;

void Win32Window::ResizeLog(const char* line) {
  static const std::string path = [] {
    char* v = nullptr;
    size_t n = 0;
    std::string p;
    if (_dupenv_s(&v, &n, "REHLSW_RESIZE_LOG") == 0 && v != nullptr) {
      p = v;
      free(v);
    }
    return p;
  }();
  if (path.empty()) {
    return;
  }
  FILE* f = nullptr;
  if (fopen_s(&f, path.c_str(), "a") != 0 || f == nullptr) {
    return;
  }
  PROCESS_MEMORY_COUNTERS_EX pm = {sizeof(pm)};
  GetProcessMemoryInfo(GetCurrentProcess(), reinterpret_cast<PROCESS_MEMORY_COUNTERS*>(&pm), sizeof(pm));
  fprintf(f, "%s\npeak private %zu MB now %zu MB\n", line, pm.PeakPagefileUsage >> 20, pm.PrivateUsage >> 20);
  fclose(f);
}

bool Win32Window::Create(const std::wstring& title,
                         const Point& origin,
                         const Size& size,
                         UINT origin_dpi) {
  const UINT base_dpi = origin_dpi > 0 ? origin_dpi : GetSystemDpi();
  const double origin_scale = base_dpi / 96.0;
  const int phys_x = Scale(origin.x, origin_scale);
  const int phys_y = Scale(origin.y, origin_scale);
  const POINT target_point = {static_cast<LONG>(phys_x),
                              static_cast<LONG>(phys_y)};
  HMONITOR monitor = MonitorFromPoint(target_point, MONITOR_DEFAULTTONEAREST);
  const UINT dpi = GetMonitorDpi(monitor);
  const double scale_factor = dpi / 96.0;
  return CreatePhysical(
      title, Point(phys_x, phys_y),
      Size(static_cast<unsigned int>(Scale(static_cast<int>(size.width), scale_factor)),
           static_cast<unsigned int>(Scale(static_cast<int>(size.height), scale_factor))));
}

bool Win32Window::CreatePhysical(const std::wstring& title,
                                 const Point& origin,
                                 const Size& size) {
  Destroy();

  const wchar_t* window_class =
      WindowClassRegistrar::GetInstance()->GetWindowClass();

  const RECT target_rect = {
      static_cast<LONG>(origin.x),
      static_cast<LONG>(origin.y),
      static_cast<LONG>(origin.x) + static_cast<LONG>(size.width),
      static_cast<LONG>(origin.y) + static_cast<LONG>(size.height),
  };
  HMONITOR monitor = MonitorFromRect(&target_rect, MONITOR_DEFAULTTONEAREST);
  const UINT dpi = GetMonitorDpi(monitor);

  HWND window = CreateWindowEx(
      offscreen ? (WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE) : 0, window_class, title.c_str(), WS_OVERLAPPEDWINDOW,
      origin.x, origin.y,
      static_cast<int>(size.width), static_cast<int>(size.height),
      nullptr, nullptr, GetModuleHandle(nullptr), this);

  if (!window) {
    return false;
  }

  // Big and small icons at the system sizes: taskbar and Alt+Tab take the exact 16 / 32 frames, never a scaled one.
  HINSTANCE instance = GetModuleHandle(nullptr);
  HANDLE icon_big = LoadImage(instance, MAKEINTRESOURCE(IDI_APP_ICON), IMAGE_ICON,
                         GetMetricsForDpi(SM_CXICON, dpi), GetMetricsForDpi(SM_CYICON, dpi),
                         LR_DEFAULTCOLOR | LR_SHARED);
  HANDLE icon_small = LoadImage(instance, MAKEINTRESOURCE(IDI_APP_ICON), IMAGE_ICON,
                           GetMetricsForDpi(SM_CXSMICON, dpi), GetMetricsForDpi(SM_CYSMICON, dpi),
                           LR_DEFAULTCOLOR | LR_SHARED);
  if (icon_big) {
    SendMessage(window, WM_SETICON, ICON_BIG, reinterpret_cast<LPARAM>(icon_big));
  }
  if (icon_small) {
    SendMessage(window, WM_SETICON, ICON_SMALL, reinterpret_cast<LPARAM>(icon_small));
  }

  UpdateTheme(window);

  return OnCreate();
}

bool Win32Window::Show() {
  return ShowWindow(window_handle_, offscreen ? SW_SHOWNOACTIVATE : SW_SHOWNORMAL);
}

// static
LRESULT CALLBACK Win32Window::WndProc(HWND const window,
                                      UINT const message,
                                      WPARAM const wparam,
                                      LPARAM const lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto window_struct = reinterpret_cast<CREATESTRUCT*>(lparam);
    SetWindowLongPtr(window, GWLP_USERDATA,
                     reinterpret_cast<LONG_PTR>(window_struct->lpCreateParams));

    auto that = static_cast<Win32Window*>(window_struct->lpCreateParams);
    ::EnableNonClientDpiScaling(window);
    that->window_handle_ = window;
  } else if (message == WM_GETMINMAXINFO && GetThisFromHandle(window) == nullptr) {
    // Sent before WM_NCCREATE: a check run window is created at its full size, never cut to the screen.
    LRESULT r = DefWindowProc(window, message, wparam, lparam);
    Frameless::OpenMaxTrack(reinterpret_cast<MINMAXINFO*>(lparam));
    return r;
  } else if (Win32Window* that = GetThisFromHandle(window)) {
    return that->MessageHandler(window, message, wparam, lparam);
  }

  return DefWindowProc(window, message, wparam, lparam);
}

LRESULT
Win32Window::MessageHandler(HWND hwnd,
                            UINT const message,
                            WPARAM const wparam,
                            LPARAM const lparam) noexcept {
  if (auto r = Frameless::HandleEarly(hwnd, message, wparam, lparam)) {
    return *r;
  }
  switch (message) {
    case WM_DESTROY:
      if (!destroying_) {
        destroying_ = true;
        OnDestroy();
        window_handle_ = nullptr;
        destroying_ = false;
      }
      if (g_active_window_count == 0) {
        WindowClassRegistrar::GetInstance()->UnregisterWindowClass();
      }
      if (quit_on_close_) {
        PostQuitMessage(0);
      }
      return 0;

    case WM_NCDESTROY:
      SetWindowLongPtr(hwnd, GWLP_USERDATA, 0);
      return DefWindowProc(hwnd, message, wparam, lparam);

    case WM_DPICHANGED: {
      auto newRectSize = reinterpret_cast<RECT*>(lparam);
      if (newRectSize != nullptr) {
        LONG newWidth = newRectSize->right - newRectSize->left;
        LONG newHeight = newRectSize->bottom - newRectSize->top;

        SetWindowPos(hwnd, nullptr, newRectSize->left, newRectSize->top, newWidth,
                     newHeight, SWP_NOZORDER | SWP_NOACTIVATE);
      }

      return 0;
    }
    case WM_SIZE: {
      RECT rect = GetClientArea();
      if (child_content_ != nullptr) {
        LARGE_INTEGER t0, t1, f;
        QueryPerformanceCounter(&t0);
        if (!(size_child && size_child(rect.right - rect.left, rect.bottom - rect.top))) {
          // Size and position the child window.
          MoveWindow(child_content_, rect.left, rect.top, rect.right - rect.left,
                     rect.bottom - rect.top, TRUE);
        }
        QueryPerformanceCounter(&t1);
        QueryPerformanceFrequency(&f);
        RECT cr;
        GetClientRect(child_content_, &cr);
        char line[160];
        snprintf(line, sizeof(line), "size %lld %ld %ld %ld %ld %lld", t1.QuadPart * 1000 / f.QuadPart, rect.right - rect.left,
                 rect.bottom - rect.top, cr.right, cr.bottom, (t1.QuadPart - t0.QuadPart) * 1000000 / f.QuadPart);
        ResizeLog(line);
      }
      return 0;
    }

    case WM_ACTIVATE:
      if (LOWORD(wparam) != WA_INACTIVE && child_content_ != nullptr && !offscreen) {
        SetFocus(child_content_);
      }
      return 0;

    case WM_DWMCOLORIZATIONCOLORCHANGED:
      UpdateTheme(hwnd);
      return 0;
  }

  return DefWindowProc(hwnd, message, wparam, lparam);
}

void Win32Window::Destroy() {
  if (!destroying_) {
    destroying_ = true;
    OnDestroy();
    if (window_handle_) {
      HWND handle = window_handle_;
      window_handle_ = nullptr;
      DestroyWindow(handle);
    }
    destroying_ = false;
  }
  if (g_active_window_count == 0) {
    WindowClassRegistrar::GetInstance()->UnregisterWindowClass();
  }
}

Win32Window* Win32Window::GetThisFromHandle(HWND const window) noexcept {
  return reinterpret_cast<Win32Window*>(
      GetWindowLongPtr(window, GWLP_USERDATA));
}

void Win32Window::SetChildContent(HWND content) {
  child_content_ = content;
  SetParent(content, window_handle_);
  RECT frame = GetClientArea();

  MoveWindow(content, frame.left, frame.top, frame.right - frame.left,
             frame.bottom - frame.top, true);

  if (!offscreen) {
    SetFocus(child_content_);
  }
}

RECT Win32Window::GetClientArea() {
  RECT frame;
  GetClientRect(window_handle_, &frame);
  return frame;
}

HWND Win32Window::GetHandle() {
  return window_handle_;
}

void Win32Window::SetQuitOnClose(bool quit_on_close) {
  quit_on_close_ = quit_on_close;
}

bool Win32Window::OnCreate() {
  // No-op; provided for subclasses.
  return true;
}

void Win32Window::OnDestroy() {
  // No-op; provided for subclasses.
}

void Win32Window::UpdateTheme(HWND const window) {
  DWORD light_mode;
  DWORD light_mode_size = sizeof(light_mode);
  LSTATUS result = RegGetValue(HKEY_CURRENT_USER, kGetPreferredBrightnessRegKey,
                               kGetPreferredBrightnessRegValue,
                               RRF_RT_REG_DWORD, nullptr, &light_mode,
                               &light_mode_size);

  if (result == ERROR_SUCCESS) {
    BOOL enable_dark_mode = light_mode == 0;
    DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE,
                          &enable_dark_mode, sizeof(enable_dark_mode));
  }
}
