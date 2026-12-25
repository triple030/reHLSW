import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' show BZip2Encoder, XZEncoder;
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/archive_streams.dart';
import 'package:rehlsw/core/install.dart';
import 'package:rehlsw_core/io.dart' show ioChunkInflater, lanInflate;
import 'package:rehlsw_core/rehlsw_core.dart';

import 'install_test.dart' show FakeDl, sha;
import 'support.dart';

Uint8List _buildTar(List<({String name, List<int> data, int mode, int type})> entries) {
  final b = BytesBuilder();
  for (final e in entries) {
    final h = Uint8List(512);
    void put(int at, String s) => h.setRange(at, at + s.length, latin1.encode(s));
    put(0, e.name);
    put(100, e.mode.toRadixString(8).padLeft(7, '0'));
    put(124, e.data.length.toRadixString(8).padLeft(11, '0'));
    put(136, '00000000000');
    h[156] = e.type;
    put(257, 'ustar');
    put(263, '00');
    h.fillRange(148, 156, 0x20);
    final sum = h.fold<int>(0, (a, x) => a + x);
    put(148, '${sum.toRadixString(8).padLeft(6, '0')}\u0000 ');
    b
      ..add(h)
      ..add(e.data)
      ..add(Uint8List((512 - e.data.length % 512) % 512));
  }
  b.add(Uint8List(1024));
  return b.takeBytes();
}

