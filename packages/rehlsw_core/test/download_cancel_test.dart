// A download stops on Cancel while it connects, waits or receives (08 GD8c) and after a time without data (08 G29b); the
// part file goes either way. Made-up transports only.
import 'dart:async';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

class _Net implements DownloadTransport {
  _Net(this.answer);
  final Future<DownloadResponse?> Function() answer;
  int cancels = 0;

  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) => answer();
}

ReleaseAsset _asset(int size) => ReleaseAsset(url: 'https://dl.example.test/c.zip', size: size, sha256: 'ab' * 32, name: 'c.zip');

void main() {
  test('08 GD8c Cancel stops a download that waits for data; the connection is let go and the part file removed', () async {
    final body = StreamController<List<int>>();
    late _Net net;
    net = _Net(() async => DownloadResponse(200, const {'content-length': '10'}, body.stream, cancel: () => net.cancels++));
    final fs = MemLibFs();
    final cancel = Completer<void>();
    final run = fetchToFile(Downloader(net), _asset(10), fs, '/dl/c.zip', cancel: cancel.future);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    body.add(Uint8List(3));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    cancel.complete();
    await expectLater(run.timeout(const Duration(seconds: 2)), throwsA(isA<DownloadRefused>().having((e) => e.message, 'message', 'Cancelled.')));
    expect((net.cancels, body.hasListener, fs.exists('/dl/c.zip.part')), (1, false, false));
    await body.close();
  });

  test('08 GD8c Cancel stops a download that is still connecting; its late answer is let go', () async {
    final pending = Completer<DownloadResponse?>();
    var cancelled = 0;
    final fs = MemLibFs();
    final cancel = Completer<void>();
    final run = fetchToFile(Downloader(_Net(() => pending.future)), _asset(10), fs, '/dl/c.zip', cancel: cancel.future);
    cancel.complete();
    await expectLater(run.timeout(const Duration(seconds: 2)), throwsA(isA<DownloadRefused>().having((e) => e.message, 'message', 'Cancelled.')));
    pending.complete(DownloadResponse(200, const {}, const Stream<List<int>>.empty(), cancel: () => cancelled++));
    await Future<void>.delayed(Duration.zero);
    expect((cancelled, fs.exists('/dl/c.zip.part')), (1, false));
  });

  test('08 G29b no data for the idle time stops the download with a plain reason', () async {
    final body = StreamController<List<int>>();
    final fs = MemLibFs();
    final run = fetchToFile(
      Downloader(_Net(() async => DownloadResponse(200, const {'content-length': '10'}, body.stream))),
      _asset(10),
      fs,
      '/dl/c.zip',
      idle: const Duration(milliseconds: 80),
    );
    await expectLater(
      run.timeout(const Duration(seconds: 2)),
      throwsA(isA<DownloadRefused>().having((e) => e.message, 'message', 'c.zip: no data came for 0 s. Check the connection and try again.')),
    );
    expect((body.hasListener, fs.exists('/dl/c.zip.part')), (false, false));
    expect(downloadIdle, const Duration(seconds: 60));
    await body.close();
  });

  test('08 G29b data that keeps coming is never stopped by the idle time', () async {
    final data = Uint8List.fromList(List<int>.generate(10, (i) => i));
    Stream<List<int>> slow() async* {
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 30));
        yield [data[i]];
      }
    }

    final a = ReleaseAsset(url: 'https://dl.example.test/c.zip', size: 10, sha256: sha256Hex(data), name: 'c.zip');
    final fs = MemLibFs();
    final check = await fetchToFile(Downloader(_Net(() async => DownloadResponse(200, const {'content-length': '10'}, slow()))), a, fs, '/dl/c.zip', idle: const Duration(milliseconds: 100));
    expect(check, 'SHA-256');
    expect(fs.read('/dl/c.zip', max: 20), data);
  });

  group('08 GD13 runtime installers', () {
    RedistEntry entry() => RedistEntry(
          key: 'openal',
          name: 'OpenAL',
          url: 'https://www.openal.org/downloads/oalinst.exe',
          sha256: 'ab' * 32,
          size: 10,
          signer: 'Creative Labs Inc',
          check: const ['OpenAL32.dll'],
        );

    test('08 GD8c G29b Cancel stops the download of a runtime and nothing is started; no data for the idle time stops it too', () async {
      final body = StreamController<List<int>>();
      final fs = MemLibFs();
      var started = 0;
      RedistInstaller inst() => RedistInstaller(
            fs: fs,
            downloader: Downloader(_Net(() async => DownloadResponse(200, const {'content-length': '10'}, body.stream))),
            trust: MemTrust(fs),
            start: (e, a, m) async {
              started++;
              return null;
            },
            dir: '/r',
            inflate: (b, max) => null,
          );
      final cancel = Completer<void>();
      final run = inst().run(entry(), cancel: cancel.future);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      cancel.complete();
      expect(await run.timeout(const Duration(seconds: 2)), 'Cancelled.');
      expect((started, body.hasListener), (0, false));
      await body.close();

      final quiet = StreamController<List<int>>();
      final idle = RedistInstaller(
        fs: fs,
        downloader: Downloader(_Net(() async => DownloadResponse(200, const {'content-length': '10'}, quiet.stream))),
        trust: MemTrust(fs),
        start: (e, a, m) async => null,
        dir: '/r',
        inflate: (b, max) => null,
      );
      expect(await idle.run(entry(), idle: const Duration(milliseconds: 50)).timeout(const Duration(seconds: 2)), 'oalinst.exe: no data came for 0 s. Check the connection and try again.');
      await quiet.close();
    });
  });

  test('Downloader.readAll and Downloader.range enforce idle body timeouts', () async {
    final stalledRead = StreamController<List<int>>();
    var readCancels = 0;
    final resp = DownloadResponse(200, const {}, stalledRead.stream, cancel: () => readCancels++);
    await expectLater(
      Downloader.readAll(resp, 1024, idle: const Duration(milliseconds: 60)).timeout(const Duration(seconds: 2)),
      throwsA(isA<DownloadRefused>().having((e) => e.message, 'message', contains('no data came'))),
    );
    expect(readCancels, 1);
    await stalledRead.close();

    final stalledRange = StreamController<List<int>>();
    var rangeCancels = 0;
    final net = _Net(() async => DownloadResponse(206, const {'content-length': '10'}, stalledRange.stream, cancel: () => rangeCancels++));
    final got = await Downloader(net).range('https://dl.example.test/c.zip', 0, 9, idle: const Duration(milliseconds: 60)).timeout(const Duration(seconds: 2));
    expect(got, isNull);
    expect(rangeCancels, 1);
    await stalledRange.close();
  });
}
