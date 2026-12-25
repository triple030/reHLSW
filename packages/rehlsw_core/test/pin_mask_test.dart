/// Hand cases: the certificate pin of a master (mta05 "@sha256=") against a throw away self-signed certificate on 127.0.0.1,
/// and the parsing of the own network masks (Windows GetIpAddrTable, Linux /proc/net/route).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

String? _openssl() {
  for (final c in [
    'openssl',
    r'C:\Program Files\Git\usr\bin\openssl.exe',
    r'C:\Program Files\Git\mingw64\bin\openssl.exe',
  ]) {
    try {
      if (Process.runSync(c, ['version']).exitCode == 0) return c;
    } on Object {
      // next
    }
  }
  return null;
}

class _Cert {
  _Cert(this.dir, this.cert, this.key, this.pin);
  final Directory dir;
  final String cert, key, pin;
  static _Cert? make() {
    final o = _openssl();
    if (o == null) return null;
    final dir = Directory.systemTemp.createTempSync('rehlsw_core_pin_');
    final cert = '${dir.path}${Platform.pathSeparator}cert.pem', key = '${dir.path}${Platform.pathSeparator}key.pem';
    final r = Process.runSync(o, ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-keyout', key, '-out', cert, '-days', '2', '-subj', '/CN=localhost'],
        environment: {'MSYS_NO_PATHCONV': '1', 'MSYS2_ARG_CONV_EXCL': '*'});
    if (r.exitCode != 0 || !File(cert).existsSync()) {
      dir.deleteSync(recursive: true);
      return null;
    }
    final b64 = File(cert).readAsStringSync().split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty && !l.startsWith('-----')).join().trim();
    return _Cert(dir, cert, key, sha256Hex(base64.decode(b64)));
  }
}

/// A fake network that also offers pinned GETs: it records the pin asked.
class _PinNet extends FakeNetwork implements PinnedHttp {
  _PinNet(super.clock);
  final List<String> pins = [];
  @override
  Future<HttpAnswer?> getPinned(String url, String pinSha256, {required int maxBytes, required int timeoutMs}) async {
    pins.add(pinSha256);
    return pinOk.isEmpty || pinOk == pinSha256 ? getUrl(url, maxBytes: maxBytes, timeoutMs: timeoutMs) : null;
  }

  /// The pin the server's certificate has ('' = any pin passes); [presented] the one a handshake sees when it fails the check.
  String pinOk = '';
  String? presented;
  @override
  Future<String?> badCertPin(String url, {required int timeoutMs}) async => presented;
}

