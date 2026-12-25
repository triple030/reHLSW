// 03 rule 13a: a master entry of 12 hex digits is the address as text (Elite Force masters).
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  List<int> packet(String body) => [0xFF, 0xFF, 0xFF, 0xFF, ...'getserversResponse '.codeUnits, ...body.codeUnits];

  test('hex entries: 8 digits IPv4, 4 digits port (03 rule 13a)', () {
    final res = <Endpoint>[];
    final go = dpmasterTake(packet(r'\6de43d836d38\923a4b1c6d39\EOT'), res);
    expect(go, isTrue); // rule 13b: a bare EOT at the packet end ends the packet, not the list
    expect([for (final e in res) '${e.host}:${e.port}'], ['109.228.61.131:27960', '146.58.75.28:27961']);
  });

  test('binary entries stay as they were, also beside a hex looking address', () {
    final res = <Endpoint>[];
    // 1.2.3.4:27960 and 49.50.51.52:13877 ("1234" as bytes, port bytes "65")
    final d = [...packet(''), 0x5C, 1, 2, 3, 4, 0x6D, 0x38, 0x5C, 0x31, 0x32, 0x33, 0x34, 0x36, 0x35, 0x5C, 0x45, 0x4F, 0x54, 0, 0, 0];
    expect(dpmasterTake(d, res), isFalse);
    expect([for (final e in res) '${e.host}:${e.port}'], ['1.2.3.4:27960', '49.50.51.52:13877']);
  });
}
