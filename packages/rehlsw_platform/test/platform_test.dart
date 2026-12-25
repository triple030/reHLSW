/// The real file system, lock, log and DPAPI parts (the golden cases run on the in-memory file system).
library;

import 'dart:convert';
import 'dart:io';

import 'package:rehlsw_platform/rehlsw_platform.dart';
import 'package:test/test.dart';

import 'golden/updates_adapter.dart' show signedList, testKey, testPub;

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('rehlsw_platform_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('guard round trip on the real file system', () async {
    const fs = IoFs();
    final exe = '${tmp.path}/reHLSW.exe';
    File(exe).writeAsStringSync('new');
    File('$exe.old').writeAsStringSync('old');
    final g = UpdateGuard(fs: fs, dataDir: '${tmp.path}/data', exe: exe, clock: FakeClock());
    g.begin('0.2.33', '0.3.0', signedList());
    expect((await g.atStart('0.3.0')).kind, GuardKind.trying);
    expect((await g.atStart('0.3.0')).kind, GuardKind.rolledBack);
    expect(File(exe).readAsStringSync(), 'old');
    expect(File('$exe.bad').readAsStringSync(), 'new');
    expect((await g.atStart('0.2.33')).kind, GuardKind.back);
    expect(g.isBad('0.3.0'), isTrue);
    expect(File('${tmp.path}/data/update-state.txt.tmp').existsSync(), isFalse);
  });

  test('download and cleanup on the real file system', () async {
    const fs = IoFs();
    final exe = '${tmp.path}/reHLSW.exe';
    File(exe).writeAsStringSync('old program');
    final bytes = utf8.encode('new installer' * 1000);
    final u = Updater(
        source: UpdateSource(updateUrl: ''), plain: FakeTransport((_) => HttpAns.bytes(200, {}, bytes)), fs: fs,
        clock: FakeClock(), program: exe, pid: pid, userAgent: 'reHLSW/0.1.0', publicKey: testPub);
    final p = await u.download(UpdateInfo('0.3.0', 'https://github.com/o/r/rehlsw-0.3.0-setup.exe', bytes.length, sha256Hex(bytes)));
    expect(p, u.setupFile);
    expect(File(p).readAsBytesSync(), bytes);
    await u.cleanUp();
    expect(File(p).existsSync(), isFalse);
  });

  test('14 U19b, U22b: an installed copy loads the new installer, begins the guard, starts it and ends; nothing is swapped', () async {
    const fs = IoFs();
    final dir = Directory('${tmp.path}/installed')..createSync();
    final exe = '${dir.path}/rehlsw.exe';
    File(exe).writeAsStringSync('runner');
    File('${dir.path}/data/app.so')..createSync(recursive: true)..writeAsStringSync('old code');
    File('${dir.path}/unins000.exe').writeAsStringSync('uninstaller');
    final bytes = utf8.encode('the installer');
    final plain = FakeTransport((_) => HttpAns.bytes(200, {}, bytes));
    final clock = FakeClock();
    final u = Updater(
        source: UpdateSource(updateUrl: 'https://github.com/o/r/update.json'), plain: plain, fs: fs,
        clock: clock, program: exe, pid: pid, userAgent: 'reHLSW/0.1.0', publicKey: testPub);
    expect((u.isFolderProgram, u.isInstalled, u.canReplace), (true, true, true));
    final started = <(String, List<String>)>[];
    var ended = 0;
    final svc = UpdateService(
        updater: u, guard: UpdateGuard(fs: fs, dataDir: '${dir.path}/profile', exe: exe, clock: clock), clock: clock,
        timers: FakeTimers(clock), current: '0.1.0', rid: 'win-x64', getSetting: (_) => '', setSetting: (_, _) {},
        gameRunning: () => false, launch: (f, a) async => started.add((f, a)), exit: () => ended++,
        holdSetup: (f, _) => HeldSetup(f, () {}));
    Directory('${dir.path}/profile').createSync();
    // a file that is no installer is refused before any download
    expect(await svc.install(UpdateInfo('0.2.0', 'https://github.com/o/r/rehlsw-0.2.0-win-x64.zip', bytes.length, sha256Hex(bytes))),
        UpdateFlow.failed(Updater.noInstaller));
    expect(plain.sent, isEmpty);
    // a wrong checksum: nothing started, the file gone
    expect(await svc.install(UpdateInfo('0.2.0', 'https://github.com/o/r/rehlsw-0.2.0-setup.exe', bytes.length, sha256Hex(utf8.encode('other')))),
        startsWith('Update failed: The checksum does not match'));
    expect((started.length, ended, File(u.setupFile).existsSync()), (0, 0, false));
    // the good one
    expect(await svc.install(UpdateInfo('0.2.0', 'https://github.com/o/r/rehlsw-0.2.0-setup.exe', bytes.length, sha256Hex(bytes))), isNull);
    expect(File(u.setupFile).readAsBytesSync(), bytes);
    expect(started.single, (u.setupFile, Updater.setupArgs));
    expect(ended, 1);
    expect(File(exe).readAsStringSync(), 'runner', reason: 'the installer replaces the folder, not this process');
    expect(File('$exe.old').existsSync() || File('$exe.new').existsSync(), isFalse);
    expect(File('${dir.path}/profile/update-state.txt').existsSync(), isTrue, reason: 'guard begun');
    await u.cleanUp();
    expect(File(u.setupFile).existsSync(), isFalse, reason: 'U32');
  });

  test('13 S5a: an installed copy keeps its data in the profile, never beside the program', () {
    final dir = Directory('${tmp.path}/inst2')..createSync();
    final exe = '${dir.path}/rehlsw.exe';
    File(exe).writeAsStringSync('runner');
    Directory('${dir.path}/data').createSync();
    const fs = IoFs();
    expect(DataFolders.resolve(dataOverride: null, program: exe, profile: '${tmp.path}/profile', fs: fs, pid: pid).portable, isTrue);
    File('${dir.path}/unins000.exe').writeAsStringSync('uninstaller');
    final d = DataFolders.resolve(dataOverride: null, program: exe, profile: '${tmp.path}/profile', fs: fs, pid: pid);
    expect(d.portable, isFalse);
  });

  test('14 U19a: a folder program (Flutter: code in data/app.so) never swaps its one file; Update now refuses before any download', () async {
    const fs = IoFs();
    for (final (code, engine) in [('data/app.so', 'flutter_windows.dll'), ('lib/libapp.so', 'lib/libflutter_linux_gtk.so')]) {
      final dir = Directory('${tmp.path}/pkg-${code.split('/').first}')..createSync();
      final exe = '${dir.path}/rehlsw.exe';
      File(exe).writeAsStringSync('runner');
      File('${dir.path}/$engine')..createSync(recursive: true)..writeAsStringSync('engine');
      File('${dir.path}/$code')..createSync(recursive: true)..writeAsStringSync('old code');
      final bytes = utf8.encode('new runner');
      final plain = FakeTransport((_) => HttpAns.bytes(200, {}, bytes));
      final clock = FakeClock();
      final u = Updater(
          source: UpdateSource(updateUrl: 'https://github.com/o/r/update.json'), plain: plain, fs: fs,
          clock: clock, program: exe, pid: pid, userAgent: 'reHLSW/0.1.0', publicKey: testPub);
      expect(u.isFolderProgram, isTrue, reason: code);
      expect(u.canReplace, isFalse, reason: 'U19a: no automatic look, no swap ($code)');
      var launched = 0, ended = 0;
      final svc = UpdateService(
          updater: u, guard: UpdateGuard(fs: fs, dataDir: '${dir.path}/data/user', exe: exe, clock: clock), clock: clock,
          timers: FakeTimers(clock), current: '0.1.0', rid: 'win-x64', getSetting: (_) => '', setSetting: (_, _) {},
          gameRunning: () => false, launch: (_, _) async => launched++, exit: () => ended++);
      final why = await svc.install(UpdateInfo('0.2.0', 'https://github.com/o/r/rehlsw.exe', bytes.length, sha256Hex(bytes)));
      expect(why, UpdateFlow.failed(Updater.folderProgram));
      expect(plain.sent, isEmpty, reason: 'nothing downloaded');
      expect(File(exe).readAsStringSync(), 'runner');
      expect(File('${dir.path}/$code').readAsStringSync(), 'old code');
      expect(File('$exe.new').existsSync() || File('$exe.old').existsSync(), isFalse);
      expect(File('${dir.path}/data/user/update-state.txt').existsSync(), isFalse, reason: 'no guard state');
      expect((launched, ended), (0, 0));
    }
  });

  test('14 U22a: two Update now at once: only one installer runs', () async {
    const fs = IoFs();
    final dir = Directory('${tmp.path}/twice')..createSync();
    final exe = '${dir.path}/rehlsw.exe';
    File(exe).writeAsStringSync('old program');
    File('${dir.path}/data/app.so')..createSync(recursive: true)..writeAsStringSync('old code');
    File('${dir.path}/unins000.exe').writeAsStringSync('uninstaller');
    final bytes = utf8.encode('new installer' * 1000);
    final clock = FakeClock();
    final u = Updater(
        source: UpdateSource(updateUrl: ''), plain: FakeTransport((_) => HttpAns.bytes(200, {}, bytes)), fs: fs,
        clock: clock, program: exe, pid: pid, userAgent: 'reHLSW/0.1.0', publicKey: testPub);
    var launched = 0;
    final svc = UpdateService(
        updater: u, guard: UpdateGuard(fs: fs, dataDir: '${dir.path}/data', exe: exe, clock: clock), clock: clock,
        timers: FakeTimers(clock), current: '0.1.0', rid: 'win-x64', getSetting: (_) => '', setSetting: (_, _) {},
        gameRunning: () => false, launch: (_, _) async => launched++, exit: () {},
        holdSetup: (f, _) => HeldSetup(f, () {}));
    final info = UpdateInfo('0.2.0', 'https://github.com/o/r/rehlsw-0.2.0-setup.exe', bytes.length, sha256Hex(bytes));
    final both = await Future.wait([svc.install(info), svc.install(info)]);
    expect(both, [null, UpdateFlow.failed(UpdateFlow.installRuns)]);
    expect(File(u.setupFile).readAsBytesSync(), bytes);
    expect(launched, 1);
  });

  test('one program per data folder, requests through ipc.cmd', () async {
    final a = Instance(tmp.path), b = Instance(tmp.path);
    expect(await a.acquire(), isTrue);
    // Linux file locks (fcntl) bind a process, not a handle: there two processes exclude each other, one process twice not
    if (envVar(Platform.environment, 'MULTI_INSTANCE', 'LB_MULTI') != '1' && Platform.isWindows) expect(await b.acquire(), isFalse);
    b.hand('open Servers');
    b.hand('rm -rf /');
    final got = a.poll();
    expect(got.map((x) => x.kind), [IpcKind.open, IpcKind.front]);
    expect(File(a.cmdFile).existsSync(), isFalse);
    a.release();
    expect(await b.acquire(), isTrue);
    b.release();
  });

  test('a data folder where the lock file cannot be opened: the program runs, no hand over to nobody (X80a)', () async {
    // a read only data folder must not make a start hand over to a program that does not run and then end silently
    final dir = Directory('${tmp.path}/ro')..createSync();
    void rights(bool write) {
      if (Platform.isWindows) {
        final who = Platform.environment['USERNAME'] ?? '';
        Process.runSync('icacls', [dir.path, write ? '/remove:d' : '/deny', write ? who : '$who:(OI)(CI)(W,D,DC)']);
      } else {
        Process.runSync('chmod', [write ? '755' : '555', dir.path]);
      }
    }

    rights(false);
    addTearDown(() => rights(true));
    final a = Instance(dir.path);
    final b = Instance(dir.path);
    expect(await a.acquire(), isTrue);
    expect(a.locked, isFalse);
    expect(await b.acquire(), isTrue, reason: 'nobody holds the lock: a second start must not hand over to nobody');
    expect(() => b.hand('show'), returnsNormally);
    a.release();
  });

  test('debug log: file only in debug mode, secrets hidden (16 X43)', () {
    final log = Log(dir: '${tmp.path}/debug', debug: true, clock: FakeClock());
    final seen = <String>[];
    log.also = seen.add;
    log.hide('Dummy Pw/1');
    log.line('join -password=Dummy Pw/1');
    log.detail('detail Dummy%20Pw%2F1');
    final f = File('${tmp.path}/debug/debug.log').readAsStringSync();
    expect(f, contains('join -password=****'));
    expect(f, contains('detail ****'));
    expect(seen, ['join -password=****']);
    expect(f.contains('Dummy'), isFalse);
  });

  test('settings file round trip with .bad copy on the real file system', () {
    final st = SettingsStore(fs: const IoFs(), dir: tmp.path, errorLine: (_) {});
    File(st.path).writeAsStringSync('{ broken');
    st.load();
    st.current.set('srv.hideFake', '0');
    st.saveNow();
    expect(File('${st.path}.bad').readAsStringSync(), '{ broken');
    expect((SettingsStore(fs: const IoFs(), dir: tmp.path)..load()).current.get('srv.hideFake'), '0');
  });

  test('DPAPI round trip (Windows)', () {
    final p = Dpapi.protect(utf8.encode('dummy-secret-value'));
    expect(p, isNotNull);
    expect(utf8.decode(Dpapi.unprotect(p!)!), 'dummy-secret-value');
    final tampered = List<int>.of(p)..[p.length - 1] ^= 1;
    expect(Dpapi.unprotect(tampered), isNull);
  }, skip: Platform.isWindows ? null : 'Windows only');

  test('release tool signs a list the program reads', () {
    final payload = ReleaseManifest.payload(
        version: '0.3.0', baseUrl: 'https://github.com/o/r/releases/download/v0.3.0', files: {'win-x64': ('reHLSW.exe', [1, 2, 3])},
        notes: ReleaseManifest.readNotes('## 0.3.0\nNew Sources window.'), now: DateTime.now().toUtc());
    const head = 'EC PRIVATE' ' KEY'; // a key made in this run; the words split so no key header sits in the repository
    final pem = '-----BEGIN $head-----\n${base64.encode([0x30, 0x31, 0x02, 0x01, 0x01, 0x04, 0x20, ..._d32(testKey.d!), 0xa0, 0x0a, 0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07])}\n-----END $head-----';
    final text = ReleaseManifest.sign(payload, pem);
    final i = UpdateList.read(text,
        current: '0.2.33', rid: 'win-x64', publicKey: testPub, lastPublished: '', source: UpdateSource(updateUrl: ''));
    expect(i?.version, '0.3.0');
    expect(UpdateList.notes(text, from: '0.2.33', to: '0.3.0', publicKey: testPub).single.text, 'New Sources window.');
  });

  test('FileSecretStore.set writes atomically via temp file and preserves existing secret on failure', () {
    final fs = _FailMoveSecretFs();
    const dir = '/home/u/.config/rehlsw/secrets';
    final key = utf8.encode('0123456789abcdef0123|u');
    final store = FileSecretStore(fs: fs, dir: dir, machineKey: () => key);

    store.set(SecretNames.steamKey, 'original-secret');
    expect(store.get(SecretNames.steamKey), 'original-secret');
    expect(fs.mode('$dir/${FileSecretStore.fileName(SecretNames.steamKey)}'), 0x180);

    // Fail the rename on update: old secret stays completely intact and temp file is cleaned up.
    fs.failNextMove = true;
    store.set(SecretNames.steamKey, 'replacement-secret');
    expect(store.get(SecretNames.steamKey), 'original-secret');
    expect(fs.list(dir).where((n) => n.endsWith('.tmp')), isEmpty);
  });

  test('Instance.poll atomically claims ipc.cmd and rejects symlinks', () {
    final dir = Directory('${tmp.path}/ipc_atomic')..createSync();
    final inst = Instance(dir.path);
    inst.hand('show');
    inst.hand('open Games');
    final cmds = inst.poll();
    expect(cmds.map((c) => c.kind), [IpcKind.show, IpcKind.open]);
    expect(File(inst.cmdFile).existsSync(), isFalse);
    expect(dir.listSync().where((e) => e.path.endsWith('.tmp')), isEmpty);

    // Symlink check (skipped gracefully on unprivileged Windows without Developer Mode).
    final victim = File('${tmp.path}/victim.txt')..writeAsStringSync('keep');
    var linked = false;
    try {
      Link(inst.cmdFile).createSync(victim.path);
      linked = true;
    } on FileSystemException {
      // Symlinks unavailable without privilege on Windows.
    }
    if (linked) {
      inst.hand('quit');
      expect(inst.poll(), isEmpty);
      expect(victim.readAsStringSync(), 'keep');
    }
  });

  test('envVar and readEnvVar prefer REHLSW_* and fall back to legacy LB_*', () {
    expect(envVar({'REHLSW_DATA': '/new', 'LB_DATA': '/old'}, 'DATA'), '/new');
    expect(envVar({'REHLSW_DATA': '', 'LB_DATA': '/old'}, 'DATA'), '/old');
    expect(envVar({'LB_DATA': '/old'}, 'DATA'), '/old');
    expect(envVar({'LB_MULTI': '1'}, 'MULTI_INSTANCE', 'LB_MULTI'), '1');
    expect(envVar({'REHLSW_MULTI_INSTANCE': '0', 'LB_MULTI': '1'}, 'MULTI_INSTANCE', 'LB_MULTI'), '0');
    expect(envVar(const {}, 'DATA'), isNull);

    final map = {'REHLSW_STEAM_KEY': '', 'LB_STEAM_KEY': 'abc'};
    expect(readEnvVar((k) => map[k], 'STEAM_KEY'), 'abc');
    expect(readEnvVar((k) => {...map, 'REHLSW_STEAM_KEY': 'xyz'}[k], 'STEAM_KEY'), 'xyz');
  });
}

class _FailMoveSecretFs extends MemFs {
  bool failNextMove = false;
  @override
  void move(String from, String to, {bool overwrite = false}) {
    if (failNextMove) {
      failNextMove = false;
      throw FsError('rename failed');
    }
    super.move(from, to, overwrite: overwrite);
  }
}

List<int> _d32(BigInt d) {
  final out = List<int>.filled(32, 0);
  var x = d;
  for (var i = 31; i >= 0; i--) {
    out[i] = (x & BigInt.from(255)).toInt();
    x >>= 8;
  }
  return out;
}
