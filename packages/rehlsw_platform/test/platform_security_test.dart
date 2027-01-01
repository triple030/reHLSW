/// Platform audit: hostile language files and the installer of an update between its check and its start.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pointycastle/ecc/api.dart' as pc;
import 'package:pointycastle/ecc/curves/secp256r1.dart' as pc;
import 'package:pointycastle/ecc/ecc_base.dart' as pc;
import 'package:pointycastle/ecc/ecc_fp.dart' as pc_fp;
import 'package:rehlsw_platform/rehlsw_platform.dart';
import 'package:test/test.dart';

import 'golden/updates_adapter.dart' show testPub;

void main() {
  Placeholders of(List<String> lines) => Placeholders(Languages.parse(lines));

  test('16 X99 audit S-30 (13 S61a, 16 X5a): a language file cannot stall the program with placeholder entries', () {
    // 90 placeholders in a row made a pattern that tried every split of every text without an exact entry
    final many = '${List.filled(90, '{a}').join()}x => {a}';
    final w = Stopwatch()..start();
    final p = of([many]);
    expect(p.translate('A long untranslated sentence that ends in another letter, as most texts of the program do.'), isNull);
    expect(w.elapsedMilliseconds, lessThan(1000));
    // 500 entries that each fit almost
    final lines = [for (var i = 0; i < 500; i++) '{a}a{b}a{c}a$i! => {c}{b}{a} $i'];
    final q = of(lines);
    w.reset();
    for (var i = 0; i < 20; i++) {
      expect(q.translate('${'a' * 300}?'), isNull);
    }
    expect(w.elapsedMilliseconds, lessThan(2000));
  });

  test('16 X99 audit S-30 (13 S61a): placeholders side by side or more than four are no entry; the shipped shapes stay', () {
    expect(of(['{a}{b} servers => {a}{b} Server']).isEmpty, isTrue);
    expect(of(['{a} {b} {c} {d} {e} x => {a} {b} {c} {d} {e} y']).isEmpty, isTrue);
    final p = of([
      'Found: {name}, {map}, {players} players. => Gefunden: {name}, {map}, {players} Spieler.',
      '{n} of {n2} servers, {n3} players, {n4} bots => {n} von {n2} Servern, {n3} Spieler, {n4} Bots',
    ]);
    expect(p.translate('Found: Frag Fest, q3dm17, 5 players.'), 'Gefunden: Frag Fest, q3dm17, 5 Spieler.');
    expect(p.translate('3 of 20 servers, 7 players, 1 bots'), '3 von 20 Servern, 7 Spieler, 1 Bots');
  });

  test('16 X99 audit S-31 (13 S61): a translation carries no control or direction override characters; a name is short', () {
    final rlo = String.fromCharCode(0x202E), esc = String.fromCharCode(0x1B), rli = String.fromCharCode(0x2067);
    final d = Languages.parse(['Cancel => Ab${rlo}bre${esc}chen$rli', r'Two\nlines => Zwei\nZeilen']);
    expect(d['Cancel'], 'Abbrechen');
    expect(d['Two\nlines'], 'Zwei\nZeilen');
    expect(Languages.nameOf(['@name = ${'N' * 500}$rlo'])!.length, lessThanOrEqualTo(60));
    expect(Languages.nameOf(['@name = Deutsch${rlo}x']), 'Deutschx');
  });

  test('16 X99 audit S-32 (13 S60): a language key that is a device name reads no file', () {
    final fs = _CountFs();
    final l = Languages(fs: fs, userDir: 'C:/data/lang', shipped: const {});
    for (final k in ['con', 'NUL', 'com1', 'aux', 'x' * 80]) {
      expect(l.entries(k), isEmpty, reason: k);
    }
    expect(fs.reads, isEmpty);
    l.entries('Deutsch');
    expect(fs.reads.single, contains('Deutsch.txt'));
  });

  test('16 X62a audit S-33 (14 U22b): the installer of an update starts only as the file that was checked, held until it runs', () async {
    final tmp = Directory.systemTemp.createTempSync('rehlsw-audit-');
    addTearDown(() => tmp.deleteSync(recursive: true));
    const fs = IoFs();
    final exe = '${tmp.path}/rehlsw.exe';
    File(exe).writeAsStringSync('runner');
    File('${tmp.path}/data/app.so')
      ..createSync(recursive: true)
      ..writeAsStringSync('old code');
    File('${tmp.path}/unins000.exe').writeAsStringSync('uninstaller');
    Directory('${tmp.path}/profile').createSync();
    final bytes = utf8.encode('the installer');
    final clock = FakeClock();
    final u = Updater(
        source: UpdateSource(updateUrl: 'https://github.com/o/r/update.json'),
        plain: FakeTransport((_) => HttpAns.bytes(200, {}, bytes)),
        fs: fs,
        clock: clock,
        program: exe,
        pid: pid,
        userAgent: 'reHLSW/0.1.0',
        publicKey: testPub);
    final events = <String>[];
    var swap = true;
    UpdateService svc(SetupHold? hold) => UpdateService(
        updater: u,
        guard: UpdateGuard(fs: fs, dataDir: '${tmp.path}/profile', exe: exe, clock: clock),
        clock: clock,
        timers: FakeTimers(clock),
        current: '0.1.0',
        rid: 'win-x64',
        getSetting: (_) => '',
        setSetting: (_, _) {},
        gameRunning: () => false,
        launch: (f, a) async => events.add('launch'),
        exit: () => events.add('exit'),
        holdSetup: hold);
    final info = UpdateInfo('0.2.0', 'https://github.com/o/r/rehlsw-0.2.0-setup.exe', bytes.length, sha256Hex(bytes));
    // another program swaps the file between the download and the start: the holder sees another file
    final r = await svc((file, sha) {
      if (swap) File(file).writeAsStringSync('another program');
      final same = sha256Hex(File(file).readAsBytesSync()) == sha;
      events.add('hold:$same');
      return same ? HeldSetup(file, () => events.add('release')) : null;
    }).install(info);
    expect(r, UpdateFlow.failed(Updater.setupChanged));
    expect(events, ['hold:false'], reason: 'nothing started, the program goes on');
    expect(File('${tmp.path}/profile/update-state.txt').existsSync(), isFalse, reason: 'no guard begun for a start that did not happen');
    events.clear();
    swap = false;
    expect(await svc((file, sha) {
      events.add('hold');
      return HeldSetup(file, () => events.add('release'));
    }).install(info), isNull);
    expect(events, ['hold', 'launch', 'release', 'exit']);
  });

  test('P-256 public key rejects off-curve points and PEM parser enforces matching headers and prime256v1 OID', () {
    const spkiHead = [
      0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01,
      0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00,
    ];
    final zeroPoint = base64.encode([...spkiHead, 0x04, ...List<int>.filled(64, 0)]);
    expect(p256PublicKey(zeroPoint), isNull);
    final offCurve = base64.encode([...spkiHead, 0x04, ...List<int>.filled(31, 0), 1, ...List<int>.filled(31, 0), 1]);
    expect(p256PublicKey(offCurve), isNull);
    final outOfRange = base64.encode([...spkiHead, 0x04, ...List<int>.filled(64, 0xff)]);
    expect(p256PublicKey(outOfRange), isNull);
    expect(p256PublicKey(testPub), isNotNull);

    final key = newP256Key();
    final d = List<int>.filled(32, 0);
    var v = key.d!;
    for (var i = 31; i >= 0; i--) {
      d[i] = (v & BigInt.from(0xff)).toInt();
      v >>= 8;
    }
    const oid = [0xa0, 0x0a, 0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07];
    final validDer = base64.encode([0x30, 0x31, 0x02, 0x01, 0x01, 0x04, 0x20, ...d, ...oid]);
    final noOidDer = base64.encode([0x30, 0x25, 0x02, 0x01, 0x01, 0x04, 0x20, ...d]);
    const ecHead = 'EC PRIVATE' ' KEY';
    const pkcsHead = 'PRIVATE' ' KEY';
    expect(p256PrivateKeyFromPem('-----BEGIN $ecHead-----\n$validDer\n-----END $ecHead-----'), isNotNull);
    expect(p256PrivateKeyFromPem('-----BEGIN $pkcsHead-----\n$validDer\n-----END $ecHead-----'), isNull);
    expect(p256PrivateKeyFromPem('-----BEGIN $ecHead-----\n$validDer\n-----END $pkcsHead-----'), isNull);
    expect(p256PrivateKeyFromPem('-----BEGIN $ecHead-----\n$noOidDer\n-----END $ecHead-----'), isNull);
  });

  test('P-256 operational domain parameters match ECCurve_secp256r1 and satisfy curve invariants', () {
    final got = newP256Key().parameters! as pc.ECDomainParametersImpl;
    final ref = pc.ECCurve_secp256r1();
    final gotCurve = got.curve as pc_fp.ECCurve;
    final refCurve = ref.curve as pc_fp.ECCurve;

    expect(got.domainName, ref.domainName);
    expect(gotCurve.q, refCurve.q);
    expect(gotCurve.a!.toBigInteger(), refCurve.a!.toBigInteger());
    expect(gotCurve.b!.toBigInteger(), refCurve.b!.toBigInteger());
    expect(got.G.isInfinity, isFalse);
    expect(got.G.isCompressed, isFalse);
    expect(got.G.x!.toBigInteger(), ref.G.x!.toBigInteger());
    expect(got.G.y!.toBigInteger(), ref.G.y!.toBigInteger());
    expect(got.n, ref.n);
    expect(got.h, ref.h);

    // Verify G lies on y^2 = x^3 + a*x + b (mod p) and has order n (n * G == infinity).
    final p = gotCurve.q!;
    final a = gotCurve.a!.toBigInteger()!;
    final b = gotCurve.b!.toBigInteger()!;
    final gx = got.G.x!.toBigInteger()!;
    final gy = got.G.y!.toBigInteger()!;
    expect((gy * gy) % p, (((gx * gx) % p) * gx + a * gx + b) % p);
    expect((got.G * got.n)!.isInfinity, isTrue);

    // Independent RFC 6979 Section A.2.5 P-256 / SHA-256 known-answer vector for message "sample".
    List<int> fromHex(String hex) => [for (var i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)];
    const spkiHead = [
      0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01,
      0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00,
    ];
    final katPub = base64.encode([
      ...spkiHead,
      0x04,
      ...fromHex('60fed4ba255a9d31c961eb74c6356d68c049b8923b61fa6ce669622e60f29fb6'),
      ...fromHex('7903fe1008b8bc99a41ae9e95628bc64f2f1b20c2d7e9f5177a3c294d4462299'),
    ]);
    final katSig = Uint8List.fromList([
      ...fromHex('efd48b2aacb6a8fd1140dd9cd45e81d69d2c877b56aaf991c34d0ea84eaf3716'),
      ...fromHex('f7cb1c942d657c41d436c7a1b6e29f65f3e900dbb9aff4064dc4ab2f843acda8'),
    ]);
    final msg = utf8.encode('sample');
    expect(verifyP256(msg, katSig, katPub), isTrue);
    expect(verifyP256(utf8.encode('samplE'), katSig, katPub), isFalse);
    final flipped = Uint8List.fromList(katSig)..[0] ^= 1;
    expect(verifyP256(msg, flipped, katPub), isFalse);

    // Cross-check signing with RFC 6979 private scalar d produces the identical public key and signature.
    final katPriv = pc.ECPrivateKey(BigInt.parse('c9afa9d845ba75166b5c215767b1d6934e50c3db36e89b127b8a622b120f6721', radix: 16), ref);
    expect(p256PublicKeyBase64(katPriv), katPub);
    expect(signP256(msg, katPriv), katSig);
  });

  test('DeepLink rejects IPv4-mapped IPv6 unspecified, broadcast, and multicast addresses', () {
    for (final bad in const [
      'rehlsw://join/[::ffff:0.0.0.0]:27015',
      'rehlsw://join/[::ffff:255.255.255.255]:27015',
      'rehlsw://join/[::ffff:224.0.0.1]:27015',
      'rehlsw://join/[::ffff:239.255.255.250]:27015',
    ]) {
      expect(DeepLink.parse(bad), isNull, reason: bad);
    }
    expect(DeepLink.parse('rehlsw://join/[::ffff:203.0.113.5]:27015')?.canonical, 'rehlsw://join/[::ffff:203.0.113.5]:27015');
  });

  test('DataFolders handles backslash rooting per OS, case-insensitive protected dirs, and mkdirs fallback', () {
    final fs = MemFs()..mkdirs('/opt/app');
    final linux = DataFolders.resolve(
      dataOverride: r'\not-rooted-on-linux',
      program: '/home/u/rehlsw/rehlsw',
      profile: '/home/u/.config/rehlsw',
      fs: fs,
      pid: 1,
      windows: false,
    );
    expect(linux.data, '/home/u/rehlsw/data');
    expect(linux.portable, isTrue);

    final win = DataFolders.resolve(
      dataOverride: r'\rooted-on-windows',
      program: 'C:/Games/reHLSW/reHLSW.exe',
      profile: 'C:/Profile',
      fs: MemFs(),
      pid: 1,
      windows: true,
    );
    expect(win.data, r'\rooted-on-windows');
    expect(win.portable, isFalse);

    for (final p in const [
      r'c:\program files\rehlsw',
      r'C:\PROGRAM FILES (X86)\reHLSW',
      '/app/rehlsw',
      '/snap/rehlsw/1',
      '/sbin/rehlsw',
      '/lib/rehlsw',
      '/lib64/rehlsw',
    ]) {
      expect(DataFolders.protectedDir(p), isTrue, reason: p);
    }

    final failFs = _FailMkdirsFs();
    final fallback = DataFolders.resolve(
      dataOverride: '',
      program: '/home/u/rehlsw/rehlsw',
      profile: '/home/u/.config/rehlsw',
      fs: failFs,
      pid: 1,
      windows: false,
    );
    expect(fallback.data, '/home/u/.config/rehlsw');
    expect(fallback.portable, isFalse);
  });

  test('Languages.ensureUserFiles preserves dest when atomic replacement fails after backup', () {
    final fs = _FailOnSecondAtomicFs();
    const dest = '/d/lang/German.txt';
    fs.write(dest, utf8.encode('@version = 1\nServers => Alt\n'));
    final langs = Languages(
      fs: fs,
      userDir: '/d/lang',
      shipped: const {'German': '@version = 2\nServers => Neu\n'},
    );
    expect(() => langs.ensureUserFiles(), throwsA(isA<FsError>()));
    expect(utf8.decode(fs.read(dest)!), '@version = 1\nServers => Alt\n');
    expect(utf8.decode(fs.read('$dest.old')!), '@version = 1\nServers => Alt\n');
  });

  test('SettingsStore.saveNow passes mode 0600 into writeAtomic', () {
    final fs = _RecordAtomicModeFs();
    final store = SettingsStore(fs: fs, dir: '/d');
    store.current.language = 'German';
    store.saveNow();
    expect(fs.lastAtomicMode, 0x180);
    expect(fs.mode(store.path), 0x180);
  });

  test('IoFs and Instance refuse symlinks cleanly when symlinks are supported', () async {
    final dir = Directory.systemTemp.createTempSync('rehlsw-sym-audit-');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    const fs = IoFs();
    final victim = File('${dir.path}/victim.txt')..writeAsStringSync('keep');
    final linkFile = '${dir.path}/link.txt';
    var linksSupported = true;
    try {
      Link(linkFile).createSync(victim.path);
    } on FileSystemException {
      linksSupported = false;
    }
    if (!linksSupported) return;

    expect(fs.read(linkFile), isNull);
    expect(() => fs.setMode(linkFile, 0x180), throwsA(isA<FsError>()));
    expect(() => fs.move(linkFile, '${dir.path}/moved.txt'), throwsA(isA<FsError>()));
    final real = File('${dir.path}/real.txt')..writeAsStringSync('x');
    expect(() => fs.move(real.path, linkFile, overwrite: true), throwsA(isA<FsError>()));

    final lockDir = Directory('${dir.path}/ipc')..createSync();
    Link('${lockDir.path}/instance.lock').createSync(victim.path);
    final inst = Instance(lockDir.path);
    expect(await inst.acquire(), isFalse);
    expect(inst.locked, isFalse);
    expect(victim.readAsStringSync(), 'keep');
  });
}

class _CountFs extends MemFs {
  final List<String> reads = [];
  @override
  Uint8List? read(String path, {int max = 1 << 30}) {
    reads.add(path);
    return super.read(path, max: max);
  }
}

class _FailMkdirsFs extends MemFs {
  @override
  void mkdirs(String path) => throw FsError('cannot create');
}

class _FailOnSecondAtomicFs extends MemFs {
  int count = 0;
  @override
  void writeAtomic(String path, List<int> bytes, {int? mode}) {
    count++;
    if (count == 2) throw FsError('disk full');
    super.writeAtomic(path, bytes, mode: mode);
  }
}

class _RecordAtomicModeFs extends MemFs {
  int? lastAtomicMode;
  @override
  void writeAtomic(String path, List<int> bytes, {int? mode}) {
    lastAtomicMode = mode;
    super.writeAtomic(path, bytes, mode: mode);
  }
}
