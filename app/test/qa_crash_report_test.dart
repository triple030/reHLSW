// Crash notice and What's New (14 U28a, U33a): the report
// text holds no secret, no user name, no address, reports are bounded, a crash while a new version is on trial brings
// the old one back at once, and update notes wait for their window.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/crash_report.dart';
import 'package:rehlsw/core/env.dart' show appVersion;
import 'package:rehlsw/core/error_log.dart';
import 'package:rehlsw/core/services.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart' show catalog;

const _secrets = <String>[
  'hunter2',
  'Rc0nPa55',
  'ABCDEF0123456789ABCDEF0123456789',
  'eyJhbGciOiJIUzI1NiJ9.payload.sig',
  'tok-9f8e7d',
  'S3cret!x',
  'JoinPw/1',
  'alex',
  'ALEX-PC',
  'NickName',
  '203.0.113.5',
  '2001:db8::7',
];

const _raw = '''
reHLSW 1.0.0 (windows)
Exception

FileSystemException: Cannot open file, path = 'C:\\Users\\alex\\AppData\\Roaming\\reHLSW\\settings.json'
#0 join quake3.exe +connect 203.0.113.5:27960 +password hunter2 +name NickName
#1 hl.exe -game cstrike +connect [2001:db8::7]:27015 -password=JoinPw/1
#2 rcon 203.0.113.5:27960 rcon_password "Rc0nPa55" status
#3 GET https://api.steampowered.com/IGameServersService/GetServerList/v1/?key=ABCDEF0123456789ABCDEF0123456789&filter=x
#4 Authorization: Bearer eyJhbGciOiJIUzI1NiJ9.payload.sig
#5 {"token": "tok-9f8e7d", "secret": "S3cret!x"}
#6 /home/alex/.config/rehlsw/history.json on ALEX-PC
''';

