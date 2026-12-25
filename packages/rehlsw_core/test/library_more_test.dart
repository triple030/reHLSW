/// Hand cases of 08-library parts without golden data: uninstall with script, traces and progress (G3), the options model (G23),
/// the licence page (G35), the Quake shareware data (G36).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/library_adapter.dart' show MemTransport, answer;
import 'library_test.dart' show makeZip;

void extrasTests() {
  group('licence page (G35)', () {
    final page = '<html><head><style>p{color:red}</style><script>alert("x")</script></head><body><h1>Menu</h1>'
        '<div>END USER LICENSE AGREEMENT</div><p>1.  You may play.</p><p>2.  You may &amp; must not sell it.</p><!-- hidden -->'
        '<p>${'Long text of the terms that goes on and on. ' * 6}</p><div>Footer links</div></body></html>';
    test('an allowed page as paragraphs, scripts and tags out, start and end markers', () async {
      final d = Downloader(MemTransport({'https://www.etlegacy.com/eula': (h) => answer(200, utf8.encode(page))}));
      final l = await licenceLines(d, 'https://www.etlegacy.com/eula', start: 'END USER', end: 'Footer');
      expect(l.first, 'END USER LICENSE AGREEMENT');
      expect(l, contains('1. You may play.'));
      expect(l.any((x) => x.startsWith('2. You may & must not sell it.')), isTrue, reason: 'entities decoded; a line without an empty line after it runs on');
      expect(l.join(' '), isNot(contains('alert')));
      expect(l.join(' '), isNot(contains('Footer')));
      expect(l.join(' '), isNot(contains('Menu')));
      expect([licenceAgree, licenceDisagree], ['I Agree', 'I Disagree']);
    });

    test('other hosts are only opened, broken pages say so, 2 MB at most', () async {
      final d = Downloader(MemTransport({
        'https://github.com/x/LICENSE': (h) => answer(500, const []),
        'https://www.moddb.com/big': (h) => DownloadResponse(200, const {}, Stream.fromIterable([for (var i = 0; i < 5; i++) utf8.encode('<p>${'a' * (1 << 20)}</p>')])),
      }));
      expect(await licenceLines(d, 'https://evil.example/eula'), ['The license is on the page of evil.example.', 'Open the license page to read it.']);
      expect(await licenceLines(d, 'http://www.etlegacy.com/eula'), hasLength(2));
      expect((await licenceLines(d, 'https://github.com/x/LICENSE')).first, startsWith('The license text could not be loaded'));
      final big = await licenceLines(d, 'https://www.moddb.com/big');
      expect(big.join().length, lessThanOrEqualTo(maxLicencePage));
      expect(licenceTextLines('<p>x</p>', start: 'missing').first, contains('license text not found'));
    });
  });

  group('Quake shareware data (G36)', () {
    final pak = Uint8List.fromList(List.generate(3 << 20, (i) => i % 251));
    final pakSha = sha256Hex(pak);
    final zip = makeZip([('ID1/PAK0.PAK', pak, true), ('ID1/readme.txt', utf8.encode('shareware'), false)]);
    String rel(String digest) => jsonEncode({
          'tag_name': 'qsw',
          'assets': [
            {'name': 'qsw106.zip', 'size': zip.length, 'browser_download_url': 'https://github.com/nQuake/distfiles/releases/download/qsw/qsw106.zip', 'digest': 'sha256:$digest'}
          ]
        });
    LibraryEntry game() => LibraryEntry(id: '00000000-0000-0000-0000-000000000001')
      ..gameKey = 'quakeworld'
      ..path = 'C:/Games/ezQuake';
    MemTransport net(String digest) => MemTransport({
          'https://api.github.com/repos/nQuake/distfiles/releases/latest': (h) => answer(200, utf8.encode(rel(digest))),
          'https://github.com/nQuake/distfiles/releases/download/qsw/qsw106.zip': (h) => answer(200, zip),
        });

    test('08 G36a the question names the client it asks for, not ezQuake for every one', () {
      for (final c in const ['ezQuake', 'nQuake', 'unezQuake']) {
        expect(QuakeShareware.question(game()..clientName = c).first, '$c needs the Quake data (id1/pak0.pak).');
      }
      expect(QuakeShareware.question(game()..title = 'My QuakeWorld').first, 'My QuakeWorld needs the Quake data (id1/pak0.pak).');
      expect(QuakeShareware.question(game()).first, 'This client needs the Quake data (id1/pak0.pak).');
    });

    test('asked first, the one file taken out, size and SHA-256 checked, nothing left behind', () async {
      final fs = MemLibFs()..mkdirs('C:/Games/ezQuake');
      final g = game();
      expect(QuakeShareware.missing(fs, g), isTrue);
      expect(QuakeShareware.question(g).last, 'C:/Games/ezQuake/id1');
      final t = net(sha256Hex(zip));
      final err = await QuakeShareware.install(fs, g, ReleaseResolver(t, fs, 'C:/cache', nowMs: () => 0), Downloader(t), ioChunkInflater,
          expectSize: pak.length, expectSha256: pakSha);
      expect(err, isNull);
      expect(fs.read(QuakeShareware.pakPath(g), max: 1 << 30), pak);
      expect(fs.files('C:/Games/ezQuake/id1'), ['pak0.pak'], reason: 'the archive and the part are gone');
      expect(QuakeShareware.missing(fs, g), isFalse);
      expect(QuakeShareware.missing(MemLibFs(), game()..gameKey = 'quake'), isFalse);
      expect(QuakeShareware.pakSize, 18689235);
    });

    test('another file in the archive, a changed archive, the real size rule', () async {
      final fs = MemLibFs();
      final t = net(sha256Hex(zip));
      final r = ReleaseResolver(t, fs, 'C:/cache', nowMs: () => 0);
      expect(await QuakeShareware.install(fs, game(), r, Downloader(t), ioChunkInflater, expectSize: pak.length, expectSha256: '0' * 64),
          'The file in the archive is not the shareware pak0.pak.');
      expect(await QuakeShareware.install(fs, game(), r, Downloader(t), ioChunkInflater), 'The file in the archive has another size.');
      expect(fs.exists(QuakeShareware.pakPath(game())), isFalse);
      final bad = net('1' * 64);
      expect(await QuakeShareware.install(fs, game(), ReleaseResolver(bad, MemLibFs(), 'C:/c2', nowMs: () => 0), Downloader(bad), ioChunkInflater,
          expectSize: pak.length, expectSha256: pakSha), contains('differs from the announced one'));
      expect(fs.fileData.keys.where((k) => k.startsWith('C:/Games/')), isEmpty);
    });
  });
}

