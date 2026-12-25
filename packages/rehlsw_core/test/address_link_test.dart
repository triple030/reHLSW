// 05 L17a a pasted Steam join link "steam://connect/HOST:PORT[/PASSWORD]" gives its address, not a bad
// piece left by dropping only the scheme.
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  test('steam://connect links in pasted text', () {
    final (ok, bad) = parseAddresses('steam://connect/1.2.3.4:27015\nSTEAM://Connect/cs.example.org:27016/ udp://5.6.7.8:27960');
    expect(ok, [('1.2.3.4', 27015, 0), ('cs.example.org', 27016, 0), ('5.6.7.8', 27960, 0)]);
    expect(bad, isEmpty);
  });
}
