#ifndef RUNNER_DROP_FILES_H_
#define RUNNER_DROP_FILES_H_

#include <cstddef>
#include <string>
#include <vector>

// Files dropped on a window (08 G50, 16 X91c): at most kMaxDropFiles paths of at most kMaxDropPath UTF-16 units, files
// only (no folder, no reparse point, no shell link: a .lnk is handed over never, so it is never followed). Pure, tested
// by hand with drop_files_test.cpp; frameless.cpp reads the drop and the attributes.
constexpr std::size_t kMaxDropFiles = 16;
constexpr std::size_t kMaxDropPath = 1024;

struct DropItem {
  std::wstring path;
  bool directory = false;
  bool reparse = false;
  bool missing = false;
};

// UTF-16 to UTF-8; empty for an unpaired surrogate, a control character or an empty text.
inline std::string DropUtf8(const std::wstring& w) {
  std::string out;
  for (std::size_t i = 0; i < w.size(); i++) {
    unsigned long c = static_cast<unsigned long>(w[i]) & 0xFFFF;
    if (c >= 0xD800 && c <= 0xDBFF) {
      if (i + 1 >= w.size()) {
        return std::string();
      }
      const unsigned long d = static_cast<unsigned long>(w[i + 1]) & 0xFFFF;
      if (d < 0xDC00 || d > 0xDFFF) {
        return std::string();
      }
      c = 0x10000 + ((c - 0xD800) << 10) + (d - 0xDC00);
      i++;
    } else if (c >= 0xDC00 && c <= 0xDFFF) {
      return std::string();
    }
    if (c < 0x20 || c == 0x7F) {
      return std::string();
    }
    if (c < 0x80) {
      out += static_cast<char>(c);
    } else if (c < 0x800) {
      out += static_cast<char>(0xC0 | (c >> 6));
      out += static_cast<char>(0x80 | (c & 0x3F));
    } else if (c < 0x10000) {
      out += static_cast<char>(0xE0 | (c >> 12));
      out += static_cast<char>(0x80 | ((c >> 6) & 0x3F));
      out += static_cast<char>(0x80 | (c & 0x3F));
    } else {
      out += static_cast<char>(0xF0 | (c >> 18));
      out += static_cast<char>(0x80 | ((c >> 12) & 0x3F));
      out += static_cast<char>(0x80 | ((c >> 6) & 0x3F));
      out += static_cast<char>(0x80 | (c & 0x3F));
    }
  }
  return out;
}

// A shell link by its name. Windows drops dots and blanks at the end of a name: `x.lnk.` opens x.lnk.
inline bool DropIsLink(const std::wstring& full) {
  std::size_t n = full.size();
  while (n > 0 && (full[n - 1] == L'.' || full[n - 1] == L' ')) {
    n--;
  }
  const std::wstring p = full.substr(0, n);
  if (p.size() < 4) {
    return false;
  }
  std::wstring e = p.substr(p.size() - 4);
  for (auto& ch : e) {
    if (ch >= L'A' && ch <= L'Z') {
      ch = static_cast<wchar_t>(ch - L'A' + L'a');
    }
  }
  return e == L".lnk" || e == L".url";
}

// A path that is no plain file name: a stream of a file (`a.exe:other`, a colon after the drive's) or the device
// namespace (`\\.\`, `\\?\`). A share (`\\host\folder`) is a plain place.
inline bool DropIsOdd(const std::wstring& p) {
  if (p.size() >= 4 && p[0] == L'\\' && p[1] == L'\\' && (p[2] == L'.' || p[2] == L'?') && p[3] == L'\\') {
    return true;
  }
  return p.find(L':', 2) != std::wstring::npos;
}

// The paths the app gets, in drop order.
inline std::vector<std::string> DropPaths(const std::vector<DropItem>& items) {
  std::vector<std::string> out;
  for (const auto& it : items) {
    if (out.size() >= kMaxDropFiles) {
      break;
    }
    if (it.path.empty() || it.path.size() > kMaxDropPath || it.directory || it.reparse || it.missing || DropIsLink(it.path) || DropIsOdd(it.path)) {
      continue;
    }
    std::string u = DropUtf8(it.path);
    if (!u.empty()) {
      out.push_back(u);
    }
  }
  return out;
}

#endif  // RUNNER_DROP_FILES_H_
