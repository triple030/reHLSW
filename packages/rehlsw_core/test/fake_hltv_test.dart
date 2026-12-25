// 04 F3a (I2): an HLTV relay says so by its server type ('p'), not always by its name. Live: 4 of the 8
// Half-Life rows the slot rule marked were HLTV relays with 128 slots named like their game server ("1999-TV" on
// 63.143.56.147:27019, "OldSchool TFC ..." on 192.169.81.61:27019): real servers hidden as fake.
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'budget_test.dart' show Rig;

Uint8List hex(String h) => Uint8List.fromList([for (var i = 0; i < h.length; i += 2) int.parse(h.substring(i, i + 2), radix: 16)]);

// the "details" answer of 63.143.56.147:27019: 1999-TV, copper3, tfc, HLTV, 0/128, type p
const String hltvDetails = 'ffffffff6d36332e3134332e35362e3134373a323730313900313939392d545600636f70706572330074666300484c5456000080307077000000';

void main() {
  test('a recorded HLTV relay with 128 slots is no fake; a game server with 128 slots still is', () {
    final d = Rig.catalog.byKey('halflife_steam')!;
    final tv = Rig().q.parse(d, hex(hltvDetails), const Endpoint('63.143.56.147', 27019), 40)!;
    expect((tv.max, tv.tv), (128, true));
    final big = tv.copyWith(name: 'by Zezy CS WARCRAFT3', tv: false, host: '193.160.226.211', port: 27017, max: 128);
    final why = judgeFakes([fakeItemOf(tv), fakeItemOf(big)]);
    expect(why[0], isNull);
    expect(why[1], '128 slots (more than GoldSrc can have)');
  });

  test('the relay flag survives the cache: record json and back', () {
    final r = ServerRecord(name: 'x', game: 'Half-Life (Steam)', players: 0, max: 128, map: 'm', pingMs: 1, host: '198.51.100.1', port: 27020, proto: 48, tv: true);
    expect(r.toJson()['tv'], true);
    expect(ServerRecord(name: 'x', game: 'g', players: 0, max: 1, map: 'm', pingMs: 1, host: 'h', port: 1).toJson().containsKey('tv'), isFalse);
  });
}
