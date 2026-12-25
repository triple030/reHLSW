#include "utils.h"

#include <flutter_windows.h>
#include <io.h>
#include <shellscalingapi.h>
#include <stdio.h>
#include <windows.h>

#include <iostream>

void CreateAndAttachConsole() {
  if (::AllocConsole()) {
    FILE *unused;
    if (freopen_s(&unused, "CONOUT$", "w", stdout)) {
      _dup2(_fileno(stdout), 1);
    }
    if (freopen_s(&unused, "CONOUT$", "w", stderr)) {
      _dup2(_fileno(stdout), 2);
    }
    std::ios::sync_with_stdio();
    FlutterDesktopResyncOutputStreams();
  }
}

std::vector<std::string> GetCommandLineArguments() {
  // Convert the UTF-16 command line arguments to UTF-8 for the Engine to use.
  int argc;
  wchar_t** argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  if (argv == nullptr) {
    return std::vector<std::string>();
  }

  std::vector<std::string> command_line_arguments;

  // Skip the first argument as it's the binary name.
  for (int i = 1; i < argc; i++) {
    command_line_arguments.push_back(Utf8FromUtf16(argv[i]));
  }

  ::LocalFree(argv);

  return command_line_arguments;
}

std::string Utf8FromUtf16(const wchar_t* utf16_string) {
  if (utf16_string == nullptr) {
    return std::string();
  }
  // First, find the length of the string with a safe upper bound (CWE-126).
  // UNICODE_STRING_MAX_CHARS (32767) is the maximum length of a UNICODE_STRING.
  int input_length = static_cast<int>(wcsnlen(utf16_string, UNICODE_STRING_MAX_CHARS));
  // Now use that bounded length to determine the required buffer size.
  // When an explicit length is passed, WideCharToMultiByte does not include
  // the null terminator in its returned size.
  int target_length = ::WideCharToMultiByte(
      CP_UTF8, WC_ERR_INVALID_CHARS, utf16_string,
      input_length, nullptr, 0, nullptr, nullptr);
  std::string utf8_string;
  if (target_length == 0 || static_cast<size_t>(target_length) > utf8_string.max_size()) {
    return utf8_string;
  }
  utf8_string.resize(target_length);
  int converted_length = ::WideCharToMultiByte(
      CP_UTF8, WC_ERR_INVALID_CHARS, utf16_string,
      input_length, utf8_string.data(), target_length, nullptr, nullptr);
  if (converted_length == 0) {
    return std::string();
  }
  return utf8_string;
}

std::wstring Utf8ToWide(const std::string& s) {
  if (s.empty() || s.size() > 4096) {
    return std::wstring();
  }
  const int n = ::MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s.data(), static_cast<int>(s.size()), nullptr, 0);
  if (n <= 0) {
    return std::wstring();
  }
  std::wstring w(static_cast<size_t>(n), L' ');
  if (::MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s.data(), static_cast<int>(s.size()), &w[0], n) != n) {
    return std::wstring();
  }
  std::wstring out;
  for (wchar_t c : w) {
    if (c >= 32 && c != 127 && !(c >= 0x80 && c < 0xA0) && c != 0x2028 && c != 0x2029 && !(c >= 0x202A && c <= 0x202E) &&
        !(c >= 0x2066 && c <= 0x2069)) {
      out.push_back(c);
    }
  }
  return out;
}

UINT GetSystemDpi() {
  const UINT dpi = ::GetDpiForSystem();
  return dpi > 0 ? dpi : 96;
}

UINT GetMonitorDpi(HMONITOR monitor) {
  if (monitor != nullptr) {
    UINT dpi_x = 0;
    UINT dpi_y = 0;
    if (SUCCEEDED(::GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, &dpi_x, &dpi_y)) && dpi_x > 0) {
      return dpi_x;
    }
  }
  return GetSystemDpi();
}

UINT GetWindowDpi(HWND hwnd) {
  if (hwnd != nullptr) {
    const UINT dpi = ::GetDpiForWindow(hwnd);
    if (dpi > 0) {
      return dpi;
    }
    HMONITOR monitor = ::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
    if (monitor != nullptr) {
      return GetMonitorDpi(monitor);
    }
  }
  return GetSystemDpi();
}

int GetMetricsForDpi(int index, UINT dpi) {
  return ::GetSystemMetricsForDpi(index, dpi > 0 ? dpi : 96);
}

PlaceRect GetMonitorWorkArea(HMONITOR monitor) {
  MONITORINFO info = {sizeof(info)};
  RECT work = {};
  if (monitor != nullptr && ::GetMonitorInfo(monitor, &info)) {
    work = info.rcWork;
  } else {
    ::SystemParametersInfo(SPI_GETWORKAREA, 0, &work, 0);
  }
  const UINT dpi = GetMonitorDpi(monitor);
  return PlaceRect{static_cast<double>(work.left), static_cast<double>(work.top),
                   static_cast<double>(work.right), static_cast<double>(work.bottom),
                   dpi / 96.0};
}

std::vector<PlaceRect> GetAllMonitorWorkAreas() {
  std::vector<PlaceRect> out;
  ::EnumDisplayMonitors(
      nullptr, nullptr,
      [](HMONITOR m, HDC, LPRECT, LPARAM data) -> BOOL {
        MONITORINFO info = {sizeof(info)};
        if (::GetMonitorInfo(m, &info)) {
          const UINT dpi = GetMonitorDpi(m);
          reinterpret_cast<std::vector<PlaceRect>*>(data)->push_back(
              PlaceRect{static_cast<double>(info.rcWork.left),
                        static_cast<double>(info.rcWork.top),
                        static_cast<double>(info.rcWork.right),
                        static_cast<double>(info.rcWork.bottom),
                        dpi / 96.0});
        }
        return TRUE;
      },
      reinterpret_cast<LPARAM>(&out));
  return out;
}