void uninstallTests() {
  group('uninstall (G3, G3a)', () {
    late MemLibFs fs;
    late Library lib;
    const id = '00000000-0000-0000-0000-000000000001';
    setUp(() {
      fs = MemLibFs();
      lib = Library(fs, 'C:/data');
      for (var i = 0; i < 450; i++) {
        fs.put('C:/Games/ioquake3/baseq3/pak$i.pk3', Uint8List(100));
      }
      fs
        ..put('C:/Games/ioquake3/.rehlsw-game', utf8.encode('quake3'))
        ..put('C:/Games/ioquake3/ioquake3.exe', Uint8List(1000))
        ..put('C:/Games/ioquake3/missionpack/pak0.pk3', Uint8List(10))
        ..put('C:/Users/me/AppData/Q3/q3config.cfg', [1])
        ..put('C:/Windows/System32/msvcr100.dll', [1])
        // what an older build or another program may have left: a script in the folder, a trace file in the data folder
        ..put('C:/Games/ioquake3/.rehlsw-uninstall.bat', utf8.encode('del /q C:\\Users\\me'))
        ..put('C:/Games/ioquake3/.rehlsw-uninstall.ps1', utf8.encode('Remove-Item C:\\Users\\me -Recurse'))
        ..put('C:/Games/ioquake3/.rehlsw-uninstall.sh', utf8.encode('rm -rf ~'))
        ..put('C:/data/manifests/$id.json', utf8.encode(jsonEncode([
          {'Kind': 'file', 'Value': 'C:/Users/me/AppData/Q3/q3config.cfg'},
          {'Kind': 'dir', 'Value': 'C:/Users/me/AppData/Q3'},
          {'Kind': 'registry', 'Value': r'HKCU\Software\ioq3'},
        ])));
      lib
        ..add(LibraryEntry(id: id)..path = 'C:/Games/ioquake3')
        ..add(LibraryEntry(id: '00000000-0000-0000-0000-000000000002')
          ..path = 'C:/Games/ioquake3/missionpack'
          ..title = 'Team Arena')
        ..add(LibraryEntry(id: '00000000-0000-0000-0000-000000000003')
          ..path = 'C:/Games/Quake3'
          ..manual = true);
    });

    test('08 G3: the folder file by file with progress, nested entries go', () async {
      final u = Uninstaller(lib);
      final prog = <double>[];
      final log = <String>[];
      expect(await u.uninstall(id, progress: (f, _) => prog.add(f), log: log.add), isNull);
      expect(fs.dirExists('C:/Games/ioquake3'), isFalse);
      expect(log.where((l) => l.startsWith('Removed C:/Games/ioquake3/baseq3')).length, 1);
      for (var i = 1; i < prog.length; i++) {
        expect(prog[i], greaterThanOrEqualTo(prog[i - 1]));
      }
      expect(prog.last, 1);
      expect(lib.entries.map((e) => e.id), ['00000000-0000-0000-0000-000000000003'], reason: 'Team Arena inside the folder left the list too');
    });

    test('08 G3a: no script of the folder runs and no trace file is followed: nothing outside the folder is touched', () async {
      final log = <String>[];
      expect(await Uninstaller(lib).uninstall(id, log: log.add), isNull);
      expect(fs.dirExists('C:/Games/ioquake3'), isFalse, reason: 'the old scripts go with the folder, as files');
      expect(fs.exists('C:/Users/me/AppData/Q3/q3config.cfg'), isTrue, reason: 'a file a trace named stays');
      expect(fs.exists('C:/Windows/System32/msvcr100.dll'), isTrue);
      expect(fs.exists('C:/data/manifests/$id.json'), isTrue, reason: 'the trace file is not read, not written, not removed');
      expect(log.where((l) => l.contains('script') || l.contains('Leftovers')), isEmpty);
      // the core has no way to start a program at an uninstall, and no reader of manifests/
      final src = File('lib/src/library/library_uninstall.dart').readAsStringSync();
      for (final gone in const ['Process', 'manifests', 'registry', 'rehlsw-uninstall', 'powershell', 'cmd']) {
        expect(src.contains(gone), isFalse, reason: gone);
      }
    });

    test('a manual entry deletes nothing; no marker, no delete', () async {
      final u = Uninstaller(lib);
      fs.put('C:/Games/Quake3/quake3.exe', [1]);
      expect(await u.uninstall('00000000-0000-0000-0000-000000000003'), isNull);
      expect(fs.exists('C:/Games/Quake3/quake3.exe'), isTrue);
      fs.delete('C:/Games/ioquake3/.rehlsw-game');
      expect(await u.uninstall(id), isNull);
      expect(fs.exists('C:/Games/ioquake3/ioquake3.exe'), isTrue, reason: 'no marker: not a game reHLSW installed');
      expect(fs.exists('C:/Games/ioquake3/.rehlsw-uninstall.bat'), isTrue);
    });
  });
}

