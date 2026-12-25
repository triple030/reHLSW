/// Hostile inputs for every parser of foreign data the platform owns (16 X5, X7): no exception but the refusal, no stall, bounds hold.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:rehlsw_platform/rehlsw_platform.dart';
import 'package:test/test.dart';

import 'golden/updates_adapter.dart' show signedList, testKey, testPub;

final Random rnd = Random(20261127);
const int rounds = 4000;
const int stallMs = 250;

String randomText(int max) {
  final n = rnd.nextInt(max + 1);
  final pool = [0, 0x0A, 0x22, 0x5C, 0x7B, 0x7D, 0x5B, 0x5D, 0x3A, 0x2C, 0x202E, 0xD83D, 0xDC4D, 0xFFFF, 0x00E9, 0x41, 0x31, 0x2E];
  return String.fromCharCodes(List.generate(n, (_) => rnd.nextBool() ? pool[rnd.nextInt(pool.length)] : rnd.nextInt(0x10000)));
}

/// A valid text with random bytes changed, cut, repeated or a JSON piece put in.
String mutate(String s) {
  final b = s.codeUnits.toList();
  switch (rnd.nextInt(6)) {
    case 0:
      for (var k = 0; k < 1 + rnd.nextInt(8) && b.isNotEmpty; k++) {
        b[rnd.nextInt(b.length)] = rnd.nextInt(0x80);
      }
    case 1:
      return s.substring(0, rnd.nextInt(s.length + 1));
    case 2:
      final at = rnd.nextInt(s.length + 1);
      return s.substring(0, at) + ['[', '{', '"', '\\', 'null', '1e999', '-0', '[[[[[[[[[[', '{"a":' * 20][rnd.nextInt(9)] + s.substring(at);
    case 3:
      return s * (1 + rnd.nextInt(3));
    case 4:
      return randomText(400);
  }
  return String.fromCharCodes(b);
}

/// Runs [f] and fails on anything but a refusal, or a stall over 250 ms.
void hold(String what, void Function() f) {
  final sw = Stopwatch()..start();
  try {
    f();
  } on DataError {
    // refused: fine
  }
  if (sw.elapsedMilliseconds > stallMs) fail('$what stalled ${sw.elapsedMilliseconds} ms');
}

Future<void> holdAsync(String what, Future<Object?> Function() f) async {
  final sw = Stopwatch()..start();
  try {
    await f();
  } on DataError {
    // refused: fine
  }
  if (sw.elapsedMilliseconds > stallMs) fail('$what stalled ${sw.elapsedMilliseconds} ms');
}

String envelope(String payload) => jsonEncode({'payload': base64.encode(utf8.encode(payload)), 'sig': base64.encode(signP256(utf8.encode(payload), testKey))});

