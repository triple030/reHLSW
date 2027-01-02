import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/install.dart';
import 'package:rehlsw/core/install_worker.dart';
import 'package:rehlsw/core/library.dart' show SaveWatchFs;
import 'package:rehlsw/core/linux_runner.dart' show LinuxInstallerTrust;
import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'install_clients_test.dart' show tarOf;
import 'support.dart';

Uint8List _makePayload(int len, int seed) {
  final out = Uint8List(len);
  var x = seed;
  for (var i = 0; i < len; i++) {
    x = (x * 1103515245 + 12345) & 0x7fffffff;
    out[i] = (i & 3) == 0 ? ((x >> 16) & 0xff) : ((i ~/ 16 + seed) & 0xff);
  }
  return out;
}

Uint8List _makeZip(List<(String, List<int>, bool)> files) {
  final out = BytesBuilder(copy: false);
  final cd = BytesBuilder(copy: false);
  for (final (name, data, deflate) in files) {
    final packed = deflate ? ZLibCodec(raw: true, level: 1).encode(data) : data;
    final nb = utf8.encode(name);
    final off = out.length;
    final h = ByteData(30)
      ..setUint32(0, 0x04034b50, Endian.little)
      ..setUint16(8, deflate ? 8 : 0, Endian.little)
      ..setUint32(18, packed.length, Endian.little)
      ..setUint32(22, data.length, Endian.little)
      ..setUint16(26, nb.length, Endian.little);
    out
      ..add(h.buffer.asUint8List())
      ..add(nb)
      ..add(packed);
    final c = ByteData(46)
      ..setUint32(0, 0x02014b50, Endian.little)
      ..setUint16(10, deflate ? 8 : 0, Endian.little)
      ..setUint32(20, packed.length, Endian.little)
      ..setUint32(24, data.length, Endian.little)
      ..setUint16(28, nb.length, Endian.little)
      ..setUint32(42, off, Endian.little);
    cd
      ..add(c.buffer.asUint8List())
      ..add(nb);
  }
  final cdBytes = cd.takeBytes();
  final e = ByteData(22)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint16(8, files.length, Endian.little)
    ..setUint16(10, files.length, Endian.little)
    ..setUint32(12, cdBytes.length, Endian.little)
    ..setUint32(16, out.length, Endian.little);
  out
    ..add(cdBytes)
    ..add(e.buffer.asUint8List());
  return out.takeBytes();
}

class _RangeTransport implements DownloadTransport {
  _RangeTransport(this.routes);
  final Map<String, Uint8List> routes;

  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) async {
    final payload = routes[url];
    if (payload == null) return null;
    final range = headers['range'] ?? headers['Range'];
    if (range == null) {
      return _streamSlice(payload, 0, payload.length - 1, status: 200);
    }
    final m = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range);
    if (m == null) {
      return DownloadResponse(416, const {}, const Stream<List<int>>.empty());
    }
    return _streamSlice(payload, int.parse(m.group(1)!), int.parse(m.group(2)!), status: 206);
  }

  DownloadResponse _streamSlice(Uint8List payload, int from, int to, {required int status}) {
    final slice = Uint8List.sublistView(payload, from, to + 1);
    final headers = <String, String>{
      'content-length': '${slice.length}',
      if (status == 206) 'content-range': 'bytes $from-$to/${payload.length}',
    };
    final ctrl = StreamController<List<int>>();
    ctrl.onListen = () async {
      const step = 512 * 1024;
      for (var off = 0; off < slice.length; off += step) {
        if (ctrl.isClosed) return;
        final end = off + step > slice.length ? slice.length : off + step;
        ctrl.add(Uint8List.sublistView(slice, off, end));
        await Future<void>.delayed(Duration.zero);
      }
      if (!ctrl.isClosed) await ctrl.close();
    };
    return DownloadResponse(status, headers, ctrl.stream);
  }
}

class _EventLoopProbe {
  final Stopwatch _sw = Stopwatch();
  Timer? _timer;
  int _lastMs = 0;
  int maxGapMs = 0;
  int ticks = 0;

  void start() {
    _sw.start();
    _lastMs = 0;
    maxGapMs = 0;
    ticks = 0;
    _timer = Timer.periodic(const Duration(milliseconds: 16), (_) {
      final now = _sw.elapsedMilliseconds;
      final gap = now - _lastMs;
      if (gap > maxGapMs) maxGapMs = gap;
      _lastMs = now;
      ticks++;
    });
  }