Uint8List _verExe(String v) {
  final b = BytesBuilder()..add(Uint8List(64));
  for (final c in 'FileVersion\x00'.codeUnits) {
    b.add([c, 0]);
  }
  while (b.length % 4 != 0) {
    b.addByte(0);
  }
  for (final c in '$v\x00'.codeUnits) {
    b.add([c, 0]);
  }
  return b.takeBytes();
}

void optionsTests() {
  group('options (G23)', () {
    final cat = Catalog.build(DirCatalogFiles('${_root()}/data'));
    test('preset, program hint, Half-Life version by hand renames the title, all mods follow the program, list switches', () {
      final fs = MemLibFs()
        ..put(r'C:\HL\hl.exe', _verExe('1, 1, 1, 0'))
        ..put(r'D:\HL2\hl.exe', _verExe('1, 1, 1, 0'));
      final lib = Library(fs, 'C:/d');
      final base = LibraryEntry(id: '00000000-0000-0000-0000-000000000001')
        ..title = 'Half-Life (WON 1.1.1.0)'
        ..exePath = r'C:\HL\hl.exe'
        ..gameKey = 'halflife_won';
      final mod = LibraryEntry(id: '00000000-0000-0000-0000-000000000002')
        ..title = 'Day of Defeat (WON 1.1.1.0)'
        ..exePath = r'C:\HL\hl.exe'
        ..workingDirectory = r'C:\HL'
        ..launchOptions = '-game dod'
        ..gameKey = 'halflife_won';
      lib.entries.addAll([base, mod]);
      final o = GameOptions(cat, fs, base);
      expect([o.windowTitle(lib.shownTitle(base)), o.presetNote()], ['Options - Half-Life', 'Used to join Half-Life (WON) servers.']);
      expect(GameOptions(cat, fs, LibraryEntry(id: '00000000-0000-0000-0000-000000000009')).presetNote(), GameOptions.notAssigned);
      final d = OptionsDraft(o, lib);
      expect([d.isMod, d.hasMods, d.listText, d.exeHint('Steam')], [false, true, 'List mods as individual games', '']);
      expect(d.versionItems().first, 'Detected: 1.1.1.0');
      expect(d.versionItems().length, GameVersions(fs, catalog: cat).known().length + 1);
      final i = GameVersions(fs, catalog: cat).known().indexWhere((x) => x.$1 == '1.0.1.6');
      d
        ..pickVersion(i + 1)
        ..exe = r'D:\HL2\hl.exe'
        ..allMods = true
        ..listed = false;
      d.apply();
      expect([base.goldVersion, base.title, base.listMods, base.exePath], ['1.0.1.6', 'Half-Life (WON 1.0.1.6)', false, r'D:\HL2\hl.exe']);
      expect([mod.exePath, mod.workingDirectory], [r'D:\HL2\hl.exe', r'D:\HL2'], reason: 'the mod follows with its working folder');
      expect(base.showVersion, isNull, reason: 'Show version is written only when touched');
      final dm = OptionsDraft(GameOptions(cat, fs, mod), lib);
      expect([dm.isMod, dm.listText], [true, 'List as individual game']);
      dm
        ..showVersion = true
        ..listed = false
        ..exe = ''
        ..launcher = 'steam';
      expect(dm.exeHint('Steam'), 'Steam starts this game.');
      dm.apply();
      expect([mod.showVersion, mod.listed, mod.useSteam], [true, false, true]);
      expect(fs.writes, greaterThan(0));
    });

    test('08 G13b a Steam find without a program starts and joins by Steam whatever an older save says', () {
      final fs = MemLibFs();
      // as a Steam library find saved by an older options window: no program, Launcher "", UseSteam false
      final g = LibraryEntry(id: '00000000-0000-0000-0000-000000000003')
        ..title = 'Quake Live'
        ..gameKey = 'quakelive'
        ..steamAppId = 282440
        ..launcher = ''
        ..joinLauncher = ''
        ..useSteam = false;
      final lib = Library(fs, 'C:/d')..entries.add(g);
      expect([startsUsingSteam(g), startsDirect(g)], [true, false]);
      expect(joinEntryOf(g).useSteam, isTrue);
      final d = OptionsDraft(GameOptions(cat, fs, g), lib);
      expect([d.launcher, d.joinLauncher], ['steam', 'steam'], reason: 'never "Game executable" without a program');
      expect(d.exeHint('Steam'), 'Steam starts this game.');
      d.apply();
      expect([g.launcher, g.useSteam, startsUsingSteam(g)], ['steam', true, true]);
      // a program chosen later: Game executable starts it (G13a)
      fs.put(r'C:\QL\quakelive_steam.exe', [1]);
      final p = OptionsDraft(GameOptions(cat, fs, g), lib)
        ..exe = r'C:\QL\quakelive_steam.exe'
        ..launcher = '';
      p.apply();
      expect([startsDirect(g), startsUsingSteam(g)], [true, false]);
      // Join servers with follows the start choice while it was never set
      final n = LibraryEntry(id: '00000000-0000-0000-0000-000000000004')
        ..gameKey = 'quakelive'
        ..steamAppId = 282440;
      expect(OptionsDraft(GameOptions(cat, fs, n), Library(fs, 'C:/e')..entries.add(n)).joinLauncher, 'steam');
    });

    test('08 G13c a join goes the way Join servers with says; Steam HL/mods with hl.exe always join via executable', () {
      LibraryEntry css({String? start, String? join, bool? steam}) => LibraryEntry(id: '00000000-0000-0000-0000-000000000005')
        ..gameKey = 'cs_source'
        ..exePath = r'C:\Steam\steamapps\common\Counter-Strike Source\hl2.exe'
        ..steamAppId = 240
        ..launcher = start
        ..joinLauncher = join
        ..useSteam = steam;
      (bool, bool) way(LibraryEntry g) => (joinEntryOf(g).useSteam, joinEntryOf(g).direct);
      expect(way(css(start: 'steam', steam: true)), (true, false), reason: 'never set: the start choice, Steam');
      expect(way(css()), (true, false), reason: 'a Steam copy never set joins by Steam');
      expect(way(css(start: 'steam', join: '', steam: true)), (false, true), reason: 'Game executable chosen for the join');
      expect(way(css(start: '', join: 'steam', steam: false)), (true, false), reason: 'Steam chosen for the join, the start by the program');
      expect(way(css(start: '', steam: false)), (false, true), reason: 'never set: the start choice, the program');
      final hl = LibraryEntry(id: '00000000-0000-0000-0000-000000000008')
        ..gameKey = 'halflife_steam'
        ..exePath = r'C:\Steam\steamapps\common\Half-Life\hl.exe'
        ..steamAppId = 70
        ..launcher = 'steam'
        ..joinLauncher = 'steam'
        ..useSteam = true;
      expect(way(hl), (false, true), reason: 'Steam Half-Life / HL mods with hl.exe always join via executable');
      final sven = LibraryEntry(id: '00000000-0000-0000-0000-000000000006')
        ..gameKey = 'svencoop'
        ..exePath = r'C:\Steam\steamapps\common\Sven Co-op\svencoop.exe';
      expect(way(sven), (false, true), reason: 'Sven Co-op with svencoop.exe always joins directly via executable');
      final tf2 = LibraryEntry(id: '00000000-0000-0000-0000-000000000008')
        ..gameKey = 'teamfortress2'
        ..exePath = r'C:\Steam\steamapps\common\Team Fortress 2\tf_win64.exe';
      expect(way(tf2), (true, false), reason: 'a Steam copy with its program joins by Steam by default');
      final none = LibraryEntry(id: '00000000-0000-0000-0000-000000000007')
        ..gameKey = 'quakelive'
        ..steamAppId = 282440
        ..joinLauncher = '';
      expect(way(none), (true, false), reason: 'without a program by Steam');
      expect(joinsUsingSteam(css(start: 'steam', join: '', steam: true)), isFalse);
      expect(joinsUsingSteam(hl), isFalse);
    });

    test('join mode of a launcher game goes into the settings; config program and sizes', () {
      final fs = MemLibFs()..put('C:/A3/arma3.exe', [1]);
      final g = LibraryEntry(id: '00000000-0000-0000-0000-000000000001')
        ..exePath = 'C:/A3/arma3.exe'
        ..gameKey = 'arma3'
        ..path = 'C:/A3';
      final lib = Library(fs, 'C:/d')..entries.add(g);
      final settings = <String, String>{};
      final d = OptionsDraft(GameOptions(cat, fs, g), lib, settings: settings, launcherGame: true)..joinMode = 'launcher';
      d.apply();
      expect(settings, {'join.mode.arma3': 'launcher'});
      d
        ..joinMode = ''
        ..apply();
      expect(settings, isEmpty);
      expect(joinModeNames.length, joinModes.length);
      final o = GameOptions(cat, fs, g);
      expect([o.configNote('C:/A3/missing.exe'), o.configNote('C:/A3/arma3.exe')], [GameOptions.missingFile, '']);
      expect([d.location(), d.sizeLine(5 << 30), d.sizeLine(320 << 20), formatSize(12 * 1024)], ['Location: C:/A3', 'Size on disk: 5.0 GB', 'Size on disk: 320 MB', '12 KB']);
      expect(o.setGoldVersion('1.2'), isFalse);
    });
  });
}

String _root() {
  var d = Directory.current.absolute;
  while (!Directory('${d.path}/data/games').existsSync()) {
    d = d.parent;
  }
  return d.path;
}


void main() {
  uninstallTests();
  optionsTests();
  extrasTests();

  test('options parameters (G23): on when their values stand in the launch options; switching adds at the end or takes out', () {
    const p = TemplateParam('-noforcemaccel', ['-noforcemaccel'], '', '');
    const two = TemplateParam('-zone 4096', ['-zone', '4096'], '', '');
    expect(GameOptions.paramOn(p, '-console -noforcemaccel'), isTrue);
    expect(GameOptions.paramOn(two, '-zone 2048'), isFalse);
    expect(GameOptions.setParam(two, '-console', true), '-console -zone 4096');
    expect(GameOptions.setParam(p, '-noforcemaccel -console -noforcemaccel', false), '-console');
  });
}
