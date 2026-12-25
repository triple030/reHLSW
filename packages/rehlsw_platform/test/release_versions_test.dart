/// The release tool writes releases.txt next to update.json: the versions the intake counts (plan task 9). Throw away key only.
library;

import 'dart:convert';
import 'dart:io';

import 'package:pointycastle/export.dart' as pc;
import 'package:rehlsw_platform/rehlsw_platform.dart';
import 'package:test/test.dart';

String _pemOf(pc.ECPrivateKey key) {
  final out = List<int>.filled(32, 0);
  var x = key.d!;
  for (var i = 31; i >= 0; i--) {
    out[i] = (x & BigInt.from(255)).toInt();
    x >>= 8;
  }
  const head = 'EC PRIVATE' ' KEY';
  return '-----BEGIN $head-----\n${base64.encode([0x30, 0x31, 0x02, 0x01, 0x01, 0x04, 0x20, ...out, 0xa0, 0x0a, 0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07])}\n-----END $head-----';
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('rehlsw_rel_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<ProcessResult> release(List<String> args, String pem) =>
      Process.run(Platform.resolvedExecutable, ['run', 'bin/release.dart', ...args], environment: {'REHLSW_UPDATE_KEY': pem});

  test('manifest: releases.txt holds the new version, the notes versions and the ones before, in order', () async {
    final pem = _pemOf(newP256Key());
    final exe = File('${tmp.path}/reHLSW.exe')..writeAsBytesSync([1, 2, 3]);
    final notes = File('${tmp.path}/NOTES.txt')..writeAsStringSync('## 0.10.0\nNew.\n\n## 0.9.2\nOld.\n');
    final out = '${tmp.path}/out';
    Directory(out).createSync();
    File('$out/releases.txt').writeAsStringSync('0.2.33\nnot a version\n0.9.2\n');
    final r = await release(['manifest', '0.10.0', 'https://example.org/v0.10.0', out, 'win-x64=${exe.path}', 'notes=${notes.path}'], pem);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    expect(File('$out/releases.txt').readAsStringSync(), '0.2.33\n0.9.2\n0.10.0\n');
    expect('${r.stdout}', contains('releases.txt: 3 versions'));
  });
}
