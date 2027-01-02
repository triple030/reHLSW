import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/launch.dart';
import 'package:rehlsw/core/library.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'join_choose_exe_test.dart' show ScriptUi;
import 'support.dart';

Uint8List _pe17() {
  final buf = Uint8List(0x1200);
  final bd = ByteData.sublistView(buf);
  buf[0] = 0x4D;
  buf[1] = 0x5A;
  bd.setUint32(0x3C, 0x80, Endian.little);
  buf[0x80] = 0x50;
  buf[0x81] = 0x45;
  bd.setUint16(0x80 + 6, 1, Endian.little);
  bd.setUint16(0x80 + 20, 0xE0, Endian.little);
  bd.setUint16(0x98, 0x010B, Endian.little);
  bd.setUint32(0x98 + 28, 0x00400000, Endian.little);
  const sec = 0x178;
  bd.setUint32(sec + 8, 0x1000, Endian.little);
  bd.setUint32(sec + 12, 0x00274000, Endian.little);
  bd.setUint32(sec + 16, 0x1000, Endian.little);
  bd.setUint32(sec + 20, 0x200, Endian.little);
  bd.setUint32(0xACE, 0xF02C7DE8, Endian.little);
  bd.setUint32(0xACE + 4, 0xE44589FF, Endian.little);
  return buf;
}

Uint8List _pbModern() {
  final buf = Uint8List(967165);
  final bd = ByteData.sublistView(buf);
  buf[0] = 0x4D;
  buf[1] = 0x5A;
  bd.setUint32(0x3C, 0x80, Endian.little);
  buf[0x80] = 0x50;
  buf[0x81] = 0x45;
  bd.setUint32(0x80 + 8, 0x50522BB2, Endian.little);
  return buf;
}

