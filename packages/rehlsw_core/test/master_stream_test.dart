// 03 rule 11b every master answer of a source goes to the queries as it arrives, not after the last one.
// Measured live without it: Quake 3 first row after 20 s, Medal of Honor: Allied Assault after 66 s (5 s gate per master).
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'dart:convert';
import 'dart:typed_data';

import 'budget_test.dart' show Rig, dpm, q3;

/// A dpmaster answer that lists [eps].
List<int> dpAnswer(List<Endpoint> eps) {
  final b = BytesBuilder()..add([0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('getserversResponse')]);
  for (final e in eps) {
    b.add([0x5C, ...e.host.split('.').map(int.parse), e.port >> 8, e.port & 0xFF]);
  }
  b.add([0x5C, 0x45, 0x4F, 0x54, 0, 0, 0]);
  return b.takeBytes();
}

void main() {
  test('two requests at one master: the rows of the first answer are asked before the second is sent', () async {
    final r = Rig();
    final eps = [for (var i = 0; i < 10; i++) Endpoint('9.9.${i + 10}.1', 27960)];
    r.fake.names['master.example.org'] = '198.51.100.1';
    dpm(r.fake, '198.51.100.1', eps);
    for (final e in eps) {
      q3(r.fake, e.host, e.port);
    }
    final d = r.game('Quake 3 Arena').copyWith(onlineSource: 'dp:master.example.org/27950/68,master.example.org/27950/71');
    final found = <int>[];
    final listed = <int>[];
    final res = await r.clock.run(() => InternetLists(r.env).list(d,
        listed: (rows) => listed.add(r.clock.nowMs()), found: (f) => found.add(r.clock.nowMs())));
    expect(res.rows.length, 10);
    // the master gate keeps the second request 5 s after the first (03 rule 66)
    expect(r.clock.nowMs(), greaterThanOrEqualTo(5000));
    expect(listed.first, lessThan(5000));
    expect(found.length, 10);
    expect(found.first, lessThan(5000));
  });

  test('nothing listed: the note of the source', () async {
    final r = Rig();
    final d = r.game('Quake 3 Arena').copyWith(onlineSource: 'dp:master.example.org/27950/68');
    final res = await r.clock.run(() => InternetLists(r.env).list(d));
    expect(res.rows, isEmpty);
    expect(res.note, 'No master server answered.');
  });

  // 03 rule 11b
  group('streamed master answers', () {
    final a = [for (var i = 0; i < 8; i++) Endpoint('9.9.${i + 10}.1', 27960)];
    final b = [...a.take(3), for (var i = 0; i < 5; i++) Endpoint('9.8.${i + 10}.1', 27960)];
    Rig rig() {
      final r = Rig();
      r.fake.names['master.example.org'] = '198.51.100.1';
      r.fake.udpServer('198.51.100.1', 27950)
        ..onPrefix([0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('getservers 68 ')], [dpAnswer(a)])
        ..onPrefix([0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('getservers 71 ')], [dpAnswer(b)]);
      for (final e in {...a, ...b}) {
        q3(r.fake, e.host, e.port);
      }
      return r;
    }

    test('a server two masters list is asked once, shown once; the later answer after the first pass is asked too', () async {
      final r = rig();
      final d = r.game('Quake 3 Arena').copyWith(onlineSource: 'dp:master.example.org/27950/68,master.example.org/27950/71');
      final found = <String>[], listed = <String>[];
      final status = <String>[];
      final progress = <(int, int)>[];
      final passEnds = <int>[];
      final res = await r.clock.run(() => InternetLists(r.env).list(d,
          status: status.add,
          progress: (x, y) => progress.add((x, y)),
          listed: (rows) => listed.addAll([for (final f in rows) '${f.host}:${f.port}']),
          found: (f) {
            found.add('${f.host}:${f.port}');
            passEnds.add(r.clock.nowMs());
          }));
      expect(res.rows.length, 13);
      expect(res.rows.map((f) => '${f.host}:${f.port}').toSet().length, 13);
      expect(found.length, 13);
      expect(found.toSet().length, 13);
      expect(listed.length, 13);
      expect(listed.toSet().length, 13);
      // every server one getstatus or getinfo round, none twice for the second list
      for (final e in a.take(3)) {
        expect(r.fake.udpServer(e.host, e.port).got.length, lessThanOrEqualTo(2), reason: '$e asked again');
      }
      // the first pass ended before the second answer (5 s gate) came; its 5 new servers were asked after
      expect(passEnds.where((t) => t < 5000).length, 8);
      expect(passEnds.where((t) => t >= 5000).length, 5);
      // the count never goes back and never passes the listed servers
      for (var i = 1; i < progress.length; i++) {
        expect(progress[i].$1, greaterThanOrEqualTo(progress[i - 1].$1));
        expect(progress[i].$2, lessThanOrEqualTo(progress[i].$1));
      }
      expect(progress.last, (13, 13));
      expect(status.where((t) => t.startsWith('Asking') && t.endsWith('servers')), containsAllInOrder(['Asking 8 servers', 'Asking 13 servers']));
    });

    test('a master that never answers: the rows of the other one stream and the scan ends with them', () async {
      final r = Rig();
      r.fake.names['master.example.org'] = '198.51.100.1';
      r.fake.names['dead.example.org'] = '198.51.100.2';
      r.fake.udpServer('198.51.100.1', 27950).onPrefix([0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('getservers')], [dpAnswer(a)]);
      for (final e in a) {
        q3(r.fake, e.host, e.port);
      }
      final d = r.game('Quake 3 Arena').copyWith(onlineSource: 'dp:dead.example.org/27950/68,master.example.org/27950/68');
      final found = <int>[];
      final res = await r.clock.run(() => InternetLists(r.env).list(d, found: (f) => found.add(r.clock.nowMs())));
      expect(res.rows.length, 8);
      expect(found.length, 8);
    });
  });
}
