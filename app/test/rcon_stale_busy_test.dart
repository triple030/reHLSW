// 12 R18d, R18e: a step of a link left behind ends without freeing the busy state of the next attempt.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/rcon.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'rcon_band_test.dart' show FakeRcon;
import 'support.dart';

ListRow _row(String name, String host) => ListRow(rec(name, host, 27960, game: 'Quake 3 Arena'), query: Endpoint(host, 27960));

class _Held extends FakeRcon {
  _Held() : super('secret', 'Q3');
  Completer<void>? mapsHold, connectHold;

  @override
  Future<String> connect() async {
    await connectHold?.future;
    return super.connect();
  }

  @override
  Future<List<(String, String)>> mapFiles() async {
    await mapsHold?.future;
    return super.mapFiles();
  }
}

void main() {
  test('12 R18d a late end of the old link leaves the next connect busy, so a second Connect starts nothing', () async {
    final links = <String, _Held>{};
    var opened = 0;
    final c = RconController(
      catalog: catalog,
      store: MemStore(),
      open: (host, port, pw, set, {user = ''}) {
        opened++;
        final l = _Held();
        if (host.endsWith('.2')) {
          l.connectHold = Completer<void>();
        }
        return links[host] = l;
      },
    );
    c
      ..follow(_row('A', '198.51.100.1'))
      ..password = 'secret';
    await c.connect();
    links['198.51.100.1']!.mapsHold = Completer<void>();
    final maps = c.loadMaps();
    await pumpEventQueue();
    expect(c.busy, isTrue);
    c.follow(_row('B', '198.51.100.2'));
    c.password = 'secret';
    // B is slow to answer
    final before = opened;
    unawaited(c.connect());
    expect(opened, before + 1);
    expect(c.busy, isTrue);
    links['198.51.100.1']!.mapsHold!.complete();
    await maps;
    expect(c.busy, isTrue, reason: 'B is still connecting');
    await c.connect();
    expect(opened, before + 1, reason: 'no second attempt');
    links['198.51.100.2']!.connectHold!.complete();
    await pumpEventQueue();
  });
}
