/// 02 rule 5b a probe reads on past an answer the list does not keep. A Steam/WON crossplay HLDS
/// (live answers of a ReHLDS 3.15 crossplay server) answers `details` as WON (protocol 46) and A2S_INFO as
/// Steam (48); its Half-Life (Steam) entry said no answer until a click asked again.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

Uint8List _hex(String f) {
  final s = File('test/fixtures/live/crossplay/$f.hex').readAsStringSync().trim();
  return Uint8List.fromList([for (var i = 0; i + 1 < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)]);
}

void main() {
  final cat = shippedCatalog();
  final details = [0xFF, 0xFF, 0xFF, 0xFF, ...'details'.codeUnits, 0];
  final info = [0xFF, 0xFF, 0xFF, 0xFF, ...'TSource Engine Query'.codeUnits, 0];

  Future<ServerRecord?> probe(String key) async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    // the WON answer to details first, then the Steam answer to A2S_INFO
    net.udpServer('203.0.113.20', 27020)
      ..on(details, [_hex('cs15-details')])
      ..on(info, [_hex('cs15-a2s')]);
    return clock.run(() => Queries(QueryEnv(catalog: cat, net: net, clock: clock)).probeServer(cat.byKey(key)!, '203.0.113.20', 27020));
  }

  test('a Half-Life (Steam) entry of a crossplay server takes the Steam answer', () async {
    final f = await probe('halflife_steam');
    expect(f, isNotNull, reason: 'the WON answer to details came first and ended the probe');
    expect(f!.proto, 48);
    expect(f.name, 'Berlin CS 1.5 Steam/WON Crossplay (Test)');
  });

  test('a Half-Life (WON) entry of the same server takes the WON answer', () async {
    final f = await probe('halflife_won');
    expect(f, isNotNull);
    expect(f!.proto, 46);
  });
}
