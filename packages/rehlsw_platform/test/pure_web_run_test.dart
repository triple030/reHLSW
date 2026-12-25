// Both web barrels in one program. Runs on the VM with the suite, and as a web build with:
//   dart test -p node test/pure_web_run_test.dart
//   dart test -p node -c dart2wasm test/pure_web_run_test.dart
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart' as core;
import 'package:rehlsw_core/testing.dart' as fake;
import 'package:rehlsw_platform/pure.dart';
import 'package:test/test.dart';

const bool _web = !bool.fromEnvironment('dart.library.io');

void main() {
  final cat = core.Catalog.build(core.MapCatalogFiles(const {}));

  group('core', () {
    test('rows sort by address, then port; a name comes last', () {
      final hosts = ['200.1.2.3', '9.9.9.9', 'example.org', '10.0.0.1', '9.9.9.9'];
      final rows = [for (var i = 0; i < hosts.length; i++) core.ServerRow(name: 'x', game: 'g', host: hosts[i], port: 27020 - i, no: i)];
      expect([for (final r in core.sortRows(rows, 'ip', true, cat)) '${r.host}:${r.port}'],
          ['9.9.9.9:27016', '9.9.9.9:27019', '10.0.0.1:27017', '200.1.2.3:27020', 'example.org:27018']);
    });

    test('numbers, failures and fake rules', () {
      expect(core.ByteReader([1, 2, 3, 4, 5, 6, 0, 0]).i64le(), 0x060504030201);
      expect(core.SteamId.tryParse('76561197960287930')?.steam64String, '76561197960287930');
      expect(core.plainFailure(TimeoutException('late')), 'The server did not answer in time.');
      expect(core.judgeFakes([for (var i = 0; i < 40; i++) core.FakeItem('8.8.4.4', 27015 + i, 'S $i', 5, 32, 0, true, false)]), hasLength(40));
    });

    test('a feed the transport unpacked is read under its gzip header', () async {
      final now = DateTime.utc(2026, 12, 22, 15);
      final clock = fake.FakeClock();
      final net = fake.FakeNetwork(clock);
      final game = core.GameDef(key: 'counterstrike16', name: 'Counter-Strike', family: 'goldsrc');
      final json = core.encodeStaticFeedJson(gameKey: game.key, updated: now, rows: [
        for (var i = 1; i < 4; i++)
          core.ServerRecord(name: 'Server $i', game: game.name, players: 1, max: 32, map: 'de_dust2', pingMs: 0, host: '8.8.4.$i', port: 27015),
      ]);
      Map<String, String>? asked;
      net.webAll = (_, h) {
        asked = h;
        return core.HttpAnswer(200, Uint8List.fromList(utf8.encode(json)), headers: const {'content-encoding': 'gzip'});
      };
      final feed = core.StaticFeed(core.QueryEnv(catalog: cat, net: net, clock: clock), wallNow: () => now);
      expect(await feed.fetch('https://lists.example.org/v1', game), hasLength(3), reason: feed.lastStop);
      expect(asked!.containsKey('accept-encoding'), !_web);
    });

    test('a traceroute in the browser says why not', () async {
      expect((await core.TracerouteSession('192.0.2.1').discover()).error, contains('browser'));
    }, skip: _web ? false : 'the desktop would send packets');
  });

  group('platform', () {
    test('settings written and read again; a broken file gives the defaults', () {
      final fs = MemFs();
      final store = SettingsStore(fs: fs, dir: '/data')..load();
      store.current.set('ui.skin', '2003');
      fs.writeAtomic(store.path, utf8.encode(jsonEncode(store.current.toJson())));
      expect((SettingsStore(fs: fs, dir: '/data')..load()).current.get('ui.skin'), '2003');
      fs.write(store.path, utf8.encode('{broken'));
      // the web build takes its own default error line here
      final broken = _web ? SettingsStore(fs: fs, dir: '/data') : SettingsStore(fs: fs, dir: '/data', errorLine: (_) {});
      expect((broken..load()).current.get('ui.skin'), '');
    });

    test('links, addresses, versions, texts', () {
      expect(DeepLink.parse('rehlsw://join/[FE80::1]:27015?game=cs')?.host, 'fe80::1');
      expect([isLanHost('192.168.1.4'), isLanHost('fd00::1'), isLanHost('8.8.8.8')], [true, true, false]);
      final gate = LinkGate(FakeClock());
      expect([for (var i = 0; i < 7; i++) gate.take()].where((x) => x), hasLength(LinkGate.perMinute));
      expect(UpdateFlow.reasonOf(LookError('no answer'), 'plain'), 'no answer');
      expect(Version.parse('1.2.10')! > Version.parse('1.2.9')!, isTrue);
      expect(Skins.byName(Skins.retro), isNotNull);
      expect(SizePreset.of('large'), same(SizePreset.large));
    });

    test('SHA-256, P-256 signatures and AES-GCM', () {
      expect(sha256Hex(utf8.encode('abc')), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
      // RFC 6979 A.2.5, P-256 with SHA-256, message "sample". No fresh key: Random.secure() does not start under the node
      // preamble of the test runner
      List<int> hex(String s) => [for (var i = 0; i < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)];
      final pub = base64.encode(hex('3059301306072a8648ce3d020106082a8648ce3d03010703420004'
          '60fed4ba255a9d31c961eb74c6356d68c049b8923b61fa6ce669622e60f29fb6'
          '7903fe1008b8bc99a41ae9e95628bc64f2f1b20c2d7e9f5177a3c294d4462299'));
      final sig = hex('efd48b2aacb6a8fd1140dd9cd45e81d69d2c877b56aaf991c34d0ea84eaf3716'
          'f7cb1c942d657c41d436c7a1b6e29f65f3e900dbb9aff4064dc4ab2f843acda8');
      expect(verifyP256(utf8.encode('sample'), sig, pub), isTrue);
      expect(verifyP256(utf8.encode('samplE'), sig, pub), isFalse);
      final data = utf8.encode('list');
      final k = List.filled(32, 7), n = List.filled(12, 9);
      final sealed = aesGcm(true, k, n, data, const [])!;
      expect(aesGcm(false, k, n, sealed, const []), data);
      sealed[0] ^= 1;
      expect(aesGcm(false, k, n, sealed, const []), isNull);
    });
  });
}
