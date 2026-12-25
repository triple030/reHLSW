#ifndef RUNNER_TEXT_BOUND_H_
#define RUNNER_TEXT_BOUND_H_

#include <cstddef>
#include <string>

// A UTF-8 text cut to at most [max_bytes], never inside a character: a window title the app sends (a server's name can
// be long) is shortened, not dropped. Pure, tested by hand with text_bound_test.cpp.
inline std::string BoundUtf8(const std::string& s, std::size_t max_bytes) {
  if (s.size() <= max_bytes) {
    return s;
  }
  std::size_t cut = max_bytes;
  // s[cut] is the first dropped byte: while it continues a character, that character is cut whole
  while (cut > 0 && (static_cast<unsigned char>(s[cut]) & 0xC0) == 0x80) {
    cut--;
  }
  return s.substr(0, cut);
}

#endif  // RUNNER_TEXT_BOUND_H_
