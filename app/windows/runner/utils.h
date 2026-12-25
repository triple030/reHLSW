#ifndef RUNNER_UTILS_H_
#define RUNNER_UTILS_H_

#include <windows.h>

#include <string>
#include <vector>

#include "window_place.h"

// Creates a console for the process, and redirects stdout and stderr to
// it for both the runner and the Flutter library.
void CreateAndAttachConsole();

// Takes a null-terminated wchar_t* encoded in UTF-16 and returns a std::string
// encoded in UTF-8. Returns an empty std::string on failure.
std::string Utf8FromUtf16(const wchar_t* utf16_string);

// Gets the command line arguments passed in as a std::vector<std::string>,
// encoded in UTF-8. Returns an empty std::vector<std::string> on failure.
std::vector<std::string> GetCommandLineArguments();

// UTF-8 to UTF-16 for window and menu texts: invalid input gives an empty string, control characters are dropped.
std::wstring Utf8ToWide(const std::string& s);

// System DPI (Windows 10+).
UINT GetSystemDpi();

// Effective DPI of [monitor] via GetDpiForMonitor (MDT_EFFECTIVE_DPI).
UINT GetMonitorDpi(HMONITOR monitor);

// Effective DPI of [hwnd] via GetDpiForWindow, falling back to its monitor's DPI.
UINT GetWindowDpi(HWND hwnd);

// System metrics at [dpi] via GetSystemMetricsForDpi (Windows 10+).
int GetMetricsForDpi(int index, UINT dpi);

// Physical work area and DPI scale of [monitor], or the primary work area on fallback.
PlaceRect GetMonitorWorkArea(HMONITOR monitor);

// Physical work area and DPI scale of every connected monitor.
std::vector<PlaceRect> GetAllMonitorWorkAreas();

#endif  // RUNNER_UTILS_H_
