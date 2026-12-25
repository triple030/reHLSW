// The real transport against a loopback server: no packed answer is asked for unless the caller sets the header
// (the client never unpacks, 16 X20).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_platform/rehlsw_platform.dart';
import 'package:test/test.dart';

void main() {
  test('no Accept-Encoding by default', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final seen = <String?>[];
    server.listen((q) {
      seen.add(q.headers.value(HttpHeaders.acceptEncodingHeader));
      q.response.write('ok');
      q.response.close();
    });
    addTearDown(() => server.close(force: true));
    final t = IoTransport();
    addTearDown(t.close);
    final u = Uri.parse('http://127.0.0.1:${server.port}/x');
    final a = await t.send(HttpReq('GET', u), timeout: const Duration(seconds: 5));
    expect(utf8.decode([await for (final c in a.body) ...c]), 'ok');
    final b = await t.send(HttpReq('GET', u, headers: {'accept-encoding': 'gzip'}), timeout: const Duration(seconds: 5));
    await b.body.drain<void>();
    expect(seen, [null, 'gzip']);
  });

  test('HttpAns.drain caps discarded bytes and cancels stalled streams on timeout', () async {
    var cancelledCap = false;
    final bigCtrl = StreamController<List<int>>(onCancel: () => cancelledCap = true);
    final bigAns = HttpAns(500, const {}, bigCtrl.stream);
    final drainBig = bigAns.drain(maxBytes: 128, timeout: const Duration(seconds: 5));
    bigCtrl.add(Uint8List(256));
    await drainBig;
    expect(cancelledCap, isTrue);
    await bigCtrl.close();

    var cancelledTimeout = false;
    final slowCtrl = StreamController<List<int>>(onCancel: () => cancelledTimeout = true);
    final slowAns = HttpAns(500, const {}, slowCtrl.stream);
    await slowAns.drain(maxBytes: 64 * 1024, timeout: const Duration(milliseconds: 50));
    expect(cancelledTimeout, isTrue);
    await slowCtrl.close();
  });
}
