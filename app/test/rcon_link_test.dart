// The rcon band follows one server (12 R17, R18d, R18e, R26): a late answer of the server left behind never fills the band of
// the next one, and a live log started on a link closed meanwhile is stopped. Every case fails first when its rule breaks.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/rcon.dart';
import 'package:rehlsw/core/rows.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';

import 'rcon_band_test.dart' show FakeRcon;
import 'support.dart';

ListRow _row(String name, String host, int port, String game) => ListRow(rec(name, host, port, game: game), query: Endpoint(host, port));

/// A link whose maps and bans answers wait for the test.
class _HeldRcon extends FakeRcon {
  _HeldRcon(String host) : maps = [('$host-only', '$host-only.bsp')], super('secret', 'Q3');
  final List<(String, String)> maps;
  Completer<void>? hold;

  @override
  Future<List<(String, String)>> mapFiles() async {
    await hold?.future;
    return maps;
  }

  @override
  Future<List<RconBan>> bans() async {
    await hold?.future;
    return const [RconBan('IP', '192.0.2.99', '')];
  }

  @override
  Future<String> startLog(void Function(String line) onLine, MatchLog matches) async {
    await hold?.future;
    return super.startLog(onLine, matches);
  }
}

class _LogSock implements LogSocket {
  bool closed = false;
  @override
  String get address => '127.0.0.1';
  @override
  int get port => 40000;
  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) async {
    await Future<void>.delayed(const Duration(milliseconds: 1));
    return null;
  }

  @override
  void close() => closed = true;
}

