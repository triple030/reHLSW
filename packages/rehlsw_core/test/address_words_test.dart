// 05 L16a: what is a host in typed or pasted text. Words of a sentence are none; a bare machine name of the
// LAN is one when it has a port or stands alone on its line.
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

List<String> hosts(String text) => [for (final a in parseAddresses(text).$1) '${a.$1}:${a.$2}'];

void main() {
  test('05 L16a (F-04): the words of a sentence are no hosts', () {
    expect(hosts('not an address!'), isEmpty);
    expect(noPortHosts('not an address!'), isEmpty);
    expect(parseAddresses('not an address!').$2, ['not', 'an', 'address!']);
    expect(hosts('join us at 198.51.100.7:27960 tonight'), ['198.51.100.7:27960']);
    expect(noPortHosts('join us at 198.51.100.7:27960 tonight'), isEmpty);
    expect(hosts('see play.example.org or 198.51.100.8 for the server'), ['play.example.org:27015', '198.51.100.8:27015']);
    expect(noPortHosts('see play.example.org or 198.51.100.8 for the server'), ['play.example.org', '198.51.100.8']);
  });

  test('05 L16a: a bare machine name is a host with a port, or alone on its line', () {
    expect(hosts('gamebox:27960'), ['gamebox:27960']);
    expect(hosts('try gamebox:27960 now'), ['gamebox:27960']);
    expect(hosts('gamebox'), ['gamebox:27015']);
    expect(noPortHosts('gamebox'), ['gamebox']);
    expect(noPortHosts('  gamebox  '), ['gamebox']);
    expect(noPortHosts('gamebox\nserver2\r\nlocalhost'), ['gamebox', 'server2', 'localhost']);
    expect(noPortHosts('gamebox server2'), isEmpty, reason: 'two words on a line');
    expect(noPortHosts('gamebox, server2'), isEmpty);
    expect(noPortHosts('use localhost here'), ['localhost']);
  });

  test('05 L16a: digits and dots that are no full IPv4 address are never a host', () {
    for (final t in const ['12', '192.168.1', '1.2.3.4.5', '300.1.1.1', '12:30', '192.168.1:27015', '1.2.3.']) {
      expect(parseAddress(t), isNull, reason: t);
      expect(hosts(t), isEmpty, reason: t);
      expect(noPortHosts(t), isEmpty, reason: t);
    }
    expect(hosts('we meet at 12:30'), isEmpty);
    expect(parseAddress('192.168.1.10'), ('192.168.1.10', 27015));
    expect(parseAddress('10.0.0.1:27960'), ('10.0.0.1', 27960));
    expect(parseAddress('3dgames.example:27015'), ('3dgames.example', 27015));
    expect(parseAddress('box1'), ('box1', 27015), reason: 'the single address reader takes a bare name');
  });

  test('05 L17a: a Steam join link and a scheme still give their address', () {
    expect(hosts('steam://connect/198.51.100.7:27015/secret'), ['198.51.100.7:27015']);
    expect(hosts('look: http://play.example.org/ and udp://198.51.100.9:27960'), ['play.example.org:27015', '198.51.100.9:27960']);
  });

  test('RFC-1123 host validation rejects double dots, edge hyphens, invalid TLDs, and oversized labels', () {
    final longLabel = '${'a' * 64}.org';
    for (final bad in <String>[
      'a..example.org',
      '-abc.example',
      'abc-.example',
      'abc.-def.org',
      'abc.1',
      'abc.x',
      'foo.123',
      longLabel,
      '.example.org',
      'example.org.',
    ]) {
      expect(isValidServerHost(bad), isFalse, reason: bad);
      expect(parseAddress('$bad:27015'), isNull, reason: bad);
    }
    for (final good in <String>[
      '192.168.1.10',
      'localhost',
      'gamebox',
      'play.example.org',
      '3dgames.example',
      'srv.xn--p1ai',
      'a-b.c-d.de',
    ]) {
      expect(isValidServerHost(good), isTrue, reason: good);
      expect(parseAddress('$good:27015'), (good, 27015), reason: good);
    }
  });

  test('NamedLists.fromTextChecked prunes malformed hosts and bare Web ghost entries while keeping valid entries', () {
    final json = netJson(<String, Object?>{
      'schemaVersion': 1,
      'Current': 'Favorites',
      'Lists': <String, Object?>{
        'Favorites': <Object?>[
          <String, Object?>{'Key': '', 'Game': '', 'Host': 'asdf', 'Port': 27015, 'QPort': 0, 'Title': ''},
          <String, Object?>{'Key': '', 'Game': '', 'Host': 'a..b.org', 'Port': 27015, 'QPort': 0, 'Title': ''},
          <String, Object?>{'Key': '', 'Game': '', 'Host': 'localhost', 'Port': 27015, 'QPort': 0, 'Title': ''},
          <String, Object?>{'Key': '', 'Game': '', 'Host': 'lanbox', 'Port': 27960, 'QPort': 0, 'Title': ''},
          <String, Object?>{'Key': '', 'Game': 'Quake 3 Arena', 'Host': 'lanbox2', 'Port': 27960, 'QPort': 0, 'Title': 'LAN'},
          <String, Object?>{'Key': '', 'Game': '', 'Host': '198.51.100.7', 'Port': 27015, 'QPort': 0, 'Title': ''},
        ],
      },
    });
    final desktop = NamedLists.fromTextChecked(json, pruneBareHosts: false);
    expect(desktop.pruned, 1);
    expect(desktop.lists.entries('Favorites').length, 5);

    final web = NamedLists.fromTextChecked(json, pruneBareHosts: true);
    expect(web.pruned, 2);
    expect(
      web.lists.entries('Favorites').map((e) => '${e.host}:${e.port}').toList(),
      <String>['localhost:27015', 'lanbox:27960', 'lanbox2:27960', '198.51.100.7:27015'],
    );
  });
}
