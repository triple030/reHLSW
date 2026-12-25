#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <dbghelp.h>

#include <algorithm>
#include <cctype>
#include <cstdio>
#include <string>
#include <utility>
#include <vector>

#include "flutter_window.h"
#include "frameless.h"
#include "utils.h"
#include "window_place.h"

namespace {

void PruneOldDumps(const std::wstring& dir, size_t keep_existing) {
  std::wstring pattern = dir + L"\\rehlsw-*.dmp";
  WIN32_FIND_DATAW fd;
  HANDLE h = FindFirstFileW(pattern.c_str(), &fd);
  if (h == INVALID_HANDLE_VALUE) {
    return;
  }
  std::vector<std::pair<ULONGLONG, std::wstring>> files;
  do {
    if ((fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) == 0) {
      ULARGE_INTEGER ts;
      ts.LowPart = fd.ftLastWriteTime.dwLowDateTime;
      ts.HighPart = fd.ftLastWriteTime.dwHighDateTime;
      files.emplace_back(ts.QuadPart, dir + L"\\" + fd.cFileName);
    }
  } while (FindNextFileW(h, &fd));
  FindClose(h);
  if (files.size() <= keep_existing) {
    return;
  }
  std::sort(files.begin(), files.end(), [](const auto& a, const auto& b) { return a.first < b.first; });
  const size_t drop = files.size() - keep_existing;
  for (size_t i = 0; i < drop; i++) {
    DeleteFileW(files[i].second.c_str());
  }
}

// A native crash writes a minidump into REHLSW_CRASHDIR, %APPDATA%\reHLSW\crash, or <exe>\crash (rehlsw-PID.dmp).
LONG WINAPI WriteCrashDump(EXCEPTION_POINTERS* info) {
  static volatile LONG once = 0;
  if (InterlockedExchange(&once, 1) != 0) {
    return EXCEPTION_CONTINUE_SEARCH;
  }
  wchar_t dir[MAX_PATH] = {0};
  DWORD n = GetEnvironmentVariableW(L"REHLSW_CRASHDIR", dir, MAX_PATH);
  if (n == 0 || n >= MAX_PATH) {
    n = GetEnvironmentVariableW(L"APPDATA", dir, MAX_PATH);
    if (n > 0 && n + 14 < MAX_PATH) {
      wcscat_s(dir, L"\\reHLSW");
      CreateDirectoryW(dir, nullptr);
      wcscat_s(dir, L"\\crash");
    } else {
      n = GetModuleFileNameW(nullptr, dir, MAX_PATH);
      if (n == 0 || n >= MAX_PATH) {
        return EXCEPTION_CONTINUE_SEARCH;
      }
      wchar_t* slash = wcsrchr(dir, L'\\');
      if (slash == nullptr) {
        return EXCEPTION_CONTINUE_SEARCH;
      }
      *slash = 0;
      if (wcslen(dir) + 7 >= MAX_PATH) {
        return EXCEPTION_CONTINUE_SEARCH;
      }
      wcscat_s(dir, L"\\crash");
    }
  }
  CreateDirectoryW(dir, nullptr);
  PruneOldDumps(dir, 2);
  std::wstring path = std::wstring(dir) + L"\\rehlsw-" + std::to_wstring(GetCurrentProcessId()) + L".dmp";
  HANDLE f = CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (f != INVALID_HANDLE_VALUE) {
    MINIDUMP_EXCEPTION_INFORMATION mei = {GetCurrentThreadId(), info, FALSE};
    MiniDumpWriteDump(GetCurrentProcess(), GetCurrentProcessId(), f,
                      static_cast<MINIDUMP_TYPE>(MiniDumpWithThreadInfo), &mei, nullptr, nullptr);
    CloseHandle(f);
  }
  return EXCEPTION_CONTINUE_SEARCH;
}

}  // namespace

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Restrict implicit DLL lookup to System32 and the application directory (no CWD hijack).
  ::SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_SYSTEM32 | LOAD_LIBRARY_SEARCH_APPLICATION_DIR);
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  ::SetUnhandledExceptionFilter(WriteCrashDump);

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  // A start with a rehlsw: link takes the link only (16 X74): a link a launcher hands over without quoting adds no switch
  // (--shot=PATH, --size, --window ...). The app does the same with its arguments.
  for (size_t i = 0; i < command_line_arguments.size(); i++) {
    std::string head = command_line_arguments[i].substr(0, 7);
    for (auto& c : head) c = static_cast<char>(::tolower(static_cast<unsigned char>(c)));
    if (head == "rehlsw:") {
      std::string link = command_line_arguments[i];
      command_line_arguments.assign(1, link);
      break;
    }
  }

  // Visible window 1480 x 940 (Servers desktop default), 1200 x 744 for --shot check runs, 290 x 640 (--window=games),
  // or explicit --size=WxH, plus the shadow margins (40, 28, 40, 56), centred.
  LONG vw = 1480, vh = 940;
  bool explicit_size = false;