void main() {
  test('12 R17 R18e an Update or Refresh of the server left behind never fills the band of the next server', () async {
    final links = <String, _HeldRcon>{};
    final c = RconController(
      catalog: catalog,
      store: MemStore(),
      open: (host, port, pw, set, {user = ''}) => links[host] = _HeldRcon(host),
    );
    final a = _row('A', '198.51.100.1', 27960, 'Quake 3 Arena'), b = _row('B', '198.51.100.2', 27960, 'Quake 3 Arena');
    c
      ..follow(a)
      ..password = 'secret';
    await c.connect();
    expect(c.connected, isTrue);
    links['198.51.100.1']!.hold = Completer<void>();
    final maps = c.loadMaps();
    final bans = c.loadBans();
    await pumpEventQueue();
    c
      ..follow(b)
      ..password = 'secret';
    await c.connect();
    expect((c.connected, c.row!.key), (true, b.key));
    links['198.51.100.1']!.hold!.complete();
    await maps;
    await bans;
    expect(c.maps, isEmpty);
    expect(c.bans, isEmpty);
    expect((c.mapsHint, c.bansHint), ('Press Update to load the maps.', 'Press Refresh to load the ban list.'));
  });

  test('12 R17 a connect to a new server starts with the hints of an empty Maps and Bans tab', () async {
    final c = RconController(
      catalog: catalog,
      store: MemStore(),
      open: (host, port, pw, set, {user = ''}) => _HeldRcon(host),
    );
    c
      ..follow(_row('A', '198.51.100.1', 27960, 'Quake 3 Arena'))
      ..password = 'secret';
    await c.connect();
    await c.loadMaps();
    await c.loadBans();
    expect((c.mapsHint, c.bansHint), ('', ''));
    c
      ..follow(_row('B', '198.51.100.2', 27960, 'Quake 3 Arena'))
      ..password = 'secret';
    await c.connect();
    expect(c.maps, isEmpty);
    expect(c.bans, isEmpty);
    expect((c.mapsHint, c.bansHint), ('Press Update to load the maps.', 'Press Refresh to load the ban list.'));
  });

  test('12 R26 another server chosen while the live log starts: the band does not log and that log is stopped', () async {
    final links = <String, _HeldRcon>{};
    final c = RconController(
      catalog: catalog,
      store: MemStore(),
      open: (host, port, pw, set, {user = ''}) => links[host] = _HeldRcon(host),
    );
    c
      ..follow(_row('A', '198.51.100.1', 27015, 'Half-Life (Steam)'))
      ..password = 'secret';
    await c.connect();
    final a = links['198.51.100.1']!..hold = Completer<void>();
    final started = c.startLog();
    await pumpEventQueue();
    c
      ..follow(_row('B', '198.51.100.2', 27015, 'Half-Life (Steam)'))
      ..password = 'secret';
    await c.connect();
    a.hold!.complete();
    await started;
    expect((c.logging, c.logWhere, a.logOn), (false, '', false));
    expect(c.statusBad, isFalse);
  });

  test('12 R26 a Disconnect while the live log starts stops that log: no socket left open, the band does not say logging', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final s = net.udpServer('127.0.0.1', 27015)
      ..on([0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('challenge rcon\n')], [
        [0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('challenge rcon 77\n')],
      ]);
    s.onPrefix([0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('rcon 77 "pw" ')], [
      [0xFF, 0xFF, 0xFF, 0xFF, 0x6C, ...latin1.encode('ok\n'), 0],
    ]);
    final sock = _LogSock();
    final asked = Completer<void>(), hold = Completer<void>();
    final c = RconController(
      catalog: catalog,
      store: MemStore(),
      open: (host, port, pw, set, {user = ''}) => CoreRconLink(
        RconClient(net, clock, host, port, pw, set),
        openLog: (_) async {
          asked.complete();
          await hold.future;
          return sock;
        },
      ),
    );
    c
      ..follow(_row('R', '127.0.0.1', 27015, 'Half-Life (Steam)'))
      ..password = 'pw';
    await clock.run(c.connect);
    expect(c.canLog, isTrue);
    await clock.run(() async {
      final started = c.startLog();
      await asked.future;
      c.disconnect();
      hold.complete();
      await started;
    });
    expect(c.logging, isFalse);
    expect(sock.closed, isTrue);
    expect(c.statusBad, isFalse);
  });

  test('12 R26 a link closed while its live log starts ends that log itself and does not report it as started', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final s = net.udpServer('127.0.0.1', 27015)
      ..on([0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('challenge rcon\n')], [
        [0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('challenge rcon 77\n')],
      ]);
    s.onPrefix([0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('rcon 77 "pw" ')], [
      [0xFF, 0xFF, 0xFF, 0xFF, 0x6C, ...latin1.encode('ok\n'), 0],
    ]);
    final set = rconSetFor(catalog, catalog.byName('Half-Life (Steam)'))!.$1;
    final sock = _LogSock();
    final asked = Completer<void>(), hold = Completer<void>();
    final link = CoreRconLink(
      RconClient(net, clock, '127.0.0.1', 27015, 'pw', set),
      openLog: (_) async {
        asked.complete();
        await hold.future;
        return sock;
      },
    );
    Object? failed;
    await clock.run(() async {
      final started = link.startLog((_) {}, MatchLog());
      await asked.future;
      link.close();
      hold.complete();
      try {
        await started;
      } on RconError catch (e) {
        failed = e;
      }
    });
    expect(failed, isA<RconError>());
    expect(sock.closed, isTrue);
  });

  test('CoreRconLink.startLog closes UDP socket and HTTP receiver on pre-exec validation errors and stops prior log', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final s = net.udpServer('127.0.0.1', 27015)
      ..on([0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('challenge rcon\n')], [
        [0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('challenge rcon 77\n')],
      ]);
    s.onPrefix([0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode('rcon 77 "pw" ')], [
      [0xFF, 0xFF, 0xFF, 0xFF, 0x6C, ...latin1.encode('ok\n'), 0],
    ]);
    final set = rconSetFor(catalog, catalog.byName('Half-Life (Steam)'))!.$1;

    // 1. Pre-exec validation error on UDP path closes the opened socket.
    final badUdpSock = _LogSock();
    final udpLink = CoreRconLink(
      RconClient(net, clock, '127.0.0.1', 27015, 'pw', set),
      openLog: (_) async => badUdpSock,
    )..addressMode = RconLogAddressMode.internet;
    await expectLater(
      clock.run(() => udpLink.startLog((_) {}, MatchLog())),
      throwsA(isA<RconError>()),
    );
    expect(badUdpSock.closed, isTrue);

    // 2. Pre-exec validation error on HTTP path closes the opened HTTP receiver.
    final badHttpRecv = _FakeHttpLogReceiver();
    final httpLink = CoreRconLink(
      RconClient(net, clock, '127.0.0.1', 27015, 'pw', set),
      openHttpLog: (_, {int port = 0, String serverId = ''}) async => badHttpRecv,
    )
      ..gameId = 'cs2'
      ..appId = 730
      ..addressMode = RconLogAddressMode.internet;
    await expectLater(
      clock.run(() => httpLink.startLog((_) {}, MatchLog())),
      throwsA(isA<RconError>()),
    );
    expect(badHttpRecv.closed, isTrue);

    // 3. Starting a second live log stops the previous active log socket first.
    final firstSock = _LogSock();
    final secondSock = _LogSock();
    var calls = 0;
    final restartLink = CoreRconLink(
      RconClient(net, clock, '127.0.0.1', 27015, 'pw', set),
      openLog: (_) async => ++calls == 1 ? firstSock : secondSock,
    );
    await clock.run(() async {
      await restartLink.startLog((_) {}, MatchLog());
      expect(firstSock.closed, isFalse);
      await restartLink.startLog((_) {}, MatchLog());
      expect(firstSock.closed, isTrue);
      expect(secondSock.closed, isFalse);
      await restartLink.stopLog();
      expect(secondSock.closed, isTrue);
    });
  });
}

class _FakeHttpLogReceiver implements HttpLogReceiver {
  final StreamController<String> _lines = StreamController<String>.broadcast();
  bool closed = false;

  @override
  String get address => '127.0.0.1';
  @override
  int get port => 41000;
  @override
  String get token => 'token123';
  @override
  String get serverId => 'srv';
  @override
  int get dropped => 0;
  @override
  Stream<String> get lines => _lines.stream;
  @override
  String urlFor({String? host, int? port}) => 'http://${host ?? address}:${port ?? this.port}/log/$serverId/$token';

  @override
  Future<void> close() async {
    closed = true;
    if (!_lines.isClosed) {
      await _lines.close();
    }
  }
}
