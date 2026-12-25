// Free standalone games end to end. 08 G19c (an installed program's own icon where its game ships none, read by
// peIconOf), 08 G24a (OpenArena moved out of Quake 3).
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import '../../packages/rehlsw_core/test/golden/pe_build.dart' show buildPe;
import 'library_test.dart' show library;
import 'support.dart';

Uint8List _ico(String n) => File('../packages/rehlsw_core/test/fixtures/iconexe/$n.ico').readAsBytesSync();

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('rehlsw-pe-'));
  tearDown(() => tmp.deleteSync(recursive: true));

  LibraryEntry entry(String id, String key, String exe) => LibraryEntry(id: id)
    ..gameKey = key
    ..title = catalog.byKey(key)!.name
    ..exePath = exe;

  /// A real 2x2 picture: the test needs the reading and the files, not the engine's decoder.
  Future<RgbaImage?> decode(Uint8List png) async => png.length > 8 && png[1] == 0x50 ? RgbaImage(2, 2, Uint8List(16)..fillRange(0, 16, 200)) : null;

  test('G19c: the icon of an installed program is read once and kept as two pictures', () async {
    final exe = '${tmp.path}/q3rally.x86_64.exe';
    File(exe).writeAsBytesSync(buildPe(_ico('big-first')));
    final plain = '${tmp.path}/noicon.exe';
    File(plain).writeAsBytesSync(buildPe(null));
    final lib = library(entries: [
      entry('11111111-1111-4111-8111-111111111111', 'q3rally', exe),
      entry('22222222-2222-4222-8222-222222222222', 'q3rally', plain),
      entry('33333333-3333-4333-8333-333333333333', 'quake3', exe),
      entry('44444444-4444-4444-8444-444444444444', 'smokinguns', exe)..iconFile = '${tmp.path}/own-32.png',
    ]);
    final dir = '${tmp.path}/icons';
    final shipped = {catalog.byKey('quake3')!.name};
    expect(await lib.readProgramIcons(dir, shipped.contains, decode: decode), 1);
    final name = lib.programIcons['11111111-1111-4111-8111-111111111111']!;
    expect(name, startsWith('file:$dir${Platform.pathSeparator}exe-11111111-1111-4111-8111-111111111111-'));
    final base = name.substring(5);
    expect(File('$base-16.png').existsSync() && File('$base-32.png').existsSync(), isTrue);
    // no icon in the program, a game with its own shipped picture, a picture of the user's: nothing read
    expect(lib.programIcons.keys, ['11111111-1111-4111-8111-111111111111']);
    expect(lib.programIcon(catalog.byKey('q3rally')!.name), name);
    // the next start takes the kept pictures without reading the program again
    final again = library(entries: [entry('11111111-1111-4111-8111-111111111111', 'q3rally', exe)]);
    var decoded = 0;
    expect(await again.readProgramIcons(dir, shipped.contains, decode: (b) async => (decoded++, await decode(b)).$2), 0);
    expect(decoded, 0);
    expect(again.programIcons.values, [name]);
    // a changed program is read again
    File(exe).writeAsBytesSync(buildPe(_ico('small-first')));
    File(exe).setLastModifiedSync(DateTime(2020));
    final third = library(entries: [entry('11111111-1111-4111-8111-111111111111', 'q3rally', exe)]);
    expect(await third.readProgramIcons(dir, shipped.contains, decode: decode), 1);
    expect(third.programIcons.values.single, isNot(name));
  });

  test('G19c: a broken or huge program gives no icon and no error', () async {
    final bad = '${tmp.path}/bad.exe';
    File(bad).writeAsBytesSync([0x4D, 0x5A, ...List<int>.filled(300, 0xFF)]);
    final lib = library(entries: [entry('55555555-5555-4555-8555-555555555555', 'q3rally', bad)]);
    expect(await lib.readProgramIcons('${tmp.path}/icons', (_) => false, decode: decode), 0);
    expect(lib.programIcons, isEmpty);
  });

  test('G19c: order of pictures: own shipped, program, parent', () {
    final m = model();
    final old = ServersModel.iconExists;
    addTearDown(() => ServersModel.iconExists = old);
    ServersModel.iconExists = (n) => n == 'quake3' || n == 'xonotic' || n.startsWith('file:');
    m.programIconOf = (g, _) => g == catalog.byKey('smokinguns')!.name || g == catalog.byKey('xonotic')!.name ? 'file:/icons/exe-1' : '';
    // Smokin' Guns ships no picture here: its program's icon, not the Quake 3 parent
    expect(m.iconOf(catalog.byKey('smokinguns')!.name), 'file:/icons/exe-1');
    // Q3Rally without a program icon: the parent
    expect(m.iconOf(catalog.byKey('q3rally')!.name), 'quake3');
    // a shipped picture of the game itself wins
    expect(m.iconOf(catalog.byKey('xonotic')!.name), 'xonotic');
    expect(m.ownIconShipped(catalog.byKey('xonotic')!.name), isTrue);
    expect(m.ownIconShipped(catalog.byKey('smokinguns')!.name), isFalse);
  });

  test('G24a: an OpenArena entry installed as a Quake 3 client becomes an OpenArena entry', () {
    final lib = library(entries: [
      LibraryEntry(id: '66666666-6666-4666-8666-666666666666')
        ..gameKey = 'quake3'
        ..title = catalog.byKey('quake3')!.name
        ..clientName = 'OpenArena'
        ..exePath = '/games/Quake3/openarena-0.8.8/openarena.exe',
      LibraryEntry(id: '77777777-7777-4777-8777-777777777777')
        ..gameKey = 'quake3'
        ..title = catalog.byKey('quake3')!.name
        ..clientName = 'Quake3e'
        ..exePath = '/games/Quake3/quake3e.x64.exe',
    ])
      ..repairEntries();
    final oa = lib.lib.entries.first, q3 = lib.lib.entries.last;
    expect(oa.gameKey, 'openarena');
    expect(oa.clientName, startsWith('OpenArena'));
    expect(oa.title, catalog.byKey('openarena')!.name);
    expect(q3.gameKey, 'quake3');
    expect(lib.installed, containsAll([catalog.byKey('openarena')!.name, catalog.byKey('quake3')!.name]));
  });

  // G38, G39, G39a: the free standalone clients are pinned; an update comes with a newer client file of the same game only
  test('G39a: a pinned client is offered the newer spec of its own game, never another game of its host', () async {
    final lib = library();
    Future<ReleaseAsset> resolve(String s) async => ReleaseAsset(url: 'https://x.test/a', size: 1, sha256: 'b' * 64, release: 'new', name: 'a.zip');
    // every new client: as shipped, nothing is offered
    for (final key in ['q3rally', 'smokinguns', 'unvanquished', 'teeworlds', 'redeclipse', 'assaultcube', 'sauerbraten', 'urbanterror']) {
      for (final m in lib.clientsOf(key).where((m) => m.steamApp == 0)) {
        expect(await clientOfferFor(m.source, '', '', lib.shippedSpecs(key), resolve), isNull, reason: m.name);
      }
    }
    // an older pinned Q3Rally release on GitHub gets the shipped one, never another GitHub game
    final q3rOld = 'github:Q3Rally-Team/q3rally/Q3Rally-v0.8.0-windows-x86_64.zip@v0.8.0#${'c' * 64}';
    final offer = await clientOfferFor(q3rOld, '', 'c' * 64, lib.shippedSpecs('q3rally'), resolve);
    expect(offer!.spec, lib.clientsOf('q3rally').first.source);
    expect(lib.shippedSpecs('q3rally').where((s) => s.contains('teeworlds')), isEmpty);
  });
}
