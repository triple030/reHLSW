// Edges of the list filter (05 L2, L10, L11) that the golden cases leave open (mutation checks found these open).
import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

final Catalog _cat = Catalog.build(DirCatalogFiles('../../data'));

ServerRow _row({String folder = '', String mode = '', String version = ''}) =>
    ServerRow(name: 'S', game: 'Half-Life (Steam)', players: '1 / 16', latency: '40', host: '1.2.3.4', port: 27015, folder: folder, mode: mode, version: version);

void main() {
  test('05 L2: a mod ending in * means "starts with", not "contains"', () {
    final f = ServerFilter()..mod = 'cstr*';
    expect(f.match(_row(folder: 'cstrike'), _cat), isTrue);
    expect(f.match(_row(folder: 'CStrike_beta'), _cat), isTrue, reason: 'case blind');
    expect(f.match(_row(folder: 'xcstrike'), _cat), isFalse, reason: 'inside the name is no match');
  });

  test('05 L2: a mod without * is the exact folder; parts split by |', () {
    final f = ServerFilter()..mod = 'cstrike|tfc';
    expect(f.match(_row(folder: 'cstrike'), _cat), isTrue);
    expect(f.match(_row(folder: 'tfc'), _cat), isTrue);
    expect(f.match(_row(folder: 'cstrike2'), _cat), isFalse);
    expect(f.match(_row(folder: 'dod'), _cat), isFalse);
  });

  test('05 L11: Mode is exact (ignoring case), never a part', () {
    final f = ServerFilter()..mode = 'CTF';
    expect(f.match(_row(mode: 'ctf'), _cat), isTrue);
    expect(f.match(_row(mode: 'One Flag CTF'), _cat), isFalse);
    expect(f.match(_row(mode: 'CTF2'), _cat), isFalse);
  });

  test('05 L10: Version is exact (ignoring case)', () {
    final f = ServerFilter()..version = '1.32c';
    expect(f.match(_row(version: '1.32C'), _cat), isTrue);
    expect(f.match(_row(version: '1.32'), _cat), isFalse);
    expect(f.match(_row(version: '1.32c beta'), _cat), isFalse);
  });

  test('05 L10: the Version list offers up to 200 versions, sorted ignoring case, the chosen one kept', () {
    final many = [for (var i = 0; i < 260; i++) 'v${i.toString().padLeft(3, '0')}'];
    final l = versionChoices(many, '');
    expect(l.first, 'All');
    expect(l.length, 201);
    expect(l[1], 'v000');
    expect(l.last, 'v199');
    // a chosen version that sorts past the end takes the last place
    final past = versionChoices(many, 'V250');
    expect((past.length, past[199], past.last), (201, 'v198', 'v250'));
    expect(versionChoices(many, 'v120'), l);
    final kept = versionChoices(['B', 'a', 'b'], 'zz');
    expect(kept, ['All', 'a', 'B', 'zz']);
  });

  test('05 L15: equal keys keep the arrival order, in both directions and for big lists (mutation S02 survived)', () {
    // the rows arrive in a scrambled order of their numbers; every row has the same map
    final nos = [for (var i = 0; i < 300; i++) (i * 7919) % 300];
    final rows = [
      for (final n in nos)
        ServerRow(name: 'S$n', game: 'Quake 3 Arena', players: '1 / 16', map: n.isEven ? 'q3dm17' : 'Q3DM17', host: '1.2.3.4', port: 27000 + n, no: n)
    ];
    for (final asc in [true, false]) {
      final sorted = sortRows(rows, 'map', asc, _cat);
      expect([for (final r in sorted) r.no], [for (var i = 0; i < 300; i++) i], reason: 'asc $asc');
    }
  });

  test('hideDead + noPingIsDead keeps pending rows with feed metadata during scan and hides them once settled', () {
    final f = ServerFilter()
      ..hideDead = true
      ..noPingIsDead = true;

    final feedPendingName = ServerRow(
      name: 'Dust2 Only',
      game: 'Counter-Strike 1.6',
      players: '14 / 32',
      map: '',
      latency: '',
      online: true,
      pending: true,
      host: '1.2.3.4',
      port: 27015,
    );
    final feedPendingMap = ServerRow(
      name: '1.2.3.4:27016',
      game: 'Counter-Strike 1.6',
      players: '0 / 32',
      map: 'de_dust2',
      latency: '',
      online: true,
      pending: true,
      host: '1.2.3.4',
      port: 27016,
    );
    final barePending = ServerRow(
      name: '1.2.3.4:27017',
      game: 'Counter-Strike 1.6',
      players: '?',
      map: '',
      latency: '',
      online: true,
      pending: true,
      host: '1.2.3.4',
      port: 27017,
    );
    final settledNoPing = ServerRow(
      name: 'Dust2 Only',
      game: 'Counter-Strike 1.6',
      players: '14 / 32',
      map: 'de_dust2',
      latency: '',
      online: true,
      pending: false,
      host: '1.2.3.4',
      port: 27018,
    );
    final offlinePending = ServerRow(
      name: 'Dead Server',
      game: 'Counter-Strike 1.6',
      players: '0 / 32',
      map: 'de_dust2',
      latency: '',
      online: false,
      pending: true,
      host: '1.2.3.4',
      port: 27019,
    );

    expect(f.match(feedPendingName, _cat), isTrue, reason: 'pending with name stays visible during scan');
    expect(f.match(feedPendingMap, _cat), isTrue, reason: 'pending with map stays visible during scan');
    expect(f.match(settledNoPing, _cat, pending: true), isTrue, reason: 'explicit pending override keeps feed row');
    expect(f.match(barePending, _cat), isFalse, reason: 'bare address without metadata stays hidden');
    expect(f.match(settledNoPing, _cat), isFalse, reason: 'settled row with ping <= 0 is hidden after scan');
    expect(f.match(offlinePending, _cat), isFalse, reason: 'offline row is always hidden');
  });
}
