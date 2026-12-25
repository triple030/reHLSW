import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

// 02 rule 93a: an IPv6 server address is no answer, never an error that escapes (queries are IPv4 today).
void main() {
  test('a query link to an IPv6 address is refused', () async {
    final n = IoNetwork(SystemClock());
    expect(await n.udp('::1', 27960), isNull);
    expect(await n.resolve('::1', 500), isNull);
  });

  test('a bulk send to an IPv6 address is counted unsent, nothing escapes', () async {
    final n = IoNetwork(SystemClock());
    final b = await n.bulkUdp();
    await b!.send([1, 2, 3], const Endpoint('::1', 27960));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(await b.receive(100), isNull);
    b.close();
  });

  test('rcon to an IPv6 address sends nothing and stays quiet', () async {
    final n = IoNetwork(SystemClock());
    final r = await n.udp('2001:db8::1', 27960);
    expect(r, isNull);
  });
}
