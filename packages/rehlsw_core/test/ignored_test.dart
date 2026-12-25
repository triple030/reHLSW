// 05 L36: servers the user ignores.
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  test('addresses lower case, kept in order, no doubles; text round trip', () {
    final s = IgnoredServers()..add(['1.2.3.4:27015', 'Frag.Example.ORG:27960', '1.2.3.4:27015']);
    expect(s.all, ['1.2.3.4:27015', 'frag.example.org:27960']);
    expect(s.contains('FRAG.example.org:27960'), isTrue);
    final back = IgnoredServers.fromText(s.toText());
    expect(back.all, s.all);
  });

  test('lines that are no address are dropped', () {
    final s = IgnoredServers.fromText('1.2.3.4:0\n:27015\nhost\n-bad:1\nbad host:27015\nok.host:70000\n  5.6.7.8:27016  \r\n');
    expect(s.all, ['5.6.7.8:27016']);
  });

  test('bounded: at most 10000 addresses, the rest left out', () {
    final s = IgnoredServers()..add([for (var i = 0; i < 10005; i++) '10.0.${i ~/ 250}.${i % 250}:27015']);
    expect(s.length, IgnoredServers.max);
    expect(s.add(['9.9.9.9:1']), 0);
  });

  test('stop ignoring removes', () {
    final s = IgnoredServers()..add(['1.2.3.4:27015', '5.6.7.8:27016']);
    expect(s.remove(['1.2.3.4:27015', 'not:an address']), 1);
    expect(s.all, ['5.6.7.8:27016']);
  });
}
