/// Xonotic (DarkPlaces) rows (02 rules 34, 35b; public servers): no g_gametype, the game type and
/// version are the first fields of qcstatus; every server would show Free For All, autobuild versions none.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

void main() {
  final cat = shippedCatalog();
  final d = cat.byKey('xonotic')!;
  final q3 = Queries(QueryEnv(catalog: cat, net: FakeNetwork(FakeClock()), clock: FakeClock())).families.byName('q3')!;
  ServerRecord? parse(String qc) => q3.parse(
      d,
      Uint8List.fromList([0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('statusResponse\n\\gamename\\Xonotic\\protocol\\3\\sv_maxclients\\16\\mapname\\boil\\hostname\\QA\\qcstatus\\$qc\n')]),
      const Endpoint('203.0.113.40', 26000),
      20);

  test('game type and version from qcstatus (public answers)', () {
    for (final (qc, mode, ver) in const [
      ('dm:0.8.6:P0:S16:F5:TINVALID:MXonotic::score!!', 'Deathmatch', '0.8.6 (P3)'),
      ('dm:0.8.6autobuild:P1:S16:F5:TINVALID:MInstaGib::score!!', 'Deathmatch', '0.8.6 (P3)'),
      ('ctf:0.8.6:P0:S16:F5:MXonotic::score!!', 'Capture the Flag', '0.8.6 (P3)'),
      ('ca:0.8.5:P0:S16:F5:MXonotic::score!!', 'Clan Arena', '0.8.5 (P3)'),
      ('xyz:git:P0:S16', 'xyz', 'P3'),
    ]) {
      final f = parse(qc)!;
      expect(f.mode, mode, reason: qc);
      expect(f.version, ver, reason: qc);
    }
  });
}
