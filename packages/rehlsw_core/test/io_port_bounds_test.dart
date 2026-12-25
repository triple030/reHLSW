// A query template's port offset (-1000 to 1000, 08 GD3a) can push a port past 65535; the real
// network gives no answer then (udp did, tcp threw an ArgumentError out of the scan and the New game Test).
import 'package:rehlsw_core/io.dart';
import 'package:test/test.dart';

void main() {
  test('tcp, udp and http to a port outside 1..65535 give null, never throw', () async {
    final n = IoNetwork(SystemClock());
    for (final p in [0, -5, 65536, 66000]) {
      expect(await n.tcp('127.0.0.1', p, 300), isNull, reason: 'tcp $p');
      expect(await n.udp('127.0.0.1', p), isNull, reason: 'udp $p');
      expect(await n.httpGet('127.0.0.1', p, '/x', maxBytes: 100, timeoutMs: 300), isNull, reason: 'http $p');
    }
  });
}