void main() {
  test('the report text holds no password, key, token, user name in a path or address (15 B81a)', () {
    final t = scrubReport(_raw, ownNames: const ['alex', 'ALEX-PC', 'NickName']);
    for (final s in _secrets) {
      expect(t.toLowerCase(), isNot(contains(s.toLowerCase())), reason: '$s left in:\n$t');
    }
    // the parts that help stay
    expect(t, contains('FileSystemException: Cannot open file'));
    expect(t, contains(r'C:\Users\[user]\AppData\Roaming\reHLSW\settings.json'));
    expect(t, contains('/home/[user]/.config/rehlsw/history.json'));
  });

  test('a secret only a log knows (a join or rcon password registered for redaction) is hidden too', () {
    String hide(String s) => s.replaceAll('Unusual Pw 42', '****');
    logRedactors.add(hide);
    addTearDown(() => logRedactors.remove(hide));
    expect(scrubReport('failed: password Unusual Pw 42 refused'), isNot(contains('Unusual Pw 42')));
  });

  test('reports: written into logs/, handed to the notice, one per signature, 5 a run, 20 kept (15 B81a)', () {
    final fs = plat.MemFs();
    var at = DateTime(2026, 12, 2, 3, 0, 0);
    final shown = <(String, String)>[];
    final c = CrashReports(fs: fs, dataDir: '/user', version: appVersion, os: 'windows', ownNames: const ['alex'], now: () => at = at.add(const Duration(seconds: 1)), onReport: (f, t) => shown.add((f, t)));
    for (var i = 0; i < 25; i++) {
      fs.files['/user/logs/reHLSW_crash_20250101-0000${i.toString().padLeft(2, '0')}.txt'] = Uint8List(1);
    }
    final st = StackTrace.current;
    final first = c.write(StateError('boom +password hunter2 at C:\\Users\\alex\\x'), st);
    expect(first, startsWith('/user/logs/reHLSW_crash_20261202-030001'));
    expect(shown.single.$1, first);
    final text = utf8.decode(fs.files[plat.MemFs.norm(first!)]!);
    expect(text, shown.single.$2);
    expect(text, isNot(contains('hunter2')));
    expect(text, isNot(contains('alex')));
    // the same error again: no second report
    expect(c.write(StateError('boom +password hunter2 at C:\\Users\\alex\\x'), st), isNull);
    // other kinds of errors (other signatures, B82): at most 5 reports a run
    for (final e in <Object>[ArgumentError('a'), const FormatException('b'), RangeError('c'), UnsupportedError('d'), UnimplementedError('e'), ConcurrentModificationError(), Exception('g')]) {
      c.write(e, null);
    }
    expect(shown, hasLength(CrashReports.maxPerRun));
    expect(fs.list('/user/logs').where((n) => n.startsWith('reHLSW_crash_')), hasLength(CrashReports.keep));
  });

  ({AppServices svc, List<(String, List<String>)> launched, List<int> exits, plat.MemFs fs}) services(String? state) {
    final fs = plat.MemFs()
      ..files['/app/rehlsw.exe'] = Uint8List.fromList(utf8.encode('new'))
      ..files['/app/rehlsw.exe.old'] = Uint8List.fromList(utf8.encode('old'));
    if (state != null) {
      fs.files['/user/update-state.txt'] = Uint8List.fromList(utf8.encode(state));
    }
    final launched = <(String, List<String>)>[];
    final exits = <int>[];
    final clock = plat.FakeClock(DateTime.utc(2026, 12, 2));
    final http = plat.FakeTransport((_) async => plat.HttpAns(404, const {}, const Stream<Uint8List>.empty()));
    final svc = AppServices(
      settings: plat.Settings(),
      catalog: catalog,
      fs: fs,
      dataDir: '/user',
      exe: '/app/rehlsw.exe',
      pid: 1,
      lock: _Lock(),
      saveSoon: () {},
      gameRunning: () => false,
      launch: (exe, args) async => launched.add((exe, args)),
      exitApp: () => exits.add(1),
      system: const plat.SystemInfo('windows', '10.0.19045', 'x64'),
      clock: clock,
      timers: plat.FakeTimers(clock),
      plainTransport: http,
    );
    return (svc: svc, launched: launched, exits: exits, fs: fs);
  }

  test('an uncaught error while the new version is on trial: the old one comes back at once, this one ends (14 U28a)', () async {
    final s = services('phase=pending\nfrom=0.0.9\nto=$appVersion\nexe=/app/rehlsw.exe\ntries=0\n');
    expect(await s.svc.startUp.begin(plat.StartArgs.parse(const [])), plat.StartResult.run);
    expect(await s.svc.uncaught(), isTrue);
    expect(utf8.decode(s.fs.files['/app/rehlsw.exe']!), 'old');
    expect(s.launched.single.$1, '/app/rehlsw.exe');
    expect(s.launched.single.$2, ['--restart']);
    expect(s.exits, [1]);
  });

  test('an uncaught error in a normal run changes nothing (14 U28a)', () async {
    final s = services(null);
    expect(await s.svc.startUp.begin(plat.StartArgs.parse(const [])), plat.StartResult.run);
    expect(await s.svc.uncaught(), isFalse);
    expect(s.launched, isEmpty);
    expect(s.exits, isEmpty);
  });

  test("update notes wait for the What's New window, then go to it once (14 U33a)", () {
    final s = services(null);
    // the start guard hands the notes before any window exists
    final seen = <String>[];
    s.svc.startUp.onWhatsNew?.call('0.2.0', const [plat.UpdateNote('0.2.0', 'New things')]);
    expect(s.svc.pendingNotes?.$1, '0.2.0');
    s.svc.whatsNewWindow = (v, notes) => seen.add('$v ${notes.single.text}');
    expect(seen, ['0.2.0 New things']);
    expect(s.svc.pendingNotes, isNull);
    s.svc.whatsNewWindow = (v, notes) => seen.add('again');
    expect(seen, hasLength(1));
  });
}

class _Lock implements plat.InstanceLock {
  @override
  Future<bool> acquire({Duration waitFor = Duration.zero}) async => true;
  @override
  void hand(String request) {}
  @override
  void release() {}
}
