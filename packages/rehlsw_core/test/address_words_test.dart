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
}