#if !defined(NDEBUG) || defined(REHLSW_ALLOW_TEST_CLI)
  bool is_shot = false;
  for (const auto& a : command_line_arguments) {
    if (a == "--offscreen" || a.rfind("--shot=", 0) == 0) {
      Win32Window::offscreen = true;
    }
    if (a.rfind("--shot=", 0) == 0) {
      is_shot = true;
      if (a.size() > 7 && a.size() < 1000) {
        std::string f = a.substr(7);
        if (f.size() > 1 && f.front() == '"' && f.back() == '"') f = f.substr(1, f.size() - 2);
        Win32Window::offscreen_log = f + ".log";
      }
    }
  }
  if (is_shot) {
    vw = 1200;
    vh = 744;
  }
#endif
  for (const auto& a : command_line_arguments) {
    if (a == "--window=games") {
      vw = 290;
      vh = 640;
    }
  }
  for (const auto& a : command_line_arguments) {
    int w = 0, h = 0;
    if (a.rfind("--size=", 0) == 0 && sscanf_s(a.c_str() + 7, "%dx%d", &w, &h) == 2 && w >= 200 && w <= 4000 &&
        h >= 200 && h <= 4000) {
      vw = w;
      vh = h;
      explicit_size = true;
    }
  }
  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  HMONITOR primary_mon = ::MonitorFromPoint(POINT{0, 0}, MONITOR_DEFAULTTOPRIMARY);
  const PlaceRect primary_work = GetMonitorWorkArea(primary_mon);
  const double scale = primary_work.SafeScale();
  if (!Win32Window::offscreen && !explicit_size) {
    const LONG max_w = static_cast<LONG>((primary_work.right - primary_work.left) / scale) - 24;
    const LONG max_h = static_cast<LONG>((primary_work.bottom - primary_work.top) / scale) - 24;
    if (max_w >= 400 && vw > max_w) vw = max_w;
    if (max_h >= 400 && vh > max_h) vh = max_h;
  }

  FlutterWindow window(project);
  const bool transparent = Frameless::SupportsTransparency();
  const double ml = transparent ? 40.0 : 0.0;
  const double mt = transparent ? 28.0 : 0.0;
  const double mr = transparent ? 40.0 : 0.0;
  const double mb = transparent ? 56.0 : 0.0;
  const Placed placed = Win32Window::offscreen
      ? Placed{0.0, 0.0, static_cast<double>(vw), static_cast<double>(vh), scale}
      : PlaceMain(-100000.0, -100000.0, static_cast<double>(vw), static_cast<double>(vh),
                  {primary_work}, primary_work);
  const PhysicalRect outer = OuterWindowRect(placed, ml, mt, mr, mb);
  Win32Window::Point origin(outer.x, outer.y);
  Win32Window::Size size(static_cast<unsigned int>(outer.w), static_cast<unsigned int>(outer.h));
  if (Win32Window::offscreen) {
    // right of the whole virtual screen (every monitor)
    const int right = ::GetSystemMetrics(SM_XVIRTUALSCREEN) + ::GetSystemMetrics(SM_CXVIRTUALSCREEN);
    const int top = ::GetSystemMetrics(SM_YVIRTUALSCREEN);
    origin = Win32Window::Point(right > 0 ? right + 200 : 200, top > 0 ? top : 0);
  }
  if (!window.CreatePhysical(L"reHLSW", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  ::ExitProcess(EXIT_SUCCESS);
}
