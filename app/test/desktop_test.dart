// Platform seam (DesktopPlatform): isolates Win32 calls and prepares Linux support.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/desktop.dart';
import 'package:rehlsw/core/game_actions.dart';
import 'package:rehlsw/core/linux_runner.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

class _LinuxStub extends StubDesktopPlatform {
  const _LinuxStub();
  @override
  bool get isLinux => true;
}

void main() {
  test('Windows and Linux desktop implementations expose their OS flags and folder openers', () {
    const win = WinDesktopPlatform();
    const lin = LinuxDesktopPlatform();
    const stub = StubDesktopPlatform();
    expect((win.isWindows, win.isLinux), (true, false));
    // by its full path on Windows (audit S-54) and Linux (audit 16)
    expect(win.folderOpener.toLowerCase(), endsWith('explorer.exe'));
    expect((lin.isWindows, lin.isLinux), (false, true));
    expect(lin.folderOpener, startsWith('/'));
    expect(lin.folderOpener, endsWith('/xdg-open'));
    expect((stub.isWindows, stub.isLinux), (false, false));
    expect(stub.runningNames(), isEmpty);
  });

  test('posixTool resolves existing candidate path or falls back to absolute path', () {
    expect(
      posixTool('chmod', candidates: const <String>['/bin/chmod', '/usr/bin/chmod'], exists: (p) => p == '/usr/bin/chmod'),
      '/usr/bin/chmod',
    );
    expect(
      posixTool('xdg-open', candidates: const <String>['/usr/bin/xdg-open', '/bin/xdg-open'], exists: (_) => false),
      '/usr/bin/xdg-open',
    );
    expect(posixTool('/usr/bin/fc-list', exists: (_) => false), '/usr/bin/fc-list');
  });

  test('LinuxDesktopPlatform reads numeric /proc/<pid>/comm entries and ignores non-pid dirs', () {
    final tmp = Directory.systemTemp.createTempSync('rehlsw_proc_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    Directory('${tmp.path}/1234').createSync();
    File('${tmp.path}/1234/comm').writeAsStringSync('quake3\n');
    Directory('${tmp.path}/5678').createSync();
    File('${tmp.path}/5678/comm').writeAsStringSync('etlegacy\n');
    Directory('${tmp.path}/self').createSync();
    File('${tmp.path}/self/comm').writeAsStringSync('ignored\n');

    expect(LinuxDesktopPlatform.readProcComm(tmp), {'quake3', 'etlegacy'});
  });

  test('LinuxDesktopPlatform resolves HOME/Desktop only when it exists', () {
    final tmp = Directory.systemTemp.createTempSync('rehlsw_home_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    expect(LinuxDesktopPlatform.desktopDirOf(tmp.path, Directory.new), isNull);
    final desk = Directory('${tmp.path}/Desktop')..createSync();
    expect(LinuxDesktopPlatform.desktopDirOf(tmp.path, Directory.new), desk.path);
  });

  test('isSafeHttpsUrl rejects shell metacharacters and stray percent variables while keeping query params', () {
    expect(isSafeHttpsUrl('https://example.com/path?a=1&b=2&q=hello%20world#top'), isTrue);
    for (final bad in const <String>[
      'https://example.com/a;b',
      'https://example.com/a!b',
      'https://example.com/a,b',
      'https://example.com/a(b)',
      'https://example.com/%COMSPEC%',
      'https://example.com/100%',
    ]) {
      expect(isSafeHttpsUrl(bad), isFalse, reason: bad);
    }
  });

  test('LinuxInstallerTrust.holdAsync hashes directly via held fd and rejects wrong hash or directory', () async {
    final tmp = Directory.systemTemp.createTempSync('rehlsw_linux_trust_');
    addTearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });
    const trust = LinuxInstallerTrust();
    expect(await trust.holdAsync(tmp.path, null), isNull);

    final f = File('${tmp.path}/installer.bin')..writeAsBytesSync(utf8.encode('installer-payload'));
    final want = sha256Hex(utf8.encode('installer-payload'));
    final held = await trust.holdAsync(f.path, want);
    expect(held, isNotNull);
    held!.release();

    expect(await trust.holdAsync(f.path, '0' * 64), isNull);
  });

  test('Linux native build and drag-and-drop handler enable hardening flags and lstat checks', () {
    final cmake = File('linux/CMakeLists.txt').readAsStringSync();
    expect(cmake, contains('-fstack-protector-strong'));
    expect(cmake, contains('-D_FORTIFY_SOURCE=2'));
    expect(cmake, contains('-Wl,-z,now'));
    expect(cmake, contains(' -s'));

    final appCc = File('linux/runner/my_application.cc').readAsStringSync();
    expect(appCc, contains('lstat(filename, &st)'));
    expect(appCc, contains('S_ISLNK(st.st_mode)'));
    expect(appCc, contains('".desktop"'));
  });

  test('Linux gameFolder preserves forward slashes and addDesktopShortcut writes .desktop entry', () {
    final prev = DesktopPlatform.current;
    DesktopPlatform.current = const _LinuxStub();
    addTearDown(() => DesktopPlatform.current = prev);

    final entry = LibraryEntry(id: 'linux-1')..exePath = '/home/alice/games/quake3/ioquake3';
    expect(gameFolder(entry), '/home/alice/games/quake3');

    final written = <String, List<int>>{};
    final sys = GameActionSys(
      isDir: (p) => p == '/home/alice/Desktop',
      exists: (p) => p == '/home/alice/games/quake3/ioquake3' || written.containsKey(p),
      write: (p, b) => written[p] = b,
      start: (_, _) async {},
      desktop: () => '/home/alice/Desktop',
    );
    const plan = StartPlan.program(
      LaunchSpec('/home/alice/games/quake3/ioquake3', <String>['+connect', '1.2.3.4:27960'], '/home/alice/games/quake3'),
    );
    final note = addDesktopShortcut(plan, 'Quake 3 Arena', sys);
    expect(note, 'Shortcut added: Quake 3 Arena.desktop');
    expect(written.keys.single, '/home/alice/Desktop/Quake 3 Arena.desktop');
    final body = utf8.decode(written.values.single);
    expect(body, contains('[Desktop Entry]'));
    expect(body, contains('Name=Quake 3 Arena'));
    expect(body, contains('Path=/home/alice/games/quake3'));
  });
}
