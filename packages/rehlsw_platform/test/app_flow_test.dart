/// App level platform steps on the fake clock: settings batching, --restart start, update looks and install, backend schedules.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_platform/rehlsw_platform.dart';
import 'package:test/test.dart';

import 'golden/updates_adapter.dart' show signedList, testPub;

const exe = 'C:/Games/reHLSW/reHLSW.exe', data = 'C:/Games/reHLSW/data/user';

class FakeLock implements InstanceLock {
  FakeLock({this.free = true});
  bool free, held = false;
  Duration? waited;
  final List<String> handed = [];
  @override
  Future<bool> acquire({Duration waitFor = Duration.zero}) async {
    waited = waitFor;
    held = free;
    return free;
  }

  @override
  void hand(String request) => handed.add(request);
  @override
  void release() => held = false;
}

void main() {
  test('settings writes are batched 700 ms after the last change; saveNow writes at once', () async {
    final clock = FakeClock();
    final timers = FakeTimers(clock);
    final fs = MemFs();
    final st = SettingsStore(fs: fs, dir: '/d', timers: timers);
    st.current.set('a', '1');
    st.saveSoon();
    await timers.advance(const Duration(milliseconds: 300));
    st.saveSoon();
    await timers.advance(const Duration(milliseconds: 300));
    st.saveSoon();
    await timers.advance(const Duration(milliseconds: 699));
    expect(fs.exists(st.path), isFalse);
    expect(st.pending, isTrue);
    await timers.advance(const Duration(milliseconds: 1));
    expect(fs.exists(st.path), isTrue);
    expect(st.pending, isFalse);
    st.current.set('b', '2');
    st.saveSoon();
    st.saveNow();
    expect(st.pending, isFalse);
    expect(((jsonDecode(utf8.decode(fs.read(st.path)!)) as Map)['Ini'] as Map)['b'], '2');
  });

  test('start arguments and the request a second start hands over', () {
    expect(StartArgs.parse(['--restart']).restart, isTrue);
    expect(StartArgs.parse(['--open', 'Servers']).request, 'open Servers');
    expect(StartArgs.parse(['--open', 'Join:#x']).request, 'show');
    expect(StartArgs.parse(['REHLSW://JOIN/203.0.113.5:27960']).request, 'link rehlsw://join/203.0.113.5:27960');
    expect(StartArgs.parse(['rehlsw://join/0.0.0.0:1']).request, 'show');
    expect(StartArgs.parse(['--quit']).request, 'quit');
  });

  group('start after an update', () {
    late MemFs fs;
    late FakeClock clock;
    late FakeTimers timers;
    late UpdateGuard guard;
    late FakeLock lock;
    late List<(String, List<String>)> launched;
    late List<(String, List<UpdateNote>)> whatsNew;
    late List<String> rolledBack;
    late List<bool> cleaned;

    StartUp make(String current) => StartUp(
          guard: guard, lock: lock, timers: timers, current: current, exe: exe, publicKey: testPub,
          launch: (e, a) async => launched.add((e, a)), cleanUp: ({bool keepOld = false}) async => cleaned.add(keepOld),
          onRolledBack: rolledBack.add, onWhatsNew: (v, n) => whatsNew.add((v, n)));

    setUp(() {
      fs = MemFs()
        ..write(exe, utf8.encode('new'))
        ..write('$exe.old', utf8.encode('old'));
      clock = FakeClock();
      timers = FakeTimers(clock);
      guard = UpdateGuard(fs: fs, dataDir: data, exe: exe, clock: clock, windows: true);
      lock = FakeLock();
      launched = [];
      whatsNew = [];
      rolledBack = [];
      cleaned = [];
      guard.begin('0.2.33', '0.3.0', signedList(notes: [
        {'version': '0.3.0', 'text': 'New Sources window.'},
      ]));
    });

    test('a second start hands its request over; --restart waits 10 s for the lock', () async {
      lock.free = false;
      expect(await make('0.3.0').begin(StartArgs.parse(['--restart', '--open', 'Games'])), StartResult.handedOver);
      expect(lock.waited, const Duration(seconds: 10));
      expect(lock.handed, ['open Games']);
    });

    test('the try confirms 10 s after the windows, then What\'s New', () async {
      final s = make('0.3.0');
      expect(await s.begin(StartArgs.parse(['--restart'])), StartResult.run);
      expect(s.kind, GuardKind.trying);
      expect(cleaned, [true]);
      s.windowsUp();
      await timers.advance(const Duration(seconds: 9));
      await timers.advance(const Duration(seconds: 1));
      expect(fs.exists('$exe.old'), isFalse);
      expect(whatsNew.single.$1, '0.3.0');
      expect(whatsNew.single.$2.single.text, 'New Sources window.');
      s.cleanEnd();
      expect(await make('0.3.0').begin(const StartArgs()), StartResult.run); // state gone: a normal start
    });

    test('a start that finds the try again puts the old program back and starts it', () async {
      await make('0.3.0').begin(const StartArgs());
      final s = make('0.3.0');
      expect(await s.begin(const StartArgs()), StartResult.restartedOld);
      expect(launched.single.$1, exe);
      expect(launched.single.$2, ['--restart']);
      expect(lock.held, isFalse);
      expect(utf8.decode(fs.read(exe)!), 'old');
      final old = make('0.2.33');
      expect(await old.begin(StartArgs.parse(['--restart'])), StartResult.run);
      expect(rolledBack, ['0.2.33']);
      expect(guard.isBad('0.3.0'), isTrue);
    });

    test('a clean end before the confirmation counts as a try', () async {
      final s = make('0.3.0');
      await s.begin(const StartArgs());
      s.windowsUp();
      await timers.advance(const Duration(seconds: 3));
      s.cleanEnd();
      await timers.advance(const Duration(seconds: 30));
      expect(utf8.decode(fs.read('$data/update-state.txt')!), contains('phase=pending'));
    });

    test('a crash while trying rolls back at once', () async {
      final s = make('0.3.0');
      await s.begin(const StartArgs());
      expect(await s.crashed(), isTrue);
      expect(launched.single.$2, ['--restart']);
      expect(utf8.decode(fs.read(exe)!), 'old');
    });

    test('What\'s New 2 s after a start in phase notes', () async {
      final s = make('0.3.0');
      await s.begin(const StartArgs());
      expect(guard.confirm('0.3.0'), isTrue);
      final n = make('0.3.0');
      await n.begin(const StartArgs());
      expect(n.kind, GuardKind.notes);
      await timers.advance(const Duration(milliseconds: 1999));
      expect(whatsNew, isEmpty);
      await timers.advance(const Duration(milliseconds: 1));
      expect(whatsNew.single.$2.single.version, '0.3.0');
    });
  });

  group('update service', () {
    late FakeClock clock;
    late FakeTimers timers;
    late MemFs fs;
    late Map<String, String> settings;
    late List<UpdateInfo> offered;
    late List<(String, List<String>)> launched;
    late int exits;
    late FakeTransport net;
    late Uint8List file;
    late List<String> listText;

    HeldSetup _noopHold(String f, String sha) => HeldSetup(f, () {});

    UpdateService make({
      bool game = false,
      String updateUrl = 'https://github.com/o/r/update.json',
      String releaseUrl = '',
      SetupHold? holdSetup,
      bool omitHold = false,
      String expectedPublisher = '',
      SetupPublisherCheck? verifyPublisher,
    }) {
      final up = Updater(
          source: UpdateSource(updateUrl: updateUrl, releaseUrl: releaseUrl), plain: net,
          fs: fs, clock: clock, program: exe, pid: 7, userAgent: 'reHLSW/0.2.33', publicKey: testPub, tempDir: 'C:/Temp');
      return UpdateService(
          updater: up, guard: UpdateGuard(fs: fs, dataDir: data, exe: exe, clock: clock, windows: true), clock: clock, timers: timers,
          current: '0.2.33', rid: 'win-x64', getSetting: (k) => settings[k] ?? '', setSetting: (k, v) => settings[k] = v,
          gameRunning: () => game, launch: (e, a) async => launched.add((e, a)), exit: () => exits++, onOffer: offered.add,
          holdSetup: omitHold ? null : (holdSetup ?? _noopHold), expectedPublisher: expectedPublisher, verifyPublisher: verifyPublisher);
    }

    setUp(() {
      clock = FakeClock();
      timers = FakeTimers(clock);
      fs = MemFs()
        ..write(exe, utf8.encode('old program'))
        ..write('C:/Games/reHLSW/data/app.so', utf8.encode('code'))
        ..write('C:/Games/reHLSW/unins000.exe', utf8.encode('uninstaller'));
      settings = {};
      offered = [];
      launched = [];
      exits = 0;
      file = Uint8List.fromList(List<int>.generate(1000, (i) => i & 255));
      listText = [
        signedList(files: {
          'win-x64': {'url': 'https://github.com/o/r/rehlsw-0.3.0-setup.exe', 'size': file.length, 'sha256': sha256Hex(file)},
        }),
      ];
      net = FakeTransport((q) => q.url.path.endsWith('update.json') ? HttpAns.bytes(200, {}, utf8.encode(listText.first)) : HttpAns.bytes(200, {}, file));
    });

    test('the automatic look runs 20 s after the start, then not before 20 h', () async {
      make().start();
      await timers.advance(const Duration(seconds: 19));
      expect(net.sent, isEmpty);
      await timers.advance(const Duration(seconds: 1));
      expect(offered.single.version, '0.3.0');
      expect(settings['update.lastCheck'], clock.now().toIso8601String());
      expect(settings['update.published'], '2026-11-20');
      await timers.advance(const Duration(hours: 19));
      expect(net.sent.length, 1);
      await timers.advance(const Duration(hours: 1, seconds: 1));
      expect(net.sent.length, 2);
    });

    test('no automatic look when switched off, while a game runs, or 20 h have not passed', () async {
      settings['update.auto'] = '0';
      make().start();
      await timers.advance(const Duration(minutes: 1));
      settings.remove('update.auto');
      make(game: true).start();
      await timers.advance(const Duration(minutes: 1));
      settings['update.lastCheck'] = clock.now().subtract(const Duration(hours: 2)).toIso8601String();
      make().start();
      await timers.advance(const Duration(minutes: 1));
      expect(net.sent, isEmpty);
    });

    test('a bad version: not offered automatically, offered with its line when the user looks', () async {
      fs.write('$data/update-bad.txt', utf8.encode('0.3.0\n'));
      final s = make();
      expect((await s.look(manual: false)).info, isNull);
      final m = await s.look(manual: true);
      expect(m.info?.version, '0.3.0');
      expect(m.badBefore, isTrue);
    });

    test('manual look texts: up to date, could not look', () async {
      listText[0] = signedList(version: '0.2.33');
      expect((await make().look(manual: true)).message, 'reHLSW 0.2.33 is up to date.');
      listText[0] = 'garbage';
      final r = await make().look(manual: true);
      expect(r.message, 'Could not look for updates: ${UpdateList.notSigned}');
    });

    test('14 U38a a look that fails by a network error says a plain sentence, the error goes to the log', () async {
      final seen = <Object>[];
      net = FakeTransport((q) async => throw const FormatException('SocketException: Connection refused (OS Error: 10061)'));
      final up = Updater(
          source: UpdateSource(updateUrl: 'https://github.com/o/r/update.json', releaseUrl: ''), plain: net,
          fs: fs, clock: clock, program: exe, pid: 7, userAgent: 'reHLSW/0.2.33', publicKey: testPub);
      final s = UpdateService(
          updater: up, guard: UpdateGuard(fs: fs, dataDir: data, exe: exe, clock: clock, windows: true), clock: clock, timers: timers,
          current: '0.2.33', rid: 'win-x64', getSetting: (k) => settings[k] ?? '', setSetting: (k, v) => settings[k] = v,
          gameRunning: () => false, launch: (e, a) async {}, exit: () {}, onError: seen.add);
      expect((await s.look(manual: true)).message, 'Could not look for updates: The update server could not be reached.');
      expect(seen.single.toString(), contains('Connection refused'));
    });

    test('empty release URL: manual look says no source with no network call (14 U38b)', () async {
      final s = make(updateUrl: '', releaseUrl: '');
      final m = await s.look(manual: true);
      expect(m.info, isNull);
      expect(m.message, 'No update source is set.');
      final a = await s.look(manual: false);
      expect(a.info, isNull);
      expect(a.message, isEmpty);
      expect(net.sent, isEmpty);
      expect(settings, isEmpty);
    });

    test('install: download setup to temp dir, guard Begin, launch installer, end', () async {
      final s = make();
      final info = (await s.look(manual: true)).info!;
      final lines = <String>[];
      expect(await s.install(info, progress: lines.add), isNull);
      expect(lines.last, 'Installing ...');
      expect(lines.first, startsWith('Downloading '));
      expect(s.updater.setupFile, matches(RegExp(r'^C:/Temp/rehlsw-updates/stage-7-[0-9a-f]{16}/rehlsw-update-setup\.exe$')));
      expect(fs.read(s.updater.setupFile), file);
      expect(fs.exists('$exe.setup.exe'), isFalse);
      expect(utf8.decode(fs.read('$data/update-state.txt')!), startsWith('phase=pending\nfrom=0.2.33\nto=0.3.0'));
      expect(fs.exists('$data/update-list.json'), isTrue);
      expect(launched.single.$1, s.updater.setupFile);
      expect(launched.single.$2, Updater.setupArgs);
      expect(exits, 1);
    });

    test('install enforces optional Authenticode publisher verification when configured', () async {
      final info = (await make().look(manual: true)).info!;
      // Missing verifier fails closed when expectedPublisher is configured.
      final noCheck = make(expectedPublisher: 'SignPath Foundation');
      expect(await noCheck.install(info), contains('Publisher signature check is not available'));
      expect(exits, 0);

      // Wrong signer is rejected before guard.begin or launch.
      final wrong = make(
        expectedPublisher: 'SignPath Foundation',
        verifyPublisher: (f, pub) => 'Signed by Untrusted, not by $pub.',
      );
      expect(await wrong.install(info), 'Update failed: Signed by Untrusted, not by SignPath Foundation.');
      expect(launched, isEmpty);
      expect(exits, 0);

      // Matching signer passes and launches while held with the canonical path returned by holdSetup.
      var heldDuringCheck = false;
      var held = false;
      String? verifiedPath;
      final ok = make(
        expectedPublisher: 'SignPath Foundation',
        holdSetup: (f, _) {
          held = true;
          return HeldSetup('$f.canonical', () => held = false);
        },
        verifyPublisher: (f, pub) {
          heldDuringCheck = held;
          verifiedPath = f;
          return pub == 'SignPath Foundation' ? null : 'wrong';
        },
      );
      expect(await ok.install(info), isNull);
      expect(heldDuringCheck, isTrue);
      expect(held, isFalse);
      expect(verifiedPath, endsWith('.canonical'));
      expect(launched.single.$1, verifiedPath);
      expect(exits, 1);

      // Missing holdSetup on Windows fails closed before launching.
      final noHold = make(omitHold: true);
      expect(await noHold.install(info), contains('Installer verification hold is not available'));
      expect(exits, 1);
    });

    test('install failures: checksum, size, setup changed', () async {
      final s = make();
      final info = (await s.look(manual: true)).info!;
      final bad = UpdateInfo(info.version, info.url, info.size, 'b' * 64, list: info.list);
      expect(await s.install(bad), 'Update failed: The checksum does not match. Nothing was changed.');
      final short = UpdateInfo(info.version, info.url, info.size + 5, info.sha256, list: info.list);
      expect(await s.install(short), 'Update failed: The download is incomplete.');
      final guarded = make(holdSetup: (_, _) => null);
      expect(await guarded.install(info), 'Update failed: ${Updater.setupChanged}');
      expect(exits, 0);
    });
    test('portable ZIP and Linux folder builds run read-only automatic checks even when canReplace is false', () async {
      for (final marker in ['C:/Games/reHLSW/data/app.so', 'C:/Games/reHLSW/lib/libapp.so']) {
        final localFs = MemFs()
          ..write(exe, utf8.encode('runner'))
          ..write(marker, utf8.encode('code'));
        final localClock = FakeClock();
        final localTimers = FakeTimers(localClock);
        final localSettings = <String, String>{};
        final localOffered = <UpdateInfo>[];
        final localNet = FakeTransport((_) => HttpAns.bytes(200, {}, utf8.encode(listText.first)));
        final up = Updater(
            source: UpdateSource(updateUrl: 'https://github.com/o/r/update.json', releaseUrl: ''), plain: localNet,
            fs: localFs, clock: localClock, program: exe, pid: 7, userAgent: 'reHLSW/0.2.33', publicKey: testPub);
        expect(up.isFolderProgram, isTrue, reason: marker);
        expect(up.canReplace, isFalse, reason: marker);
        expect(up.canCheck, isTrue, reason: marker);
        final svc = UpdateService(
            updater: up, guard: UpdateGuard(fs: localFs, dataDir: data, exe: exe, clock: localClock, windows: true), clock: localClock, timers: localTimers,
            current: '0.2.33', rid: 'win-x64', getSetting: (k) => localSettings[k] ?? '', setSetting: (k, v) => localSettings[k] = v,
            gameRunning: () => false, launch: (_, _) async {}, exit: () {}, onOffer: localOffered.add);
        svc.start();
        await localTimers.advance(const Duration(seconds: 20));
        expect(localOffered.single.version, '0.3.0', reason: marker);
        expect(await svc.install(localOffered.single), UpdateFlow.failed(Updater.folderProgram), reason: marker);
      }
    });
  });
}
