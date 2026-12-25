/// Parity with the old app: core lines of docs/qa/2026-12-02/old-app-inventory.tsv that had no test.
/// Each case names its inventory line; the expected text is the old app's (src/shared, read only).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart' show lanInflate;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/library_adapter.dart' show MemTransport, answer;
import 'golden/catalog_adapter.dart' show shippedCatalog;
import 'golden/rcon_adapter.dart' show b, ff, setOf;
import 'library_test.dart' show makeZip;
import 'rcon_test.dart' show errOf;

Uint8List _b(String s) => Uint8List.fromList(utf8.encode(s));

Future<MasterResult> _run(Future<MasterResult> Function(QueryEnv env) f, FakeNetwork Function(FakeClock) net, [Catalog? cat]) async {
  final clock = FakeClock();
  final env = QueryEnv(catalog: cat ?? Catalog.build(MapCatalogFiles({'games/index.yml': 'files: []\n'})), net: net(clock), clock: clock);
  return clock.run(() => f(env));
}

void main() {
  final d = GameDef(key: 'g', name: 'G', family: 'goldsrc');

  group('master notes (old src/shared/masters)', () {
    test('1851, 1853: Xash list: no https list in the files keeps the default https list; empty list note', () async {
      final cat = Catalog.build(MapCatalogFiles({'games/index.yml': 'files:\n  - _m.yml\n', 'games/_m.yml': 'master-lists:\n  xash:\n    - http://evil.example/\n'}));
      final asked = <String>[];
      final r = await _run((env) => xashMaster(env, d, 'xash:valve'), (c) => FakeNetwork(c)
        ..webAll = (u, _) {
          asked.add(u);
          return HttpAnswer(200, _b('# nothing\n'));
        }, cat);
      expect(asked, ['${xashBase}servers/valve'], reason: 'an http list is never asked (old: "The Xash list address must be https.")');
      expect(r.note, 'The Xash list has no servers of this game right now.');
    });
    test('1825, 1826, 1828: Plutonium answered N, no servers', () async {
      var r = await _run((env) => plutoniumMaster(env, d, 'plutonium:iw5mp'), (c) => FakeNetwork(c)..webAll = (u, _) => HttpAnswer(503, Uint8List(0)));
      expect(r.note, 'The Plutonium list answered 503.');
      r = await _run((env) => plutoniumMaster(env, d, 'plutonium:iw5mp'), (c) => FakeNetwork(c)..webAll = (u, _) => HttpAnswer(200, _b('[]')));
      expect(r.note, 'The Plutonium list has no servers of this game right now.');
    });
    test('1819, 1820, 1822: OpenRA answered N, no games of this mod', () async {
      var r = await _run((env) => openRaMaster(env, d, 'openra:ra'), (c) => FakeNetwork(c)..webAll = (u, _) => HttpAnswer(404, Uint8List(0)));
      expect(r.note, 'The OpenRA list answered 404.');
      r = await _run((env) => openRaMaster(env, d, 'openra:ra'), (c) => FakeNetwork(c)..webAll = (u, _) => HttpAnswer(200, _b('[]')));
      expect(r.note, 'The OpenRA list has no games of this mod right now.');
      final cat = Catalog.build(MapCatalogFiles({'games/index.yml': 'files:\n  - _m.yml\n', 'games/_m.yml': 'master-lists:\n  openra:\n    - http://evil.example/games\n'}));
      r = await _run((env) => openRaMaster(env, d, 'openra:ra'), (c) => FakeNetwork(c), cat);
      expect(r.note, 'The OpenRA list address must be https.');
    });
    test('1815, 1817, 1818: NWN https only, no answer, empty list', () async {
      var r = await _run((env) => nwnMaster(env, d, 'nwn:http://api.example/servers'), (c) => FakeNetwork(c));
      expect(r.note, 'The master address must start with https://');
      r = await _run((env) => nwnMaster(env, d, 'nwn:https://api.example/servers'), (c) => FakeNetwork(c));
      // old: "The NWN master server did not answer: " + the exception text; new: no text of the system
      expect(r.note, 'The NWN master server did not answer.');
      r = await _run((env) => nwnMaster(env, d, 'nwn:https://api.example/servers'), (c) => FakeNetwork(c)..webAll = (u, _) => HttpAnswer(200, _b('[]')));
      expect(r.note, 'The NWN master list is empty.');
    });
    test('1811, 1812: MTA no answer, list not readable', () async {
      var r = await _run((env) => mtaMaster(env, d, 'mta:master.example/x'), (c) => FakeNetwork(c));
      expect(r.note, 'The MTA master server did not answer.');
      r = await _run((env) => mtaMaster(env, d, 'mta:master.example/x'), (c) => FakeNetwork(c)..webAll = (u, _) => HttpAnswer(200, _b('garbage')));
      expect(r.note, 'The MTA master list could not be read.');
    });
    test('1809: 333networks has no servers for this game', () async {
      final r = await _run((env) => networks333Master(env, d, '333:ut'), (c) => FakeNetwork(c)..webAll = (u, _) => HttpAnswer(200, _b('[]')));
      expect(r.note, 'The 333networks master server has no servers for this game.');
    });
    test('1782, 1830, 1831: LAN only game; no WON and no Quake 3 master answered', () async {
      final cat = Catalog.build(MapCatalogFiles({
        'games/index.yml': 'files:\n  - _m.yml\n',
        'games/_m.yml': 'master-lists:\n  won2:\n    - 198.51.100.20\n  dpmaster:\n    - 198.51.100.21\n',
      }));
      Future<String> note(GameDef g) async {
        final clock = FakeClock();
        final env = QueryEnv(catalog: cat, net: FakeNetwork(clock), clock: clock);
        return (await clock.run(() => internetList(env, g))).note;
      }

      expect(await note(GameDef(key: 'lan', name: 'Lan', family: 'q3')), 'There is no online master server for this game yet (LAN only).');
      expect(await note(GameDef(key: 'hl', name: 'Half-Life', family: 'goldsrc', onlineSource: 'won2')), 'No WON master server answered.');
      expect(await note(GameDef(key: 'q3', name: 'Q3', family: 'q3', onlineSource: 'dpmaster:68')), 'No Quake 3 master server answered.');
    });
  });

  group('runtime installers (old src/shared/redist/RedistInstall.cs)', () {
    RedistEntry entry(List<int> file, {String zip = '', List<int>? inner}) => RedistEntry(
          key: 'openal',
          name: 'OpenAL',
          url: 'https://www.openal.org/downloads/oalinst.zip',
          sha256: sha256Hex(file),
          size: file.length,
          signer: 'Creative Labs Inc',
          check: const ['OpenAL32.dll'],
          zipFile: zip,
          zipSha256: inner == null ? '' : sha256Hex(inner),
          zipSize: inner?.length ?? 0,
        );
    RedistInstaller inst(MemLibFs fs, Map<String, DownloadResponse Function(Map<String, String>)> web, {List<String>? reports}) => RedistInstaller(
        fs: fs,
        downloader: Downloader(MemTransport(web)),
        trust: MemTrust(fs, signers: {r'C:\r\openal-oalinst.exe': 'Creative Labs Inc', r'C:\r\openal-oalinst.zip': 'Creative Labs Inc'}),
        start: (e, a, m) async => null,
        dir: r'C:\r',
        inflate: lanInflate);

    test('1945, 1947: HTTP status, bigger than expected', () async {
      final f = [1, 2, 3];
      expect(await inst(MemLibFs(), {'https://www.openal.org/downloads/oalinst.zip': (h) => answer(404, [])}).run(entry(f)), 'Download failed: HTTP 404.');
      expect(await inst(MemLibFs(), {'https://www.openal.org/downloads/oalinst.zip': (h) => answer(200, [1, 2, 3, 4], sizeHeader: false)}).run(entry(f)),
          'The download is bigger than expected.');
    });
    test('1950, 1951, 1952, 1953: not a zip, damaged, checksum of the installer, installer missing', () async {
      final setup = _b('the installer');
      Future<String?> zipRun(List<int> zip, List<int> inner) =>
          inst(MemLibFs(), {'https://www.openal.org/downloads/oalinst.zip': (h) => answer(200, zip)}).run(entry(zip, zip: 'oalinst.exe', inner: inner));
      final notZip = _b('PK? not a zip at all');
      expect(await zipRun(notZip, setup), anyOf('Not a zip file.', 'The zip file is damaged.'));
      final good = makeZip([('oalinst.exe', setup, true)]);
      expect(await zipRun(good, _b('other installer')), anyOf('The zip file is damaged.', 'The checksum of the installer does not match. Nothing was started.'));
      final same = makeZip([('oalinst.exe', _b('the inst4ller'), true)]);
      expect(await zipRun(same, setup), 'The checksum of the installer does not match. Nothing was started.');
      final other = makeZip([('readme.txt', setup, true)]);
      expect(await zipRun(other, setup), 'The installer is missing in the download.');
    });
    test('1938: the status says Checking the signature... before the start', () async {
      final f = [1, 2, 3];
      final said = <String>[];
      final i = RedistInstaller(
          fs: MemLibFs(),
          downloader: Downloader(MemTransport({'https://www.openal.org/downloads/oalinst.exe': (h) => answer(200, f)})),
          trust: MemTrust(MemLibFs(), signers: {r'C:\r\openal-oalinst.exe': 'Creative Labs Inc'}),
          start: (e, a, m) async => null,
          dir: r'C:\r',
          inflate: lanInflate);
      final e = RedistEntry(key: 'openal', name: 'OpenAL', url: 'https://www.openal.org/downloads/oalinst.exe', sha256: sha256Hex(f), size: 3, signer: 's', check: const ['a.dll']);
      await i.run(e, report: (s, _) => said.add(s));
      expect(said, contains('Checking the signature...'));
    });
    test('1954: signature checks need Windows', () => expect(NoInstallerTrust().check('x.exe', 's'), 'Signature checks need Windows.'));
    test('1944: a redirect from https to http is refused', () async {
      final d = Downloader(MemTransport({
        'https://a.example/x.exe': (h) => answer(302, [], headers: {'location': 'http://b.example/x.exe'}),
        'http://b.example/x.exe': (h) => answer(200, [1]),
      }));
      Object? err;
      try {
        await d.open('https://a.example/x.exe');
      } on DownloadRefused catch (e) {
        err = e.message;
      }
      expect(err, 'The download left https.');
    });
  });

  group('game files (old src/shared/games/GameFiles.cs)', () {
    test('1762, 1763, 1765: index or file that ships cannot be read; user index over 256 KB', () {
      var c = Catalog.build(MapCatalogFiles({}));
      expect(c.problems.map((p) => p.detail), contains('Could not read the index that ships with the program.'));
      c = Catalog.build(MapCatalogFiles({'games/index.yml': 'files:\n  - gone.yml\n'}));
      expect(c.problems.map((p) => '${p.file}: ${p.detail}'), contains('games/gone.yml: Could not read the file that ships with the program.'));
      c = Catalog.build(MapCatalogFiles({'games/index.yml': 'files: []\n'}, {'usergames/index.yml': 'files: []\n${'#' * (256 * 1024)}\n'}));
      expect(c.problems.map((p) => p.detail), contains('The index is larger than 256 KB.'));
    });
    test('1776: a manifest without a client', () => expect(checkManifest('clients: []\n', 'x.yml'), 'No client in the file.'));
  });

  test('1858, 1859, 1860: match stats hints (MatchesModel.cs State)', () {
    expect(MatchesFormat.state('HL', false, false), 'Connect and press Start log to count kills, deaths and rounds.');
    expect(MatchesFormat.state('HL', true, false), 'Press Start log to count kills, deaths and rounds.');
    expect(MatchesFormat.state('HL', true, true), 'Waiting for the server log ...');
  });

  test('1856: "Server shutdown" ends the match (MatchesLog.cs)', () {
    final l = MatchLog();
    l.feed('L 12/02/2026 - 10:00:00: Started map "de_dust2" (CRC "1")');
    l.feed('L 12/02/2026 - 10:00:30: "Alice<2><STEAM_0:1:1234><CT>" killed "Bob<3><STEAM_ID_LAN><TERRORIST>" with "m4a1"');
    expect(l.current, isNotNull);
    l.feed('L 12/02/2026 - 10:05:00: Server shutdown');
    expect(l.current, isNull);
    expect(l.finished.single.map, 'de_dust2');
  });

  test('1933: "No rcon password" in a GoldSrc answer means rcon is off (Rcon.cs:241)', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    net.udpServer('127.0.0.1', 27015)
      ..on([...ff, ...b('challenge rcon\n')], [
        [...ff, ...b('challenge rcon 5\n')]
      ])
      ..onPrefix([...ff, ...b('rcon ')], [
        [...ff, ...b('lNo rcon password set\n'), 0]
      ]);
    expect(await errOf(clock, () => RconClient(net, clock, '127.0.0.1', 27015, 'pw', setOf('HL')).exec('status')),
        'Rcon is not enabled on the server (no rcon_password set).');
  });

  test('1917: a game of family tpl without a template (FamiliesTemplate.cs Validate)', () => expect(tplValidate(null), 'No query template.'));

  test('1880: detection of an unknown Quake 3 engine answer names it "Quake 3 engine" (QueryAuto.cs:355)', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final env = QueryEnv(catalog: shippedCatalog(), net: net, clock: clock);
    net.udpServer('127.0.0.1', 27960).on([...ff, ...b('getstatus\n')], [
      [...ff, ...b('statusResponse\n\\sv_hostname\\X\\mapname\\m1\\sv_maxclients\\8\n')]
    ]);
    final f = await clock.run(() => Detector(Queries(env)).detect('127.0.0.1', 27960));
    expect(f?.game, 'Quake 3 engine');
  });

  test('1941: the unpacked setup is missing (RedistInstall.cs:64)', () async {
    final f = [1, 2, 3];
    final fs = MemLibFs();
    final i = RedistInstaller(
        fs: fs,
        downloader: Downloader(MemTransport({'https://download.microsoft.com/x/vc.exe': (h) => answer(200, f)})),
        trust: MemTrust(fs, signers: {r'C:\r\vc-vc.exe': 'Microsoft Corporation'}),
        start: (e, a, m) async => null,
        dir: r'C:\r',
        inflate: lanInflate);
    final e = RedistEntry(key: 'vc', name: 'VC', url: 'https://download.microsoft.com/x/vc.exe', sha256: sha256Hex(f), size: 3, signer: 'Microsoft Corporation',
        check: const ['a.dll'], unpack: 'vcredist.msi');
    expect(await i.run(e), 'The setup of the download is missing.');
  });

  test('1803: Steam key test, another HTTP status (MastersConfig.cs:232 "Steam answered N.")', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock)
      ..names['api.steampowered.com'] = '203.0.113.5'
      ..webAll = (u, _) => HttpAnswer(500, Uint8List(0));
    final r = await clock.run(() => testSteamApiKey(QueryEnv(catalog: shippedCatalog(), net: net, clock: clock), '0' * 32));
    expect(r.note, 'Steam answered HTTP 500');
  });
}