void main() {
  test('JoinController plumbs punkBuster and version across both quick branches and invokes local CoD4 detection', () async {
    final fs = MemLibFs()
      ..put(r'C:\Games\CoD4\iw3mp.exe', _pe17())
      ..put(r'C:\Games\CoD4\pb\pbcl.dll', _pbModern());
    final wall = DateTime(2027, 1, 2, 12);
    var ran = const Duration(seconds: 50);

    const livePb = ServerRecord(
      name: 'Stock PB Server',
      game: 'Call of Duty 4',
      players: 10,
      max: 32,
      map: 'mp_crash',
      pingMs: 25,
      host: '198.51.100.80',
      port: 28960,
      version: '1.7 (P6)',
      punkBuster: true,
    );
    const liveP21 = ServerRecord(
      name: 'CoD4X Server',
      game: 'Call of Duty 4',
      players: 14,
      max: 32,
      map: 'mp_strike',
      pingMs: 20,
      host: '198.51.100.81',
      port: 28960,
      version: '21.8 (P21)',
      punkBuster: false,
    );

    final net = FakeNet(answers: <String, ServerRecord>{
      '198.51.100.80:28960': livePb,
      '198.51.100.81:28960': liveP21,
    });
    final m = model(net: net, now: () => wall, mono: () => ran);
    final lib = Library(fs, '/lib');
    lib.entries.add(
      LibraryEntry(id: '11111111-1111-1111-1111-111111111111')
        ..title = 'Call of Duty 4'
        ..gameKey = 'callofduty4'
        ..exePath = r'C:\Games\CoD4\iw3mp.exe'
        ..launchOptions = '+set com_introPlayed 1',
    );
    final appLib = AppLibrary(m.catalog, lib, fs: fs, windows: true);
    final ui = ScriptUi()..remember = (t, b) => ('Open cod4x.ovh', false);
    final launcher = FakeLauncher();
    final jc = JoinController(
      model: m,
      ui: ui,
      launcher: launcher,
      store: MemStore(),
      system: FakeSystem(),
      library: appLib,
      localAppDataPath: () => r'C:\Users\Alice\AppData\Local',
      windows: true,
    );

    // 1. Fresh-row quick branch: row already answered with punkBuster=true -> auto-injects +set cl_punkbuster 1.
    final freshRow = ListRow(livePb, query: const Endpoint('198.51.100.80', 28960))
      ..answer(livePb, at: wall, mono: ran);
    final out1 = await jc.connect(freshRow);
    expect(out1.kind, 'started');
    expect(ui.asked, isEmpty);
    expect(
      launcher.started.single.args,
      ['+set', 'com_introPlayed', '1', '+set', 'cl_punkbuster', '1', '+connect', '198.51.100.80:28960'],
    );

    // 2. Live probe quick branch: stale row says 1.7 (P6), probe refreshes to 21.8 (P21) -> CoD4X prompt fires!
    ran += const Duration(seconds: 20);
    final staleP21Row = ListRow(
      liveP21.copyWith(version: '1.7 (P6)'),
      query: const Endpoint('198.51.100.81', 28960),
    );
    final out2 = await jc.connect(staleP21Row);
    expect(out2.kind, 'url');
    expect(out2.detail, cod4xDownloadUrl);
    expect(launcher.opened, [cod4xDownloadUrl]);
    expect(m.note, 'Opened $cod4xDownloadUrl');

    // 3. Cache JSON round-trip preserves nullable punkBuster cleanly.
    final cached = recordFromJson(livePb.toCacheJson(), gameDef: m.catalog.byKey('callofduty4'));
    expect(cached, isNotNull);
    expect(cached!.punkBuster, isTrue);
    expect(cached.proto, 0);

    // 4. Standalone Launch honors CoD4X 4096-byte budget vs Stock 1023-byte limit.
    final longOpts = '+set filler ${'x' * 1200}';
    final stockLibEntry = lib.entries.single..launchOptions = longOpts;
    final stockLaunch = launchPlanOf(appLib, stockLibEntry, windows: true, localAppData: r'C:\Users\Alice\AppData\Local');
    expect(stockLaunch.canStart, isFalse);
    expect(stockLaunch.reason, contains('1023'));

    fs
      ..put(r'C:\Games\CoD4\miles32.dll', const [0x4D, 0x5A])
      ..put(r'C:\Games\CoD4\mss32.dll', latin1.encode('MZ...StartLauncher...'))
      ..put(r'C:\Users\Alice\AppData\Local\CallofDuty4MW\bin\launcher.dll', const [0x4D, 0x5A]);
    final cod4xLaunch = launchPlanOf(appLib, stockLibEntry, windows: true, localAppData: r'C:\Users\Alice\AppData\Local');
    expect(cod4xLaunch.canStart, isTrue);

    jc.dispose();
    m.dispose();
  });

  test('Games list shows detected CoD4 version (1.7, 1.8 Steam, CoD4X 21.8) instead of iw3mp.exe and updates on legacymode', () {
    final fs = MemLibFs()
      ..put(r'C:\Games\CoD4\iw3mp.exe', _pe17());
    final cat = catalog;
    final lib = Library(fs, '/lib');
    final entry = LibraryEntry(id: '11111111-1111-1111-1111-111111111111')
      ..title = 'Call of Duty 4'
      ..gameKey = 'callofduty4'
      ..exePath = r'C:\Games\CoD4\iw3mp.exe'
      ..showVersion = true;
    lib.entries.add(entry);
    final appLib = AppLibrary(
      cat,
      lib,
      fs: fs,
      windows: true,
      localAppDataPath: () => r'C:\Users\Alice\AppData\Local',
    );

    // 1. Stock 1.7 shows '1.7', never 'iw3mp.exe'.
    appLib.detectVersions();
    expect(lib.listRows().single.note, '1.7');

    // 2. Installing CoD4X 21.8 refreshes note to 'CoD4X 21.8' even on non-forced detectVersions().
    fs
      ..put(r'C:\Games\CoD4\miles32.dll', const [0x4D, 0x5A])
      ..put(r'C:\Games\CoD4\mss32.dll', latin1.encode('MZ...StartLauncher...'))
      ..put(r'C:\Users\Alice\AppData\Local\CallofDuty4MW\bin\launcher.dll', const [0x4D, 0x5A])
      ..put(r'C:\Users\Alice\AppData\Local\CallofDuty4MW\bin\cod4x_021\cod4x_021.dll', latin1.encode('MZ...CoD4 MP 21.8...'));
    appLib.detectVersions();
    expect(lib.listRows().single.note, 'CoD4X 21.8');

    // 3. Adding +set legacymode 1 reverts displayed version back to '1.7'.
    entry.launchOptions = '+set legacymode 1';
    appLib.detectVersions();
    expect(lib.listRows().single.note, '1.7');

    // 4. Broken shim without miles32.dll is NOT install-eligible!
    final brokenFs = MemLibFs()
      ..put(r'C:\Games\CoD4\iw3mp.exe', _pe17())
      ..put(r'C:\Games\CoD4\mss32.dll', latin1.encode('MZ...StartLauncher...'));
    final brokenInfo = detectCod4Install(brokenFs, r'C:\Games\CoD4\iw3mp.exe', localAppData: r'C:\Users\Alice\AppData\Local');
    expect(brokenInfo.hasAnyCod4xMssShim, isTrue);
    expect(brokenInfo.isCod4xInstallEligible, isFalse);

    // 5. Unknown iw3mp.exe with showVersion=true does not fall back to raw 'iw3mp.exe'.
    final unkFs = MemLibFs()..put(r'C:\Games\CoD4\iw3mp.exe', const [0x4D, 0x5A, 0, 0]);
    final unkLib = Library(unkFs, '/lib2');
    unkLib.entries.add(
      LibraryEntry(id: '22222222-2222-2222-2222-222222222222')
        ..title = 'Call of Duty 4'
        ..gameKey = 'callofduty4'
        ..exePath = r'C:\Games\CoD4\iw3mp.exe'
        ..showVersion = true,
    );
    AppLibrary(cat, unkLib, fs: unkFs, windows: true, localAppDataPath: () => '').detectVersions();
    expect(unkLib.listRows().single.note, '');
  });
}
