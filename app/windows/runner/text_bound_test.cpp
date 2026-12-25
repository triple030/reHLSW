// Unit tests for BoundUtf8 (window titles from the app).
// Build: cl /nologo /EHsc /W4 /WX /std:c++17 text_bound_test.cpp && text_bound_test.exe
#include "text_bound.h"

#include <cstdio>

#define CHECK(cond, msg)                                         \
  do {                                                           \
    if (!(cond)) {                                               \
      std::fprintf(stderr, "FAIL line %d: %s\n", __LINE__, msg); \
      return 1;                                                  \
    }                                                            \
  } while (0)

int main() {
  CHECK(BoundUtf8("", 160) == "", "empty");
  CHECK(BoundUtf8("abc", 3) == "abc", "fits exactly");
  CHECK(BoundUtf8("abcd", 3) == "abc", "ascii cut");
  CHECK(BoundUtf8("abc", 0) == "", "zero bytes");
  // two-byte letters (a with diaeresis): cut between two letters, never inside one
  const std::string two = "\xC3\xA4\xC3\xA4\xC3\xA4";
  CHECK(BoundUtf8(two, 6) == two, "whole");
  CHECK(BoundUtf8(two, 5) == "\xC3\xA4\xC3\xA4", "cut inside the third letter drops it");
  CHECK(BoundUtf8(two, 4) == "\xC3\xA4\xC3\xA4", "cut at a boundary");
  CHECK(BoundUtf8(two, 1) == "", "cut inside the first letter drops it");
  // three-byte characters
  std::string cjk;
  for (int i = 0; i < 60; i++) cjk += "\xE4\xB8\xAD";
  const std::string cut = BoundUtf8(cjk, 160);
  CHECK(cut.size() == 159, "53 characters of 3 bytes fit in 160");
  CHECK(cut.size() % 3 == 0, "no broken character");
  // four-byte characters (UTF-16 surrogate pairs)
  std::string emoji;
  for (int i = 0; i < 50; i++) emoji += "\xF0\x9F\x98\x80";
  CHECK(BoundUtf8(emoji, 160).size() == 160, "40 characters of 4 bytes fit in 160");
  CHECK(BoundUtf8(emoji, 159).size() == 156, "the 40th does not fit in 159");
  CHECK(BoundUtf8(emoji, 158).size() == 156, "cut at byte 2 of 4-byte char drops it whole");
  CHECK(BoundUtf8(emoji, 157).size() == 156, "cut at byte 1 of 4-byte char drops it whole");
  CHECK(BoundUtf8(emoji, 3) == "", "cut inside first 4-byte char drops it");
  CHECK(BoundUtf8(emoji, 2) == "", "cut at byte 2 of first 4-byte char drops it");
  CHECK(BoundUtf8(emoji, 1) == "", "cut at byte 1 of first 4-byte char drops it");
  const std::string mixed = "a\xF0\x9F\x98\x80z";
  CHECK(BoundUtf8(mixed, 4) == "a", "mixed ascii + 4-byte cut drops whole 4-byte char");
  CHECK(BoundUtf8(mixed, 5) == "a\xF0\x9F\x98\x80", "mixed ascii + 4-byte keeps whole 4-byte char");
  // corrupt continuation-only input stays in bounds
  CHECK(BoundUtf8("\x80\x80\x80\x80", 2) == "", "continuation-only input stops at 0");
  std::printf("text_bound_test: all checks passed\n");
  return 0;
}
