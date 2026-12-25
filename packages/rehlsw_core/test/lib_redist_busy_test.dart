import 'dart:async';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  test('08 GD13: a runtime that is being installed is not installed a second time at once', () async {
    final data = Uint8List.fromList(List<int>.generate(10, (i) => i));
    final e = RedistEntry(
      key: 'openal',
      name: 'OpenAL',
      url: 'https://www.openal.org/downloads/oalinst.exe',
      sha256: sha256Hex(data),
      size: 10,
      signer: 'Creative Labs Inc',
      check: const ['OpenAL32.dll'],
      unpack: 'setup.exe',
    );
    final fs = MemLibFs()..writeAtomic('/r/openal-oalinst.exe', data);
    final trust = MemTrust(fs, signers: {'/r/openal-oalinst.exe': 'Creative Labs Inc', '/r/openal-files/setup.exe': 'Creative Labs Inc'});
    final gate = Completer<void>();
    var starts = 0;
    RedistInstaller inst() => RedistInstaller(
          fs: fs,
          downloader: Downloader(_NoNet()),
          trust: trust,
          start: (exe, args, wait) async {
            starts++;
            if (args.startsWith('/Q')) {
              fs.writeAtomic('/r/openal-files/setup.exe', data);
              await gate.future.timeout(const Duration(milliseconds: 300), onTimeout: () {});
            }
            return null;
          },
          dir: '/r',
          inflate: (b, max) => null,
        );
    final first = inst().run(e);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final second = await inst().run(e);
    expect(second, isNotNull);
    expect(starts, 1, reason: 'the second run starts nothing');
    expect(fs.exists('/r/openal-files/setup.exe'), isTrue, reason: 'the first one keeps its unpacked files');
    gate.complete();
    expect(await first, isNull);
    // and afterwards it can run again
    expect(await inst().run(e), isNull);
  });
}

class _NoNet implements DownloadTransport {
  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) async => null;
}