void main() {
  final src = UpdateSource(updateUrl: '');

  test('update list: mutated envelopes and signed hostile payloads', () {
    final good = signedList();
    final payload = utf8.decode(base64.decode((jsonDecode(good) as Map)['payload'] as String));
    for (var n = 0; n < rounds; n++) {
      final text = n.isEven ? mutate(good) : envelope(mutate(payload));
      hold('update list', () {
        final i = UpdateList.read(text, current: '0.2.33', rid: 'win-x64', publicKey: testPub, lastPublished: '', source: src);
        if (i != null) {
          expect(i.size, inInclusiveRange(1, UpdateList.maxFile));
          expect(i.sha256, matches(RegExp(r'^[0-9a-f]{64}$')));
          expect(src.hostAllowed(i.url), isTrue);
        }
      });
      hold('notes', () {
        for (final x in UpdateList.notes(text, from: '0.0.1', to: '9.9.9', publicKey: testPub)) {
          expect(x.text.length, lessThanOrEqualTo(UpdateList.maxNoteText));
          expect('\n'.allMatches(x.text).length, lessThan(UpdateList.maxNoteLines));
        }
      });
    }
    // deep nesting and huge texts are refused before any work
    hold('deep', () => UpdateList.read('{"payload":${'[' * 100000}', current: '0.2.33', rid: 'win-x64', publicKey: testPub, lastPublished: '', source: src));
    hold('deep payload', () => UpdateList.read(envelope('{"schema":1,"x":${'[' * 20000}${']' * 20000}}'),
        current: '0.2.33', rid: 'win-x64', publicKey: testPub, lastPublished: '', source: src));
    hold('notes many', () {
      final many = [for (var k = 0; k < 5000; k++) {'version': '0.3.$k', 'text': 'x' * 50}];
      expect(() => UpdateList.notes(signedList(notes: many), from: '0.0.1', to: '9.9.9', publicKey: testPub), throwsA(isA<DataError>()));
    });
  });

  test('update guard: hostile state and bad files', () async {
    for (var n = 0; n < rounds ~/ 4; n++) {
      final fs = MemFs()
        ..write('C:/x/reHLSW.exe', [1])
        ..write('C:/x/reHLSW.exe.old', [2]);
      final state = mutate('phase=trying\nfrom=0.2.33\nto=0.3.0\nexe=C:/x/reHLSW.exe\ntries=1\n');
      fs.write('C:/d/update-state.txt', utf8.encode(state));
      fs.write('C:/d/update-bad.txt', utf8.encode(mutate('0.3.0\n0.3.1\n')));
      final g = UpdateGuard(fs: fs, dataDir: 'C:/d', exe: 'C:/x/reHLSW.exe', clock: FakeClock(), windows: true);
      await holdAsync('guard', () async {
        await g.atStart('0.3.0');
        g.isBad('0.3.0');
        return g.takeNotes('0.3.0');
      });
    }
  });

  test('crash texts, links, IPC lines', () {
    for (var n = 0; n < rounds; n++) {
      hold('crash', () {
        final t = randomText(3000);
        expect(CrashUpload.signature(t).length, lessThanOrEqualTo(300));
        expect(CrashUpload.scrub(t).length, lessThanOrEqualTo(CrashUpload.maxChars));
      });
      hold('link', () {
        final l = DeepLink.parse('rehlsw://${mutate('join/203.0.113.5:27960?game=q3')}');
        if (l != null) expect(DeepLink.parse(l.canonical)?.canonical, l.canonical);
      });
      hold('ipc', () => IpcCommand.read(mutate('show\nopen Servers\nlink rehlsw://join/203.0.113.5:27960\nquit\n')));
      hold('text', () => expect(cleanText(randomText(5000), 300).length, lessThanOrEqualTo(300)));
      hold('int', () => textInt(randomText(30)));
    }
    hold('crash big', () => expect(CrashUpload.scrub('\u0416' * 200000).length, lessThanOrEqualTo(CrashUpload.maxChars)));
  });

  test('settings, old client.json, language files', () {
    final fs = MemFs();
    final st = SettingsStore(fs: fs, dir: '/d', errorLine: (_) {});
    final good = jsonEncode(Settings().toJson());
    for (var n = 0; n < rounds ~/ 2; n++) {
      fs.write(st.path, utf8.encode(mutate(good)));
      hold('settings', () {
        final s = st.load();
        expect(s.zoomStep, inInclusiveRange(s.chatFont.range.min, s.chatFont.range.max));
        expect(s.ini.length, lessThanOrEqualTo(Settings.maxIni));
      });
      hold('language', () {
        final m = Languages.parse(const LineSplitter().convert(mutate('Servers => Server\nTwo\\nlines => Zwei\\nZeilen\n')));
        for (final e in m.entries) {
          expect(e.key.length, lessThan(Languages.maxKey));
          expect(e.value.length, lessThan(Languages.maxText));
        }
      });
      hold('geometry', () => Geometry.read(mutate('100,80,900,600'), const [Rect(0, 0, 1920, 1040)], minW: 640, minH: 400));
    }
    // a 5 MB settings file is refused before reading
    fs.write(st.path, Uint8List(5 << 20));
    hold('settings big', st.load);
  });
}
