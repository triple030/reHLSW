// 05 L25a: the Version column leaves out the protocol tail of any length (SoF2 2004, AssaultCube 1201).
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/servers/server_list.dart';

void main() {
  test('protocol tails of every length go, the version stays', () {
    expect(listVersion('1.36 (P68)'), '1.36');
    expect(listVersion('1.00 (P2004)'), '1.00');
    expect(listVersion('1.2 (P1201)'), '1.2');
    expect(listVersion('2.8.2 (P260)'), '2.8.2');
    expect(listVersion('P2004'), 'P2004');
  });
}