void main() {
  final cert = _Cert.make();
  tearDownAll(() {
    try {
      cert?.dir.deleteSync(recursive: true);
    } on Object {
      // left
    }
  });

  test('a pinned certificate is taken only with its SHA-256, a normal GET refuses it', () async {
    final ctx = SecurityContext()
      ..useCertificateChain(cert!.cert)
      ..usePrivateKey(cert.key);
    final srv = await HttpServer.bindSecure(InternetAddress.loopbackIPv4, 0, ctx);
    srv.listen((rq) {
      rq.response
        ..write('<table></table>')
        ..close();
    });
    try {
      final net = IoNetwork(SystemClock());
      final url = 'https://localhost:${srv.port}/';
      final ok = await net.getPinned(url, cert.pin, maxBytes: 1000, timeoutMs: 5000);
      expect(ok?.status, 200);
      expect(utf8.decode(ok!.body), '<table></table>');
      expect(await net.getPinned(url, 'a' * 64, maxBytes: 1000, timeoutMs: 5000), isNull, reason: 'another pin');
      expect(await net.getUrl(url, maxBytes: 1000, timeoutMs: 5000), isNull, reason: 'no pin: the normal check refuses a self-signed certificate');
      expect(await net.badCertPin(url, timeoutMs: 5000), cert.pin, reason: '03 rule 35: the presented pin for the note');
      expect(await net.getPinned('https://127.0.0.1:${srv.port}/', cert.pin, maxBytes: 1000, timeoutMs: 5000), isNotNull,
          reason: 'the pin binds the certificate, the address may be an IP');
      expect(await net.getPinned('http://localhost:${srv.port}/', cert.pin, maxBytes: 1000, timeoutMs: 5000), isNull, reason: 'https only');
      expect(await net.getPinned(url, 'xyz', maxBytes: 1000, timeoutMs: 5000), isNull, reason: 'a pin is 64 hex');
    } finally {
      await srv.close(force: true);
    }
  }, skip: cert == null ? 'openssl not found' : false);

  test('mta05 passes its pin to a pinned GET; a bad pin asks nothing', () async {
    final clock = FakeClock();
    final net = _PinNet(clock);
    net.web['https://master.retro-core.de/'] = (u, h) => HttpAnswer(200, Uint8List(0));
    final env = QueryEnv(catalog: shippedCatalog(), net: net, clock: clock);
    final d = shippedCatalog().games.firstWhere((g) => g.onlineSource.contains('mta05:'));
    final pin = 'ab' * 32;
    final r = await clock.run(() => mta05Master(env, d, 'mta05:master.retro-core.de@sha256=$pin'));
    expect(net.pins, [pin]);
    expect(r.note, 'The MTA 0.5 master list is empty.');
    final bad = await clock.run(() => mta05Master(env, d, 'mta05:master.retro-core.de@sha256=zz'));
    expect(bad.note, 'The MTA 0.5 master pin is not valid.');
    expect(net.pins.length, 1);
    await clock.run(() => mta05Master(env, d, 'mta05:master.retro-core.de'));
    expect(net.pins.length, 1, reason: 'without a pin the normal GET');
  });

  test('03 rule 35: the user trusts a certificate for exactly one host in trusted-certs.txt; a refusal names the line to add', () async {
    final clock = FakeClock();
    final d = shippedCatalog().games.firstWhere((g) => g.onlineSource.contains('mta05:'));
    final good = 'cd' * 32, other = 'ef' * 32;
    // the program's own data folder file: comments, colons and case, other hosts, a short pin
    final file = '# mine\nmaster.retro-core.de ${good.toUpperCase().replaceAllMapped(RegExp('..'), (m) => '${m[0]}:')} # self signed\n'
        'other.example.org $other\nmaster.retro-core.de 1234\nretro-core.de $other\n';
    expect(trustedPinsOf(file, 'MASTER.retro-core.de'), [good], reason: 'a line of the parent domain is not taken (review: endsWith survived)');
    expect(trustedPinsOf(file, 'retro-core.de'), [other], reason: 'exactly that host');
    expect(trustedPinsOf(file, 'x.master.retro-core.de'), isEmpty);
    final net = _PinNet(clock)
      ..pinOk = good
      ..presented = good;
    net.web['https://master.retro-core.de/'] = (u, h) => HttpAnswer(200, Uint8List(0));
    final env = QueryEnv(catalog: shippedCatalog(), net: net, clock: clock, trustedPins: (h) => trustedPinsOf(file, h));
    final r = await clock.run(() => mta05Master(env, d, 'mta05:master.retro-core.de'));
    expect(net.pins, [good]);
    expect(r.note, 'The MTA 0.5 master list is empty.', reason: 'the trusted certificate was taken');
    // nothing trusted: refused, the note names the line
    final net2 = _PinNet(clock)
      ..pinOk = good
      ..presented = good;
    final env2 = QueryEnv(catalog: shippedCatalog(), net: net2, clock: clock);
    final r2 = await clock.run(() => mta05Master(env2, d, 'mta05:master.retro-core.de'));
    expect(r2.note, contains('add the line "master.retro-core.de $good" to trusted-certs.txt'));
    expect(net2.pins, isEmpty, reason: 'nothing is trusted by default');
  });

  group('own network masks', () {
    Uint8List table(List<(List<int>, List<int>)> rows, {int? count}) {
      final b = BytesBuilder()..add((ByteData(4)..setUint32(0, count ?? rows.length, Endian.little)).buffer.asUint8List());
      for (final (a, m) in rows) {
        b
          ..add(a)
          ..add([1, 0, 0, 0])
          ..add(m)
          ..add(List.filled(12, 0));
      }
      return b.takeBytes();
    }

    test('GetIpAddrTable rows: loopback, empty and broken masks left out, a count over the bytes is bounded', () {
      final t = table([
        ([192, 168, 1, 154], [255, 255, 255, 0]),
        ([172, 22, 64, 1], [255, 255, 240, 0]),
        ([127, 0, 0, 1], [255, 0, 0, 0]),
        ([10, 0, 0, 5], [255, 0, 255, 0]),
        ([0, 0, 0, 0], [0, 0, 0, 0]),
      ], count: 99);
      expect(parseIpAddrTable(t), [('192.168.1.154', '255.255.255.0'), ('172.22.64.1', '255.255.240.0')]);
      expect(parseIpAddrTable(Uint8List(3)), isEmpty);
    });

    test('/proc/net/route: the narrowest route of each address, the default route never', () {
      const route = 'Iface\tDestination\tGateway \tFlags\tRefCnt\tUse\tMetric\tMask\t\tMTU\tWindow\tIRTT\n'
          'eth0\t00000000\t0101A8C0\t0003\t0\t0\t100\t00000000\t0\t0\t0\n'
          'eth0\t0000A8C0\t00000000\t0001\t0\t0\t100\t0000FFFF\t0\t0\t0\n'
          'eth0\t0000A8C0\t00000000\t0001\t0\t0\t100\t00FEFFFF\t0\t0\t0\n'
          'wlan0\t0000000A\t00000000\t0001\t0\t0\t600\t000000FF\t0\t0\t0\n'
          'bad line\n';
      expect(masksFromProcRoute(route, ['192.168.1.20', '10.1.2.3', '8.8.8.8', 'x']),
          [('192.168.1.20', '255.255.254.0'), ('10.1.2.3', '255.0.0.0')]);
      // the wider route alone gives /16
      expect(masksFromProcRoute(route.replaceAll('00FEFFFF', '00FF00FF'), ['192.168.1.20']), [('192.168.1.20', '255.255.0.0')]);
    });

    test('masks of contiguous ones only', () {
      expect(validMask(0xffffff00), isTrue);
      expect(validMask(0xfffff000), isTrue);
      expect(validMask(0xff00ff00), isFalse);
      expect(validMask(0), isFalse);
    });

    test('a /20 network sweeps at most a /22 and broadcasts on its own address', () {
      expect(broadcastAddresses([('172.22.64.1', '255.255.240.0')]), ['255.255.255.255', '172.22.79.255']);
      expect(subnetHosts('172.22.64.1', '255.255.240.0', pingWidest).length, 1021);
    });
  });
}
