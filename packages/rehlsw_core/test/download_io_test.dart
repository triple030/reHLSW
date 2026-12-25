// The real download transport against a loopback server: it never asks for a packed answer, because it does not unpack
// (sizes stay bounded). GitHub packed its release JSON for the default request and the release lookup failed
// ("GitHub answered something else").
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:rehlsw_core/io.dart' show IoDownloadTransport, IoLibFs;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  test('no Accept-Encoding unless the caller sets one; the body arrives as sent', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final seen = <String?>[];
    server.listen((q) {
      final ae = q.headers.value(HttpHeaders.acceptEncodingHeader);
      seen.add(ae);
      const text = '{"tag_name":"v1"}';
      if ((ae ?? '').contains('gzip')) {
        q.response.headers.set(HttpHeaders.contentEncodingHeader, 'gzip');
        q.response.add(gzip.encode(utf8.encode(text)));
      } else {
        q.response.write(text);
      }
      q.response.close();
    });
    addTearDown(() => server.close(force: true));
    final t = IoDownloadTransport();
    final r = await t.get('http://127.0.0.1:${server.port}/x');
    final body = utf8.decode([await for (final c in r!.body) ...c]);
    expect(seen.single, isNull);
    expect(jsonDecode(body), {'tag_name': 'v1'});
    // a caller that wants the packed bytes (the list service unpacks them itself, bounded) still gets them
    final p = await t.get('http://127.0.0.1:${server.port}/x', headers: {'accept-encoding': 'gzip'});
    final packed = [await for (final c in p!.body) ...c];
    expect(seen.last, 'gzip');
    expect(utf8.decode(gzip.decode(packed)), '{"tag_name":"v1"}');
  });

  test('IoDownloadTransport cancel closes body stream and pause/resume applies backpressure', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((q) async {
      if (q.uri.path == '/hang') {
        q.response.bufferOutput = false;
        q.response.add(utf8.encode('hello'));
        await q.response.flush();
        // Keep connection open until client cancels.
        await Future<void>.delayed(const Duration(seconds: 5));
        try {
          await q.response.close();
        } on Object {
          // client closed socket
        }
      } else {
        final data = List<int>.filled(256 * 1024, 0x41);
        q.response.headers.set(HttpHeaders.contentLengthHeader, '${data.length}');
        q.response.add(data);
        await q.response.close();
      }
    });

    final t = IoDownloadTransport();

    // 1. Calling cancel() closes the response stream so await-for exits cleanly instead of hanging.
    final r1 = await t.get('http://127.0.0.1:${server.port}/hang');
    expect(r1, isNotNull);
    final chunks = <List<int>>[];
    await (() async {
      await for (final c in r1!.body) {
        chunks.add(c);
        r1.cancel?.call();
      }
    })().timeout(const Duration(seconds: 2));
    expect(chunks, isNotEmpty);

    // 2. Pausing and resuming the stream works without dropping bytes.
    final r2 = await t.get('http://127.0.0.1:${server.port}/bulk');
    expect(r2, isNotNull);
    var receivedWhilePaused = 0;
    var paused = true;
    var total = 0;
    final done = Completer<void>();
    late StreamSubscription<List<int>> sub;
    sub = r2!.body.listen(
      (c) {
        if (paused) receivedWhilePaused += c.length;
        total += c.length;
      },
      onDone: () => done.complete(),
    );
    sub.pause();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(receivedWhilePaused, 0);
    paused = false;
    sub.resume();
    await done.future.timeout(const Duration(seconds: 2));
    await sub.cancel();
    expect(total, 256 * 1024);
  });

  test('IoDownloadTransport blocks non-own hostnames resolving to loopback or private IPs (DNS rebinding SSRF)', () async {
    var accepted = 0;
    final srv = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(srv.close);
    srv.listen((s) {
      accepted++;
      s.destroy();
    });

    final t = IoDownloadTransport(
      lookup: (host) async => [InternetAddress('127.0.0.1')],
    );
    await expectLater(
      t.get('http://rebind.example.test:${srv.port}/file.zip'),
      throwsA(isA<DownloadRefused>()),
    );
    expect(accepted, 0, reason: 'no TCP connection reaches local server when DNS resolves to loopback');

    final tPrivate = IoDownloadTransport(
      lookup: (host) async => [InternetAddress('169.254.169.254')],
    );
    await expectLater(
      tPrivate.get('https://meta.example.test/latest'),
      throwsA(isA<DownloadRefused>()),
    );
  });

  test('blockedExtensions blocks added Windows script and shell extensions', () {
    for (final ext in const [
      '.jse', '.wsh', '.vb', '.chm', '.scf', '.msp', '.mst',
      '.appref-ms', '.diagcab', '.library-ms', '.search-ms', '.inf', '.py', '.pyw',
    ]) {
      expect(blockedExtensions, contains(ext));
      expect(extraNameOk('mod/payload$ext'), isFalse, reason: ext);
    }
  });

  test('StagedFiles refuses stage or undo directories escaping parent via alias', () {
    final fs = MemLibFs()..mkdirs('/games/q3');
    fs.aliases['/games/q3.part'] = '/outside/evil';
    final staged = StagedFiles(fs, '/games/q3');
    expect(
      () => staged.addFile('baseq3/test.txt', utf8.encode('hi')),
      throwsA(isA<DownloadRefused>()),
    );

    final fs2 = MemLibFs()..put('/games/q3/baseq3/a.txt', utf8.encode('old'));
    final staged2 = StagedFiles(fs2, '/games/q3')..addFile('baseq3/a.txt', utf8.encode('new'));
    fs2.aliases['/games/q3.undo'] = '/outside/undo';
    expect(() => staged2.commit(), throwsA(isA<DownloadRefused>()));
    expect(utf8.decode(fs2.read('/games/q3/baseq3/a.txt', max: 100)!), 'old');
  });

  test('IoLibFs rejects symlinks in mkdirs, openWrite, writeAtomic and unlinks in deleteTree', () {
    final tmp = Directory.systemTemp.createTempSync('rehlsw_io_symlink_');
    addTearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });
    final outsideDir = Directory('${tmp.path}/outside')..createSync();
    final outsideFile = File('${outsideDir.path}/victim.txt')..writeAsStringSync('keep');
    final linkDirPath = '${tmp.path}/linkdir';
    final linkFilePath = '${tmp.path}/linkfile.txt';
    var createdLinks = false;
    try {
      Link(linkDirPath).createSync(outsideDir.path);
      Link(linkFilePath).createSync(outsideFile.path);
      createdLinks = true;
    } on FileSystemException {
      // Unprivileged Windows without Developer Mode cannot create symlinks.
    }
    if (!createdLinks) return;

    const ioFs = IoLibFs();
    expect(() => ioFs.mkdirs('$linkDirPath/sub'), throwsA(isA<FileSystemException>()));
    expect(() => ioFs.openWrite(linkFilePath), throwsA(isA<FileSystemException>()));
    expect(() => ioFs.writeAtomic(linkFilePath, utf8.encode('pwn')), throwsA(isA<FileSystemException>()));
    expect(outsideFile.readAsStringSync(), 'keep');

    ioFs.deleteTree(linkDirPath);
    expect(FileSystemEntity.typeSync(linkDirPath, followLinks: false), FileSystemEntityType.notFound);
    expect(outsideFile.existsSync(), isTrue);
  });
}