  int stop() {
    final now = _sw.elapsedMilliseconds;
    final gap = now - _lastMs;
    if (gap > maxGapMs) maxGapMs = gap;
    _timer?.cancel();
    _timer = null;
    _sw.stop();
    return maxGapMs;
  }
}

void main() {
  final isCi = Platform.environment['CI'] == 'true';
  final maxGapLimitMs = isCi ? 1500 : 120;
  final cancelLimitMs = isCi ? 2500 : 600;

  group('Non-blocking worker isolate unpack, SHA-256 verification, and parallel merge', () {
    late Directory tmp;
    const fs = IoLibFs();

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('rehlsw_nonblocking_');
    });

    tearDown(() {
      if (tmp.existsSync()) {
        tmp.deleteSync(recursive: true);
      }
    });

    test('parallel 4-stream merge + SHA-256 keeps main event loop responsive', () async {
      final payload = _makePayload(32 * 1024 * 1024, 7);
      final sha = sha256Hex(payload);
      final asset = ReleaseAsset(
        url: 'https://cdn.example.test/par32.bin',
        size: payload.length,
        sha256: sha,
        name: 'par32.bin',
      );
      final outPath = '${tmp.path}${Platform.pathSeparator}par32.bin';
      final probe = _EventLoopProbe()..start();
      final check = await fetchToFile(
        Downloader(_RangeTransport({'https://cdn.example.test/par32.bin': payload})),
        asset,
        fs,
        outPath,
      );
      final maxGapMs = probe.stop();

      expect(check, 'SHA-256');
      expect(File(outPath).lengthSync(), payload.length);
      expect(sha256Hex(File(outPath).readAsBytesSync()), sha);
      // With worker isolate offload, 16 ms periodic ticks keep firing with low jitter.
      expect(probe.ticks, greaterThanOrEqualTo(5));
      expect(maxGapMs, lessThan(maxGapLimitMs), reason: 'main isolate event loop stalled for $maxGapMs ms');
      expect(Directory(tmp.path).listSync().map((e) => e.path).toList(), <String>[outPath]);
    });

    test('runInstall unpack + cached extra SHA-256 verify + commit stays non-blocking on main isolate', () async {
      final clientZip = _makeZip([
        ('bin/game.exe', <int>[0x4D, 0x5A, 1, 2, 3, 4], false),
        ('baseq3/pak0.pk3', _makePayload(16 * 1024 * 1024, 11), true),
        ('baseq3/pak1.pk3', _makePayload(16 * 1024 * 1024, 12), true),
      ]);
      final extraZip = _makeZip([
        ('baseq3/extra0.pk3', _makePayload(16 * 1024 * 1024, 13), true),
        ('baseq3/evil.exe', <int>[0x4D, 0x5A, 9, 9], false),
      ]);
      final clientSha = sha256Hex(clientZip);
      final extraSha = sha256Hex(extraZip);
      final clientItem = ClientItem(name: 'Client', spec: 'own:https://cdn.example.test/client.zip', required: true);
      final extraItem = ClientItem(name: 'Extra', spec: 'own:https://cdn.example.test/extra.zip', required: false, isDefault: true);
      final manifest = ClientManifest()
        ..game = 'quake3'
        ..name = 'Client'
        ..exe = 'bin/game.exe'
        ..items.addAll([clientItem, extraItem]);

      final clientAsset = ReleaseAsset(
        url: 'https://cdn.example.test/client.zip',
        size: clientZip.length,
        sha256: clientSha,
        release: 'v1',
        name: 'client.zip',
      );
      final extraAsset = ReleaseAsset(
        url: 'https://cdn.example.test/extra.zip',
        size: extraZip.length,
        sha256: extraSha,
        release: 'v1',
        name: 'extra.zip',
      );

      final userDir = '${tmp.path}${Platform.pathSeparator}user';
      final cacheDir = '$userDir${Platform.pathSeparator}cache${Platform.pathSeparator}extras';
      Directory(cacheDir).createSync(recursive: true);
      File('$cacheDir${Platform.pathSeparator}$extraSha-extra.zip').writeAsBytesSync(extraZip);

      final lib = Library(fs, userDir);
      final plan = InstallPlan(catalog.byKey('quake3')!, [manifest]);
      plan.assets[clientItem.spec] = clientAsset;
      plan.assets[extraItem.spec] = extraAsset;
      final env = InstallEnv(
        fs: fs,
        library: lib,
        downloader: Downloader(_RangeTransport({'https://cdn.example.test/client.zip': clientZip})),
        resolve: (s) async => s == clientItem.spec ? clientAsset : extraAsset,
        downloadDir: '$userDir${Platform.pathSeparator}dl',
        extraCacheDir: cacheDir,
        inflate: lanInflate,
        stream: ioChunkInflater,
        newId: () => '00000000-0000-4000-8000-000000000101',
      );
      final targetDir = '${tmp.path}${Platform.pathSeparator}q3_install';
      final job = JobState();

      final probe = _EventLoopProbe()..start();
      final entry = await runInstall(plan, targetDir, env, job);
      final maxGapMs = probe.stop();

      expect(entry, isNotNull);
      expect(job.problem, isNull);
      expect(File('$targetDir${Platform.pathSeparator}bin${Platform.pathSeparator}game.exe').existsSync(), isTrue);
      expect(File('$targetDir${Platform.pathSeparator}baseq3${Platform.pathSeparator}pak0.pk3').lengthSync(), 16 * 1024 * 1024);
      expect(File('$targetDir${Platform.pathSeparator}baseq3${Platform.pathSeparator}extra0.pk3').lengthSync(), 16 * 1024 * 1024);
      // Security guarantee preserved in worker: extras cannot install .exe files.
      expect(File('$targetDir${Platform.pathSeparator}baseq3${Platform.pathSeparator}evil.exe').existsSync(), isFalse);
      // Staging folder removed cleanly after commit.
      expect(Directory('$targetDir.part').existsSync(), isFalse);
      // Main event loop stayed responsive throughout.
      expect(probe.ticks, greaterThanOrEqualTo(10));
      expect(maxGapMs, lessThan(maxGapLimitMs), reason: 'main isolate stalled for $maxGapMs ms during install');
    });

    test('Cancel during worker unpack aborts promptly and cleans up staging and temp files', () async {
      final clientZip = _makeZip([
        ('bin/game.exe', <int>[0x4D, 0x5A, 1, 2, 3, 4], false),
        for (var i = 0; i < 6; i++) ('baseq3/pak$i.pk3', _makePayload(12 * 1024 * 1024, 30 + i), true),
      ]);
      final clientSha = sha256Hex(clientZip);
      final clientItem = ClientItem(name: 'Huge Client', spec: 'own:https://cdn.example.test/huge.zip', required: true);
      final manifest = ClientManifest()
        ..game = 'quake3'
        ..name = 'Huge Client'
        ..exe = 'bin/game.exe'
        ..items.add(clientItem);
      final clientAsset = ReleaseAsset(
        url: 'https://cdn.example.test/huge.zip',
        size: clientZip.length,
        sha256: clientSha,
        release: 'v1',
        name: 'huge.zip',
      );
      final userDir = '${tmp.path}${Platform.pathSeparator}user_cancel';
      final dlDir = '$userDir${Platform.pathSeparator}dl';
      final targetDir = '${tmp.path}${Platform.pathSeparator}q3_cancel';
      final lib = Library(fs, userDir);
      final plan = InstallPlan(catalog.byKey('quake3')!, [manifest]);
      plan.assets[clientItem.spec] = clientAsset;
      final env = InstallEnv(
        fs: fs,
        library: lib,
        downloader: Downloader(_RangeTransport({'https://cdn.example.test/huge.zip': clientZip})),
        resolve: (_) async => clientAsset,
        downloadDir: dlDir,
        inflate: lanInflate,
        stream: ioChunkInflater,
        newId: () => '00000000-0000-4000-8000-000000000102',
      );
      final job = JobState();
      final cancelSw = Stopwatch();
      var triggered = false;
      job.addListener(() {
        if (!triggered && job.status.startsWith('Unpacking')) {
          triggered = true;
          // Cancel shortly after unpack begins in the worker isolate.
          Timer(const Duration(milliseconds: 30), () {
            cancelSw.start();
            job.cancel();
          });
        }
      });

      final entry = await runInstall(plan, targetDir, env, job);
      cancelSw.stop();

      expect(triggered, isTrue);
      expect(entry, isNull);
      expect(job.problem, 'Cancelled.');
      expect(cancelSw.elapsedMilliseconds, lessThan(cancelLimitMs), reason: 'cancel took ${cancelSw.elapsedMilliseconds} ms');
      expect(Directory('$targetDir.part').existsSync(), isFalse, reason: 'staging dir must be cleaned up');
      expect(Directory(targetDir).existsSync(), isFalse, reason: 'empty target dir must be cleaned up');
      expect(
        Directory(dlDir).existsSync() ? Directory(dlDir).listSync() : const <FileSystemEntity>[],
        isEmpty,
        reason: 'temporary download archive must be deleted',
      );
    });

    test('Cancel during off-thread SHA-256 verification aborts promptly', () async {
      final path = '${tmp.path}${Platform.pathSeparator}hash64.bin';
      File(path).writeAsBytesSync(_makePayload(64 * 1024 * 1024, 99));
      final cancel = Completer<void>();
      final sw = Stopwatch();
      Timer(const Duration(milliseconds: 20), () {
        sw.start();
        cancel.complete();
      });

      await expectLater(
        verifyFileSha256OffThread(path, '0' * 64, cancel: cancel.future),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'message', 'Cancelled.')),
      );
      sw.stop();
      expect(sw.elapsedMilliseconds, lessThan(cancelLimitMs));
    });

    test('Worker unpack preserves path traversal security and tar.gz extraction', () async {
      // 1. Path traversal zip must be rejected cleanly with staging removed.
      final badZip = _makeZip([
        ('../escape.txt', utf8.encode('bad'), false),
      ]);
      final badItem = ClientItem(name: 'Bad', spec: 'own:https://cdn.example.test/bad.zip', required: true);
      final badManifest = ClientManifest()
        ..game = 'quake3'
        ..name = 'Bad'
        ..exe = 'game.exe'
        ..items.add(badItem);
      final badAsset = ReleaseAsset(
        url: 'https://cdn.example.test/bad.zip',
        size: badZip.length,
        sha256: sha256Hex(badZip),
        name: 'bad.zip',
      );
      final userDir = '${tmp.path}${Platform.pathSeparator}sec_user';
      final badTarget = '${tmp.path}${Platform.pathSeparator}sec_target';
      final badPlan = InstallPlan(catalog.byKey('quake3')!, [badManifest]);
      badPlan.assets[badItem.spec] = badAsset;
      final badJob = JobState();
      final badEntry = await runInstall(
        badPlan,
        badTarget,
        InstallEnv(
          fs: fs,
          library: Library(fs, userDir),
          downloader: Downloader(_RangeTransport({'https://cdn.example.test/bad.zip': badZip})),
          resolve: (_) async => badAsset,
          downloadDir: '$userDir${Platform.pathSeparator}dl',
          inflate: lanInflate,
          stream: ioChunkInflater,
          newId: () => '00000000-0000-4000-8000-000000000103',
        ),
        badJob,
      );
      expect(badEntry, isNull);
      expect(badJob.problem, contains('Path not safe'));
      expect(File('${tmp.path}${Platform.pathSeparator}escape.txt').existsSync(), isFalse);
      expect(Directory('$badTarget.part').existsSync(), isFalse);

      // 2. tar.gz extraction in worker isolate works and records Unix executable bits.
      final tarBytes = tarOf(<String, List<int>>{
        'bin/quake3': <int>[0x7F, 0x45, 0x4C, 0x46, 2, 1, 1, 0],
        'baseq3/cfg.txt': utf8.encode('seta r_mode 6'),
      });
      final gzBytes = Uint8List.fromList(gzip.encode(tarBytes));
      final tarItem = ClientItem(name: 'TarClient', spec: 'own:https://cdn.example.test/client.tar.gz', required: true);
      final tarManifest = ClientManifest()
        ..game = 'quake3'
        ..name = 'TarClient'
        ..exe = 'bin/quake3'
        ..items.add(tarItem);
      final tarAsset = ReleaseAsset(
        url: 'https://cdn.example.test/client.tar.gz',
        size: gzBytes.length,
        sha256: sha256Hex(gzBytes),
        name: 'client.tar.gz',
      );
      final tarTarget = '${tmp.path}${Platform.pathSeparator}tar_target';
      final tarPlan = InstallPlan(catalog.byKey('quake3')!, [tarManifest]);
      tarPlan.assets[tarItem.spec] = tarAsset;
      final tarJob = JobState();
      final tarEntry = await runInstall(
        tarPlan,
        tarTarget,
        InstallEnv(
          fs: fs,
          library: Library(fs, userDir),
          downloader: Downloader(_RangeTransport({'https://cdn.example.test/client.tar.gz': gzBytes})),
          resolve: (_) async => tarAsset,
          downloadDir: '$userDir${Platform.pathSeparator}dl',
          inflate: lanInflate,
          stream: ioChunkInflater,
          newId: () => '00000000-0000-4000-8000-000000000104',
        ),
        tarJob,
      );
      expect(tarEntry, isNotNull);
      expect(File('$tarTarget${Platform.pathSeparator}bin${Platform.pathSeparator}quake3').existsSync(), isTrue);
      expect(File('$tarTarget${Platform.pathSeparator}baseq3${Platform.pathSeparator}cfg.txt').readAsStringSync(), 'seta r_mode 6');
    });

    test('Production SaveWatchFs(IoLibFs) executes worker isolates for merge, unpack, SHA-256, and commit while keeping onSaved', () async {
      final savedEvents = <(String, bool)>[];
      final watchFs = SaveWatchFs(const IoLibFs())..onSaved = (name, ok) => savedEvents.add((name, ok));

      final clientZip = _makeZip([
        ('bin/game.exe', <int>[0x4D, 0x5A, 1, 2, 3, 4], false),
        ('baseq3/pak0.pk3', _makePayload(14 * 1024 * 1024, 41), true),
        ('baseq3/pak1.pk3', _makePayload(14 * 1024 * 1024, 42), true),
      ]);
      final extraZip = _makeZip([
        ('baseq3/extra0.pk3', _makePayload(14 * 1024 * 1024, 43), true),
      ]);
      final clientSha = sha256Hex(clientZip);
      final extraSha = sha256Hex(extraZip);
      final clientItem = ClientItem(name: 'Client', spec: 'own:https://cdn.example.test/sw_client.zip', required: true);
      final extraItem = ClientItem(name: 'Extra', spec: 'own:https://cdn.example.test/sw_extra.zip', required: false, isDefault: true);
      final manifest = ClientManifest()
        ..game = 'quake3'
        ..name = 'Client'
        ..exe = 'bin/game.exe'
        ..items.addAll([clientItem, extraItem]);
      final clientAsset = ReleaseAsset(
        url: 'https://cdn.example.test/sw_client.zip',
        size: clientZip.length,
        sha256: clientSha,
        release: 'v1',
        name: 'sw_client.zip',
      );
      final extraAsset = ReleaseAsset(
        url: 'https://cdn.example.test/sw_extra.zip',
        size: extraZip.length,
        sha256: extraSha,
        release: 'v1',
        name: 'sw_extra.zip',
      );

      final userDir = '${tmp.path}${Platform.pathSeparator}sw_user';
      final cacheDir = '$userDir${Platform.pathSeparator}cache${Platform.pathSeparator}extras';
      Directory(cacheDir).createSync(recursive: true);
      File('$cacheDir${Platform.pathSeparator}$extraSha-sw_extra.zip').writeAsBytesSync(extraZip);

      final lib = Library(watchFs, userDir);
      final plan = InstallPlan(catalog.byKey('quake3')!, [manifest]);
      plan.assets[clientItem.spec] = clientAsset;
      plan.assets[extraItem.spec] = extraAsset;
      final env = InstallEnv(
        fs: watchFs,
        library: lib,
        downloader: Downloader(_RangeTransport({'https://cdn.example.test/sw_client.zip': clientZip})),
        resolve: (s) async => s == clientItem.spec ? clientAsset : extraAsset,
        downloadDir: '$userDir${Platform.pathSeparator}dl',
        extraCacheDir: cacheDir,
        inflate: lanInflate,
        stream: ioChunkInflater,
        newId: () => '00000000-0000-4000-8000-000000000105',
      );
      final targetDir = '${tmp.path}${Platform.pathSeparator}sw_target';
      final job = JobState();

      final probe = _EventLoopProbe()..start();
      final entry = await runInstall(plan, targetDir, env, job);
      final maxGapMs = probe.stop();

      expect(entry, isNotNull);
      expect(job.problem, isNull);
      expect(File('$targetDir${Platform.pathSeparator}bin${Platform.pathSeparator}game.exe').existsSync(), isTrue);
      expect(File('$targetDir${Platform.pathSeparator}baseq3${Platform.pathSeparator}pak0.pk3').lengthSync(), 14 * 1024 * 1024);
      expect(File('$targetDir${Platform.pathSeparator}baseq3${Platform.pathSeparator}extra0.pk3').lengthSync(), 14 * 1024 * 1024);
      expect(savedEvents.any((e) => e.$1 == gameMarker && e.$2), isTrue);
      expect(savedEvents.any((e) => e.$1 == 'library.json' && e.$2), isTrue);
      expect(probe.ticks, greaterThanOrEqualTo(8));
      expect(maxGapMs, lessThan(maxGapLimitMs), reason: 'SaveWatchFs bypassed worker isolates: event loop stalled for $maxGapMs ms');
    });

    test('Worker cancel-before-spawn and cancel-during-spawn never deadlock in library_io and install_worker', () async {
      final hashPath = '${tmp.path}${Platform.pathSeparator}race_hash.bin';
      File(hashPath).writeAsBytesSync(_makePayload(16 * 1024 * 1024, 51));

      // 1. library_io: cancel already completed before spawn.
      await expectLater(
        verifyFileSha256OffThread(hashPath, '0' * 64, cancel: Future<void>.value()).timeout(const Duration(seconds: 2)),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'message', 'Cancelled.')),
      );

      // 2. library_io: cancel fired while Isolate.spawn is in flight (0 ms, 1 ms, 5 ms).
      // Timer-delayed cancel (1 ms / 5 ms) can legitimately lose the race on fast CPUs or 15.6 ms Windows timer ticks:
      // assert zero deadlocks/unexpected exits, and deterministic cancellation for 0 ms.
      for (final delayMs in const [0, 1, 5]) {
        final c = Completer<void>();
        final fut = verifyFileSha256OffThread(hashPath, '0' * 64, cancel: c.future);
        if (delayMs == 0) {
          c.complete();
        } else {
          Timer(Duration(milliseconds: delayMs), () {
            if (!c.isCompleted) c.complete();
          });
        }
        try {
          final ok = await fut.timeout(const Duration(seconds: 3));
          expect(delayMs, greaterThan(0), reason: 'synchronous 0 ms cancel must always cancel');
          expect(ok, isFalse);
        } on DownloadRefused catch (e) {
          expect(e.message, 'Cancelled.');
        }
      }

      // 3. install_worker: cancel already completed before spawn and during spawn.
      final zipPath = '${tmp.path}${Platform.pathSeparator}race_unpack.zip';
      File(zipPath).writeAsBytesSync(_makeZip([
        ('bin/game.exe', <int>[0x4D, 0x5A, 1, 2], false),
        ('baseq3/pak0.pk3', _makePayload(8 * 1024 * 1024, 52), true),
      ]));
      final targetDir = '${tmp.path}${Platform.pathSeparator}race_target';
      final item = ClientItem(name: 'Race', spec: 'own:https://cdn.example.test/race.zip', required: true);

      final stagedPre = StagedFiles(fs, targetDir);
      await expectLater(
        unpackItemInWorker(
          kind: 'zip',
          target: targetDir,
          archivePath: zipPath,
          archiveName: 'race.zip',
          item: item,
          allowPrograms: true,
          staged: stagedPre,
          cancel: Future<void>.value(),
        ).timeout(const Duration(seconds: 2)),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'message', 'Cancelled.')),
      );

      for (final delayMs in const [0, 1, 5]) {
        final staged = StagedFiles(fs, targetDir);
        final c = Completer<void>();
        final fut = unpackItemInWorker(
          kind: 'zip',
          target: targetDir,
          archivePath: zipPath,
          archiveName: 'race.zip',
          item: item,
          allowPrograms: true,
          staged: staged,
          cancel: c.future,
        );
        if (delayMs == 0) {
          c.complete();
        } else {
          Timer(Duration(milliseconds: delayMs), () {
            if (!c.isCompleted) c.complete();
          });
        }
        try {
          final res = await fut.timeout(const Duration(seconds: 3));
          expect(delayMs, greaterThan(0), reason: 'synchronous 0 ms cancel must always cancel');
          expect(res.count, greaterThan(0));
        } on DownloadRefused catch (e) {
          expect(e.message, 'Cancelled.');
        } finally {
          await deleteTreeAsync(fs, staged.stage);
        }
      }

      // 4. Deterministic mid-flight cancel triggered directly from onProgress across a multi-entry zip.
      final multiZipPath = '${tmp.path}${Platform.pathSeparator}midflight_unpack.zip';
      final multiEntries = <(String, List<int>, bool)>[
        for (var i = 0; i < 40; i++) ('baseq3/chunk_$i.pk3', _makePayload(512 * 1024, 70 + i), true),
      ];
      File(multiZipPath).writeAsBytesSync(_makeZip(multiEntries));
      final stagedMid = StagedFiles(fs, targetDir);
      final midCancel = Completer<void>();
      try {
        await expectLater(
          unpackItemInWorker(
            kind: 'zip',
            target: targetDir,
            archivePath: multiZipPath,
            archiveName: 'midflight.zip',
            item: item,
            allowPrograms: true,
            staged: stagedMid,
            cancel: midCancel.future,
            onProgress: (files, bytes) {
              if (!midCancel.isCompleted) midCancel.complete();
            },
          ).timeout(const Duration(seconds: 5)),
          throwsA(isA<DownloadRefused>().having((e) => e.message, 'message', 'Cancelled.')),
        );
      } finally {
        await deleteTreeAsync(fs, stagedMid.stage);
      }
    });

    test('LinuxInstallerTrust.holdAsync and WinInstallerTrust.holdAsync hash off-thread and preserve locks', () async {
      final path = '${tmp.path}${Platform.pathSeparator}setup_16m.bin';
      final payload = _makePayload(16 * 1024 * 1024, 61);
      final sha = sha256Hex(payload);
      File(path).writeAsBytesSync(payload);

      const linuxTrust = LinuxInstallerTrust();
      final probe = _EventLoopProbe()..start();
      final heldLinux = await linuxTrust.holdAsync(path, sha, maxBytes: 32 * 1024 * 1024);
      final gapLinux = probe.stop();
      expect(heldLinux, isNotNull);
      heldLinux!.release();
      expect(gapLinux, lessThan(maxGapLimitMs), reason: 'LinuxInstallerTrust.holdAsync stalled for $gapLinux ms');

      expect(await linuxTrust.holdAsync(path, '0' * 64, maxBytes: 32 * 1024 * 1024), isNull);
      expect(await linuxTrust.holdAsync(path, sha, maxBytes: 1024), isNull);
      await expectLater(
        linuxTrust.holdAsync(path, sha, maxBytes: 32 * 1024 * 1024, cancel: Future<void>.value()),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'message', 'Cancelled.')),
      );

      if (Platform.isWindows) {
        final winTrust = WinInstallerTrust();
        final probeWin = _EventLoopProbe()..start();
        final heldWin = await winTrust.holdAsync(path, sha, maxBytes: 32 * 1024 * 1024);
        final gapWin = probeWin.stop();
        expect(heldWin, isNotNull);
        expect(gapWin, lessThan(maxGapLimitMs), reason: 'WinInstallerTrust.holdAsync stalled for $gapWin ms');
        // Windows FILE_SHARE_READ lock prevents deletion/overwrite while held.
        expect(() => File(path).deleteSync(), throwsA(isA<FileSystemException>()));
        heldWin!.release();

        expect(await winTrust.holdAsync(path, '0' * 64, maxBytes: 32 * 1024 * 1024), isNull);
        await expectLater(
          winTrust.holdAsync(path, sha, maxBytes: 32 * 1024 * 1024, cancel: Future<void>.value()),
          throwsA(isA<DownloadRefused>().having((e) => e.message, 'message', 'Cancelled.')),
        );
        // Handle was released on cancel, so file can be deleted cleanly.
        File(path).deleteSync();
        expect(File(path).existsSync(), isFalse);
      }
    });
  });
}
