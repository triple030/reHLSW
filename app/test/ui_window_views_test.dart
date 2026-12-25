// 13 S52i, 06 S0: what WindowViews keeps for a window goes when its view goes; an open or reopened window keeps its own.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw/ui/window/window_views.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

ListRow _row(String name, String host, int port) => ListRow(rec(name, host, port), query: Endpoint(host, port));

void main() {
  final v = WindowViews.instance;
  tearDown(() {
    v.viewsAre(const <int>[]);
    v.onViewGone = null;
  });

  test('06 S0 opening and closing many Server info windows leaves nothing behind', () {
    final base = v.retained;
    var id = 1000;
    for (var round = 0; round < 3; round++) {
      final ids = <int>[];
      for (var i = 0; i < 50; i++) {
        final row = _row('S$i', '198.51.100.${i + 1}', 27960);
        final kind = v.infoKind(row);
        v.infoShift(kind);
        expect(v.rowOf(kind), same(row));
        v.opened(++id, kind);
        ids.add(id);
      }
      v.viewsAre(ids);
      expect(v.isOpen(v.kindOf(ids.first)!), isTrue);
      v.viewsAre(const <int>[]);
      expect(v.retained, base, reason: 'round $round');
      expect(v.closed(ids.first), isTrue);
    }
  });

  test('06 S0 the same server asked for again before its old window was seen gone keeps its row for the new window', () {
    final row = _row('S', '198.51.100.9', 27960);
    final kind = v.infoKind(row);
    v.opened(2001, kind);
    v.viewsAre(const [2001]);
    // the window was closed and opened again: the runner made view 2002 before the old one left the engine's list
    expect(v.infoKind(row), kind);
    v.opened(2002, kind);
    v.viewsAre(const [2002]);
    expect(v.rowOf(kind), same(row));
    expect(v.viewOf(kind), 2002);
    v.viewsAre(const <int>[]);
    expect(v.rowOf(kind), isNull);
  });

  test('06 S0 rows without an address get a Server info window each (WARDOGS, OpenTTD invite)', () {
    final base = v.retained;
    ListRow invited(String name, String game, String key, String invite) => ListRow(
      ServerRecord(name: name, game: game, gameKey: key, players: 5, max: 100, map: 'Ozeti', pingMs: 0, host: '', port: 0, invite: invite),
      query: const Endpoint('', 0),
    );
    final a = invited('Community A', 'WARDOGS', 'wardogs', 'https://wardogserverlist.com/join?key=inst%7C1');
    final b = invited('Community B', 'WARDOGS', 'wardogs', 'https://wardogserverlist.com/join?key=inst%7C2');
    final t1 = invited('Train A', 'OpenTTD', 'openttd', '+abc123');
    final t2 = invited('Train B', 'OpenTTD', 'openttd', '+def456');
    // the four share host '' and port 0: the row key tells them apart
    expect(<String>{for (final r in <ListRow>[a, b, t1, t2]) '${r.rec.host}:${r.rec.port}'}, <String>{':0'});
    final kinds = <String>[for (final r in <ListRow>[a, b, t1, t2]) v.infoKind(r)];
    expect(kinds.toSet().length, 4, reason: 'one window per server: $kinds');
    expect(v.rowOf(kinds[0]), same(a));
    expect(v.rowOf(kinds[1]), same(b));
    expect(v.rowOf(kinds[2]), same(t1));
    expect(v.rowOf(kinds[3]), same(t2));
    // the same server again: its own window, and the other keeps its row
    expect(v.infoKind(a), kinds[0]);
    expect(v.infoKind(b), kinds[1]);
    expect(v.rowOf(kinds[0]), same(a));
    // an address keeps one window, whatever the case of its host
    final h1 = _row('Host', 'Play.Example.org', 27960), h2 = _row('Host', 'play.example.org', 27960);
    expect(v.infoKind(h2), v.infoKind(h1));
    expect(v.infoKind(_row('Host', 'play.example.org', 27961)), isNot(v.infoKind(h1)));
    var id = 5000;
    final ids = <int>[];
    for (final k in <String>{...kinds, v.infoKind(h1), v.infoKind(_row('Host', 'play.example.org', 27961))}) {
      v.opened(++id, k);
      ids.add(id);
    }
    v.viewsAre(ids);
    v.viewsAre(const <int>[]);
    expect(v.retained, base);
  });

  test('06 S0f the per view part of a gone view is told', () {
    final gone = <int>[];
    v.onViewGone = gone.add;
    v.opened(3001, 'games');
    v.viewsAre(const [3001]);
    v.viewsAre(const <int>[]);
    expect(gone, [3001]);
    expect(v.kindOf(3001), isNull);
  });

  test('13 S53g the Games window is found while open and not after', () {
    v.opened(4001, 'games');
    v.viewsAre(const [4001]);
    expect(v.viewOf('games'), 4001);
    expect(v.isOpen('games'), isTrue);
    v.viewsAre(const <int>[]);
    expect(v.viewOf('games'), isNull);
    expect(v.isOpen('games'), isFalse);
  });
}
