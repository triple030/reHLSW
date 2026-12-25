// The link of a first start (core parser, the app's gate) and the link a second start hands
// over (this package's parser, ipc.cmd) read every link the same way (16 X70, X81; 07 J11): a link that works on a
// first start works when the program runs already, and a hostile one is refused by both.
import 'dart:io';
import 'dart:math';

import 'package:rehlsw_core/rehlsw_core.dart' as core;
import 'package:rehlsw_platform/rehlsw_platform.dart';
import 'package:test/test.dart';

String? _core(String s) => core.DeepLink.parse(s)?.canonical;
String? _plat(String s) => DeepLink.parse(s)?.canonical;

void main() {
  const forms = <String>[
    'rehlsw://join/203.0.113.5:27960',
    'rehlsw://join/203.0.113.5:27960?game=quake3',
    'rehlsw://server/203.0.113.5:27960?game=quake3',
    'rehlsw://join/[2001:db8::5]:27015?game=cstrike',
    'rehlsw://server/play.example.org:7777',
    'rehlsw://join/localhost:27960',
    'rehlsw://install/quake3',
    'REHLSW://JOIN/203.0.113.5:27960',
    'rehlsw://join//203.0.113.5:27960/',
  ];
  const hostile = <String>[
    'rehlsw://join/2001:db8::5:27015',
    'rehlsw://join/::1:27015',
    'rehlsw://join/999.1.1.1:27960',
    'rehlsw://join/1.2.3:27960',
    'rehlsw://join/0x7f.0.0.1:27960',
    'rehlsw://join/127.1:27960',
    'rehlsw://join/2130706433:27960',
    'rehlsw://join/203.0.113.5:27960?game=quake3&connect=evil',
    'rehlsw://join/203.0.113.5:27960?game=quake3;calc',
    'rehlsw://join/203.0.113.5:27960"+--shot=C:/x.png',
    'rehlsw://join/203.0.113.5:0',
    'rehlsw://join/203.0.113.5:65536',
    'rehlsw://join/203.0.113.5:+27960',
    'rehlsw://join/user@203.0.113.5:27960',
    'rehlsw://join:80/203.0.113.5:27960',
    'rehlsw://join/203.0.113.5:27960#frag',
    'rehlsw://install/../../windows',
    'rehlsw://install/quake3?game=x',
    'rehlsw://join/224.0.0.1:27960',
    'rehlsw://join/255.255.255.255:27960',
    'rehlsw://join/0.0.0.0:27960',
    'rehlsw://join/[ff02::1]:27960',
    'rehlsw://join/[::]:27960',
    'rehlsw://join/exa_mple.org:27960',
    'rehlsw://join/-bad.org:27960',
    'rehlsw:join/203.0.113.5:27960',
    'rehlsw:/join/203.0.113.5:27960',
  ];

  test('every documented form reads the same in both parsers and comes back as itself', () {
    for (final s in forms) {
      final a = _core(s), b = _plat(s);
      expect(a, isNotNull, reason: 'core refused $s');
      expect(b, a, reason: s);
      expect(_core(a!), a, reason: 'canonical of $s');
      expect(_plat(a), a, reason: 'canonical of $s');
    }
  });

  test('hostile forms: both parsers give the same answer (no link that works only on one path)', () {
    final differ = <String>[];
    for (final s in hostile) {
      if (_core(s) != _plat(s)) {
        differ.add('$s: core ${_core(s)} platform ${_plat(s)}');
      }
    }
    expect(differ, isEmpty, reason: differ.join('\n'));
  });

  test('random mutations of good links: both parsers agree, nothing throws, canonical is stable', () {
    final r = Random(20261202);
    const alphabet = 'rehlsw:/[]?&=#%@\\.:;"\' 0123456789abcdefABCDEF-_x\u0000\u00a0\u2028\u3000';
    final n = int.tryParse(Platform.environment['FUZZ_N'] ?? '') ?? 20000;
    final differ = <String>[];
    for (var i = 0; i < n; i++) {
      final base = forms[r.nextInt(forms.length)].split('');
      for (var k = r.nextInt(4); k >= 0; k--) {
        final at = r.nextInt(base.length + 1);
        switch (r.nextInt(3)) {
          case 0:
            base.insert(at, alphabet[r.nextInt(alphabet.length)]);
          case 1:
            if (at < base.length) base.removeAt(at);
          default:
            if (at < base.length) base[at] = alphabet[r.nextInt(alphabet.length)];
        }
      }
      final s = base.join();
      final a = _core(s), b = _plat(s);
      if (a != b && differ.length < 20) {
        differ.add('$s: core $a platform $b');
      }
      if (a != null) {
        expect(_core(a), a, reason: s);
      }
    }
    expect(differ, isEmpty, reason: differ.join('\n'));
  });
}
