// Unit tests for DropPaths (08 G50, 16 X91c): bounds, files only, UTF-16 to UTF-8.
// Build: cl /nologo /EHsc /W4 /WX /std:c++17 drop_files_test.cpp && drop_files_test.exe
#include "drop_files.h"

#include <cstdio>

#define CHECK(cond, msg)                                                 \
  do {                                                                   \
    if (!(cond)) {                                                       \
      std::fprintf(stderr, "FAIL line %d: %s\n", __LINE__, msg);         \
      return 1;                                                          \
    }                                                                    \
  } while (0)

int main() {
  // a plain program and a game file pass, in order
  std::vector<DropItem> a = {{L"C:\\Games\\hut.exe"}, {L"C:\\x\\Hut Shooter.rehlsw-game.yml"}};
  auto r = DropPaths(a);
  CHECK(r.size() == 2 && r[0] == "C:\\Games\\hut.exe" && r[1] == "C:\\x\\Hut Shooter.rehlsw-game.yml", "plain paths");

  // folders, reparse points, missing files and shell links never go
  DropItem dir{L"C:\\Games"};
  dir.directory = true;
  DropItem rep{L"C:\\Games\\link.exe"};
  rep.reparse = true;
  DropItem gone{L"C:\\gone.exe"};
  gone.missing = true;
  r = DropPaths({dir, rep, gone, {L"C:\\Desktop\\Hut.LNK"}, {L"C:\\Desktop\\site.url"}});
  CHECK(r.empty(), "only files");

  // at most 16 paths
  std::vector<DropItem> many(40, DropItem{L"C:\\a.exe"});
  CHECK(DropPaths(many).size() == kMaxDropFiles, "16 at most");

  // at most 1024 units; empty skipped
  std::wstring longp(1025, L'a');
  std::wstring okp(1024, L'a');
  r = DropPaths({{longp}, {L""}, {okp}});
  CHECK(r.size() == 1 && r[0].size() == 1024, "length bound");

  // UTF-16 to UTF-8: umlaut, CJK, a surrogate pair
  r = DropPaths({{L"C:\\Spiele\\\x00FC.exe"}, {L"C:\\\x6E38\x620F.exe"}, {std::wstring(L"C:\\") + L"\xD83C\xDFAE" + L".exe"}});
  CHECK(r.size() == 3, "three names");
  CHECK(r[0] == "C:\\Spiele\\\xC3\xBC.exe", "two byte");
  CHECK(r[1] == "C:\\\xE6\xB8\xB8\xE6\x88\x8F.exe", "three byte");
  CHECK(r[2] == "C:\\\xF0\x9F\x8E\xAE.exe", "four byte");

  // an unpaired surrogate or a control character drops the path
  r = DropPaths({{std::wstring(L"C:\\") + L"\xD83C" + L".exe"}, {std::wstring(L"C:\\") + L"\xDFAE"}, {L"C:\\a\x0001.exe"}, {L"C:\\b\x007F.exe"}});
  CHECK(r.empty(), "broken text");

  // Windows drops dots and blanks at the end of a name, so `x.lnk.` opens the link; a name with a
  // stream (`a.exe:other`) or in the device namespace (`\\.\`, `\\?\`) is no plain file of a drop
  r = DropPaths({{L"C:\\Desktop\\Hut.lnk."}, {L"C:\\Desktop\\Hut.LNK  "}, {L"C:\\Desktop\\site.url. ."}, {L"C:\\Games\\hut.exe:evil"},
                 {L"\\\\.\\C:\\Games\\hut.exe"}, {L"\\\\?\\C:\\Games\\hut.exe"}, {L"\\\\.\\pipe\\x"}});
  CHECK(r.empty(), "link names with dots, streams, device paths");
  r = DropPaths({{L"\\\\nas\\games\\Hut.rehlsw-game.yml"}, {L"D:\\a.b\\c.d.exe"}});
  CHECK(r.size() == 2, "a share and dots inside a name stay");

  std::puts("drop_files_test: all passed");
  return 0;
}