void main() {
  test('unpackable and tarKind accept .zip, .tar, .tar.gz, .tgz, .tar.xz, .txz, .tar.bz2, .tbz2, .tbz and reject .7z, .rar, .tar.zst', () {
    for (final ok in const <String>[
      'app.zip',
      'app.tar',
      'app.tar.gz',
      'app.tgz',
      'app.tar.bz2',
      'app.tbz2',
      'app.tbz',
      'app.tar.xz',
      'app.txz',
    ]) {
      expect(unpackable(ok), isTrue, reason: ok);
    }
    for (final no in const <String>['app.7z', 'app.rar', 'app.tar.zst']) {
      expect(unpackable(no), isFalse, reason: no);
    }

    expect(tarKind('a.tar'), 'tar');
    expect(tarKind('a.tar.gz'), 'gz');
    expect(tarKind('a.tgz'), 'gz');
    expect(tarKind('a.tar.bz2'), 'bz2');
    expect(tarKind('a.tbz2'), 'bz2');
    expect(tarKind('a.tbz'), 'bz2');
    expect(tarKind('a.tar.xz'), 'xz');
    expect(tarKind('a.txz'), 'xz');
    expect(tarKind('a.zip'), isNull);
  });

  test('streaming .tar.xz install unpacks OpenTTD cleanly and marks executable', () async {
    final text = File('../data/gamedownloader/openttd.yml').readAsStringSync();
    final manifest = parseManifests(text, 'openttd.yml', 'linux').single;
    expect(manifest.windowsFallback, isFalse);
    expect(manifest.exe, 'openttd');

    final elf = <int>[0x7F, 0x45, 0x4C, 0x46, 2, 1, 1, 0];
    final tarBytes = _buildTar([
      (name: 'openttd-15.3/openttd', data: elf, mode: 0x1ED, type: 0x30),
      (name: 'openttd-15.3/README.md', data: utf8.encode('OpenTTD'), mode: 0x1A4, type: 0x30),
      (name: 'openttd-15.3/lib/link.so', data: const <int>[], mode: 0x1FF, type: 0x32),
    ]);
    final xzBytes = Uint8List.fromList(XZEncoder().encode(tarBytes));

    final fs = MemLibFs();
    final lib = Library(fs, '/user');
    final dl = FakeDl()..file('https://dl.example.test/openttd.tar.xz', xzBytes);
    final plan = InstallPlan(catalog.byKey('openttd')!, [manifest])..ticked.clear();
    final runnable = <String>[];
    final env = InstallEnv(
      fs: fs,
      library: lib,
      downloader: Downloader(dl),
      resolve: (s) async => ReleaseAsset(
        url: 'https://dl.example.test/openttd.tar.xz',
        size: xzBytes.length,
        sha256: sha(xzBytes),
        release: '15.3',
        name: 'openttd-15.3-linux-generic-amd64.tar.xz',
      ),
      downloadDir: '/user/downloads',
      inflate: lanInflate,
      stream: ioChunkInflater,
      tarDecoders: appTarDecoders,
      newId: () => '00000000-0000-4000-8000-000000000201',
      runnable: runnable.add,
    );
    final job = JobState();
    final g = await runInstall(plan, '/games/OpenTTD', env, job);
    expect(job.problem, isNull, reason: job.text);
    expect(g, isNotNull);
    expect(g!.exePath, '/games/OpenTTD/openttd');
    expect(fs.read('/games/OpenTTD/openttd', max: 64), elf);
    expect(utf8.decode(fs.read('/games/OpenTTD/README.md', max: 64)!), 'OpenTTD');
    expect(fs.exists('/games/OpenTTD/lib/link.so'), isFalse, reason: 'symlinks must never be created');
    expect(runnable, ['/games/OpenTTD/openttd']);
  });

  test('streaming .tar.bz2 install preserves execute bits on wrapper script and nested sub-binaries', () async {
    final text = File('../data/gamedownloader/redeclipse.yml').readAsStringSync();
    final manifest = parseManifests(text, 'redeclipse.yml', 'linux').single;
    expect(manifest.windowsFallback, isFalse);
    expect(manifest.exe, 'redeclipse.sh');

    final elf = <int>[0x7F, 0x45, 0x4C, 0x46, 2, 1, 1, 0];
    final script = utf8.encode('#!/bin/sh\nexec ./bin/amd64/redeclipse_linux "\$@"\n');
    final tarBytes = _buildTar([
      (name: 'redeclipse-2.0.0/redeclipse.sh', data: script, mode: 0x1ED, type: 0x30),
      (name: 'redeclipse-2.0.0/bin/amd64/redeclipse_linux', data: elf, mode: 0x1ED, type: 0x30),
      (name: 'redeclipse-2.0.0/config/stdlib.cfg', data: utf8.encode('// cfg'), mode: 0x1A4, type: 0x30),
    ]);
    final bz2Bytes = Uint8List.fromList(BZip2Encoder().encode(tarBytes));

    final fs = MemLibFs();
    final lib = Library(fs, '/user');
    final dl = FakeDl()..file('https://dl.example.test/redeclipse.tar.bz2', bz2Bytes);
    final plan = InstallPlan(catalog.byKey('redeclipse')!, [manifest])..ticked.clear();
    final runnable = <String>[];
    final env = InstallEnv(
      fs: fs,
      library: lib,
      downloader: Downloader(dl),
      resolve: (s) async => ReleaseAsset(
        url: 'https://dl.example.test/redeclipse.tar.bz2',
        size: bz2Bytes.length,
        sha256: sha(bz2Bytes),
        release: 'v2.0.0',
        name: 'redeclipse_2.0.0_nix.tar.bz2',
      ),
      downloadDir: '/user/downloads',
      inflate: lanInflate,
      stream: ioChunkInflater,
      tarDecoders: appTarDecoders,
      newId: () => '00000000-0000-4000-8000-000000000202',
      runnable: runnable.add,
    );
    final job = JobState();
    final g = await runInstall(plan, '/games/RedEclipse', env, job);
    expect(job.problem, isNull, reason: job.text);
    expect(g, isNotNull);
    expect(g!.exePath, '/games/RedEclipse/redeclipse.sh');
    expect(g.workingDirectory, '/games/RedEclipse');
    expect(fs.read('/games/RedEclipse/bin/amd64/redeclipse_linux', max: 64), elf);
    expect(
      runnable,
      unorderedEquals(<String>[
        '/games/RedEclipse/redeclipse.sh',
        '/games/RedEclipse/bin/amd64/redeclipse_linux',
      ]),
    );
  });

  test('path traversal, stream cap, and corrupt payloads in .tar.xz and .tar.bz2 raise DownloadRefused cleanly', () {
    final item = ClientItem(name: 'TestArchive', required: true);

    for (final (comp, encode) in <(TarCompression, List<int> Function(List<int>))>[
      (TarCompression.bz2, (raw) => BZip2Encoder().encode(raw)),
      (TarCompression.xz, (raw) => XZEncoder().encode(raw)),
    ]) {
      // Path traversal
      final badTar = _buildTar([
        (name: 'ok.txt', data: [1, 2], mode: 0x1A4, type: 0x30),
        (name: '../escape.sh', data: [3, 4], mode: 0x1ED, type: 0x30),
      ]);
      final badPacked = Uint8List.fromList(encode(badTar));
      final fs1 = MemLibFs();
      final st1 = StagedFiles(fs1, '/games/Test');
      expect(
        () => st1.addTarSource(BytesSource(badPacked), item, compression: comp, decoders: appTarDecoders, allowPrograms: true),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'message', contains('Path not safe'))),
        reason: '$comp traversal',
      );
      st1.abort();
      expect(fs1.fileData.keys.where((k) => k.contains('escape')), isEmpty);

      // Stream bomb cap preserves DownloadRefused (not swallowed by archive ChunkedSink)
      final bombTar = _buildTar([
        (name: 'huge.bin', data: Uint8List(256 * 1024), mode: 0x1A4, type: 0x30),
      ]);
      final bombPacked = Uint8List.fromList(encode(bombTar));
      final st2 = StagedFiles(MemLibFs(), '/games/Bomb');
      expect(
        () => st2.addTarSource(
          BytesSource(bombPacked),
          item,
          compression: comp,
          decoders: appTarDecoders,
          allowPrograms: true,
          maxStream: 64 * 1024,
        ),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'message', contains('more than allowed'))),
        reason: '$comp maxStream',
      );

      // Corrupt compressed payload
      final goodTar = _buildTar([(name: 'a.txt', data: List<int>.filled(4096, 65), mode: 0x1A4, type: 0x30)]);
      final corrupt = Uint8List.fromList(encode(goodTar));
      for (var i = 10; i < corrupt.length - 4; i++) {
        corrupt[i] ^= 0xFF;
      }
      final st3 = StagedFiles(MemLibFs(), '/games/Corrupt');
      expect(
        () => st3.addTarSource(BytesSource(corrupt), item, compression: comp, decoders: appTarDecoders, allowPrograms: true),
        throwsA(isA<DownloadRefused>()),
        reason: '$comp corrupt',
      );
    }
  });
}
