// 08 G24b, G24d, G24e, G24f, G16c, G27: unezQuake for QuakeWorld, CNQ3 with CPMA, oDFe and DeFRaG for Quake 3,
// ioquakezero for Quake Live. The archive facts
// (file names, sizes, SHA-256, programs by their first bytes) were read from one full download of each
// file (fixtures/more-client-zips.json); nothing of them was started.
import 'dart:convert';
import 'dart:io';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;
import 'golden/library_adapter.dart' show MemTransport, answer;
import 'golden/runner.dart' show repoRoot;

void main() {
  final dir = '${repoRoot().path}/data/gamedownloader';
  List<ClientManifest> all(String os) => [
        for (final f in Directory(dir).listSync().whereType<File>())
          if (f.path.endsWith('.yml')) ...parseManifests(f.readAsStringSync(), f.uri.pathSegments.last, os),
      ];
  final win = all('windows'), linux = all('linux');
  final zips = {
    for (final a in (jsonDecode(File('test/fixtures/more-client-zips.json').readAsStringSync()) as List).cast<Map<String, Object?>>()) a['archive']! as String: a,
  };
  List<String> files(String archive) => (zips[archive]!['files']! as List).cast<String>();
  ClientManifest client(List<ClientManifest> l, String game, String name) => clientsFor(l, game).firstWhere((m) => m.name == name);
  ClientItem item(ClientManifest m, String start) => m.items.firstWhere((i) => i.name.startsWith(start));

  test('08 G24b: unezQuake is a pinned QuakeWorld client', () {
    expect(clientsFor(win, 'quakeworld').map((m) => m.name), ['ezQuake', 'nQuake', 'unezQuake']);
    final w = client(win, 'quakeworld', 'unezQuake'), l = client(linux, 'quakeworld', 'unezQuake');
    expect(w.exe, 'unezquake.exe');
    expect(l.exe, 'unezQuake-x86_64.AppImage');
    expect(w.source, 'github:dusty-qw/unezquake/unezQuake-windows-x64.zip@2.1.2#6910cf6b9d8dc21c76e5edb13a06d3c3a24fc7d45615201c4680b6fb3d3a51cc');
    expect(l.source, 'github:dusty-qw/unezquake/unezQuake-linux-x86_64.zip@2.1.2#d7b69053ebbe0de632dd75655002ad43f10b2c9bb601aab4f7ee29786756012d');
    expect(validFetchSpec(w.source) && validFetchSpec(l.source), isTrue);
    expect(w.isDefault, isFalse);
    // the fork keeps the folders of ezQuake: the start settings and the data rows of the file are its own too
    final ez = client(win, 'quakeworld', 'ezQuake');
    expect(w.presetFile, ez.presetFile);
    expect(w.preset, ez.preset);
    expect(w.connect, ez.connect);
    expect(w.extras.map((i) => i.name), ez.extras.map((i) => i.name));
    expect(w.extras.map((i) => i.name), ['Quake on Steam', 'Quake on GOG']);
    expect(w.extras.every((i) => i.manual), isTrue);
    // the archive of the release holds the one program the client names
    expect(files('unezQuake-windows-x64.zip'), [w.exe]);
    expect(files('unezQuake-linux-x86_64.zip'), [l.exe]);
    expect(placeEntry(w.client!, w.exe, allowPrograms: true), w.exe);
  });

  test('08 G24b: CNQ3 is a further Quake 3 client, pinned, with CPMA and its maps as options never ticked at the start', () {
    expect(clientsFor(win, 'quake3').map((m) => m.name), ['ioquake3', 'Quake3e', 'CNQ3', 'oDFe']);
    final w = client(win, 'quake3', 'CNQ3'), l = client(linux, 'quake3', 'CNQ3');
    expect(w.exe, 'cnq3-x64.exe');
    expect(l.exe, 'cnq3-x64');
    expect(w.info, 'Version 1.53');
    expect(w.isDefault, isFalse);
    expect(w.openFolder, isTrue);
    final zip = zips['cnq3-1.53.zip']!;
    expect(w.source, 'url:https://playmorepromode.com/files/cnq3/cnq3-1.53.zip#${zip['sha256']}');
    expect(l.source, w.source);
    expect(zip['size'], 3519280);
    // every download of the client is pinned by the SHA-256 of the file as it was read
    final mod = item(w, 'CPMA 1.53'), maps = item(w, 'CPMA maps');
    expect(mod.spec, 'url:https://playmorepromode.com/files/cpma/cpma-1.53-nomaps.zip#${zips['cpma-1.53-nomaps.zip']!['sha256']}');
    expect(maps.spec, 'url:https://playmorepromode.com/files/cpma-mappack-full.zip#${zips['cpma-mappack-full.zip']!['sha256']}');
    for (final i in w.downloadable) {
      expect(validFetchSpec(i.spec), isTrue, reason: i.name);
      expect(directParts(i.spec)!.$2, hasLength(64), reason: i.name);
    }
    expect([mod.isDefault, maps.isDefault, mod.group, maps.group], [false, false, 'CPMA', 'CPMA']);
    expect(l.extras.map((i) => i.spec), w.extras.map((i) => i.spec));
    // the patch data of id Software beside the program (baseq3 at the top), behind the license of its maker
    final patch = item(w, 'Patch data pak1 to pak8 (id Software)');
    expect([patch.into, patch.strip, patch.isDefault], ['', 1, true]);
    expect(patch.eula, 'https://ioquake3.org/extras/patch-data/');
    expect(placeEntry(patch, 'quake3-latest-pk3s/baseq3/pak8.pk3'), 'baseq3/pak8.pk3');
  });

  test('08 G25b: each Quake 3 client shows its own patch data row, ticked, unpacked where that client reads baseq3', () {
    const row = 'Patch data pak1 to pak8 (id Software)';
    const place = {'ioquake3': 'ioquake3/baseq3/pak8.pk3', 'Quake3e': 'baseq3/pak8.pk3', 'CNQ3': 'baseq3/pak8.pk3', 'oDFe': 'baseq3/pak8.pk3'};
    for (final os in [win, linux]) {
      for (final m in clientsFor(os, 'quake3')) {
        final rows = m.extras.where((i) => i.name.startsWith('Patch data')).toList();
        expect(rows.map((i) => i.name), [row], reason: m.name);
        final p = rows.single;
        expect(p.isDefault, isTrue, reason: '${m.name} does not start without pak1 to pak8');
        expect(placeEntry(p, 'quake3-latest-pk3s/baseq3/pak8.pk3'), place[m.name], reason: m.name);
        expect([p.eula, p.eulaName], ['https://ioquake3.org/extras/patch-data/', 'id Software EULA'], reason: m.name);
        expect(directParts(p.spec)!.$2, hasLength(64), reason: m.name);
      }
    }
    expect(clientsFor(win, 'quake3').map((m) => m.extras.map((i) => i.name).toList()), [
      [row, 'DeFRaG 1.91.31', 'Quake III Arena on Steam', 'Quake III Arena on GOG'],
      [row, 'DeFRaG 1.91.31', 'Quake III Arena on Steam', 'Quake III Arena on GOG'],
      ['CPMA 1.53', 'CPMA maps', row, 'DeFRaG 1.91.31', 'Quake III Arena on Steam', 'Quake III Arena on GOG'],
      [row, 'DeFRaG 1.91.31', 'Quake III Arena on Steam', 'Quake III Arena on GOG'],
    ]);
  });

  test('08 G33: the real CNQ3 and CPMA archives unpack where the engine reads them, extras without a program', () {
    final w = client(win, 'quake3', 'CNQ3'), l = client(linux, 'quake3', 'CNQ3');
    final zip = files('cnq3-1.53.zip');
    expect(zip, hasLength(8));
    // the client archive: every file at the top, the Windows and the Linux program among them
    expect([for (final n in zip) placeEntry(w.client!, n, allowPrograms: true)], zip);
    expect(zip, containsAll([w.exe, l.exe]));
    expect((zips['cnq3-1.53.zip']!['programs']! as List).length, 6);
    // CPMA: all 122 files below cpma/, none of them a program
    final mod = item(w, 'CPMA 1.53'), modFiles = files('cpma-1.53-nomaps.zip');
    expect(modFiles, hasLength(122));
    expect(zips['cpma-1.53-nomaps.zip']!['programs'], isEmpty);
    final placed = [for (final n in modFiles) placeEntry(mod, n)];
    expect(placed, modFiles);
    expect(placed, everyElement(startsWith('cpma/')));
    expect(placed, contains('cpma/z-cpma-pak153.pk3'));
    expect(placed.every((p) => safeRelative(p!)), isTrue);
    // the maps: 38 pk3 files, into baseq3 as the mod's readme says
    final maps = item(w, 'CPMA maps'), mapFiles = files('cpma-mappack-full.zip');
    expect(mapFiles, hasLength(38));
    expect([for (final n in mapFiles) placeEntry(maps, n)], [for (final n in mapFiles) 'baseq3/$n']);
    expect((zips['cpma-mappack-full.zip']!['unpacked']! as int) < maxUnpackedBytes, isTrue);
    // an extra never brings a program (G32), whatever a later file of the host holds
    for (final bad in ['cpma/cnq3-x64.exe', 'cpma/run.bat', 'cpma/cgame.dll', 'cpma/cnq3-x64', 'cpma/start.sh']) {
      expect(placeEntry(mod, bad), isNull, reason: bad);
      expect(placeEntry(maps, bad), isNull, reason: bad);
    }
  });

  test('08 G27: playmorepromode.com only over https and only with the checksum of the file', () {
    const url = 'https://playmorepromode.com/files/cnq3/cnq3-1.53.zip';
    final sha = 'a' * 64;
    expect(directHosts, contains('playmorepromode.com'));
    expect(fetchSpecFromUrl(url, sha256: sha), 'url:$url#$sha');
    expect(fetchSpecFromUrl(url), isNull);
    // the address that follows the newest file has no checksum to give: never a spec
    expect(fetchSpecFromUrl('https://playmorepromode.com/files/latest/cnq3'), isNull);
    expect(fetchSpecFromUrl(url.replaceFirst('https:', 'http:'), sha256: sha), isNull);
    for (final other in ['www.playmorepromode.com', 'playmorepromode.com.example.org', 'files.playmorepromode.com', 'playmorepromode.org']) {
      expect(fetchSpecFromUrl(url.replaceFirst('playmorepromode.com', other), sha256: sha), isNull, reason: other);
      expect(validFetchSpec('url:${url.replaceFirst('playmorepromode.com', other)}#$sha'), isFalse, reason: other);
    }
    String? check(String item) {
      final t = 'game: quake3\nname: X\nexe: x.exe\nitems:\n  - name: X\n$item    required: yes\n';
      return checkManifest(t, 'x.yml');
    }

    expect(check('    url: $url\n    sha256: $sha\n'), isNull);
    expect(check('    url: $url\n'), isNotNull);
    expect(check('    url: $url\n    sha256: github\n'), isNotNull);
  });

  test('08 G39: an older pinned CNQ3 or unezQuake is offered the newer shipped pin', () async {
    final shipped = [for (final m in clientsFor(win, 'quake3')) if (m.source.isNotEmpty) m.source];
    final cnq3 = client(win, 'quake3', 'CNQ3').source;
    Future<ReleaseAsset> resolve(String s) async => ReleaseAsset(url: 'https://x.test/a', size: 1, sha256: 'b' * 64, release: '2.1.3', name: 'a.zip');
    expect(specOrigin(cnq3), 'url:playmorepromode.com');
    // as shipped: nothing; the mod and the maps of the same host are no client specs and never an "update"
    expect(await clientOfferFor(cnq3, '', directParts(cnq3)!.$2, shipped, resolve), isNull);
    expect(shipped.where((s) => s.contains('cpma')), isEmpty);
    final old = 'url:https://playmorepromode.com/files/cnq3/cnq3-1.52.zip#${'c' * 64}';
    expect((await clientOfferFor(old, '', 'c' * 64, shipped, resolve))!.spec, cnq3);
    // a client of another game on that host would get nothing from Quake 3's list
    expect(await clientOfferFor(old, '', 'c' * 64, [for (final m in clientsFor(win, 'quakeworld')) m.source], resolve), isNull);
    final qwShipped = [for (final m in clientsFor(win, 'quakeworld')) if (m.source.isNotEmpty) m.source];
    final unez = client(win, 'quakeworld', 'unezQuake').source;
    expect(await clientOfferFor(unez, '2.1.2', '6910cf6b9d8dc21c76e5edb13a06d3c3a24fc7d45615201c4680b6fb3d3a51cc', qwShipped, resolve), isNull);
    final oldUnez = 'github:dusty-qw/unezquake/unezQuake-windows-x64.zip@2.1.1#${'d' * 64}';
    expect((await clientOfferFor(oldUnez, '2.1.1', 'd' * 64, qwShipped, resolve))!.spec, unez);
  });

  test('08 G16c: the programs of CNQ3 name Quake 3 and those of unezQuake QuakeWorld, in any folder', () {
    final f = GameFinder(shippedCatalog(), MemLibFs());
    for (final name in ['cnq3-x64.exe', 'cnq3-x86.exe', 'cnq3-x64', 'cnq3.exe']) {
      for (final p in ['D:/x/$name', 'C:/Games/Quake3Arena/$name', 'C:/Games/cpma-dez/$name', 'C:/Program Files (x86)/Steam/steamapps/common/Quake 3 Arena/$name']) {
        expect(f.defForExe(p)?.key, 'quake3', reason: p);
      }
    }
    for (final name in ['unezquake.exe', 'unezQuake-x86_64.AppImage', 'ezquake.exe']) {
      for (final p in ['D:/x/$name', 'C:/Games/QuakeWorld/$name', 'C:/nQuake/$name']) {
        expect(f.defForExe(p)?.key, 'quakeworld', reason: p);
      }
    }
    // the neighbours keep their game
    expect(f.defForExe('D:/x/Quake3-UrT.exe')?.key, 'urbanterror');
    expect(f.defForExe('D:/x/quake3e.x64.exe')?.key, 'quake3');
    expect(f.defForExe('D:/x/openarena.exe')?.key, 'openarena');
  });

  test('08 G16c: the programs of oDFe name Quake 3 in any folder, also one named after DeFRaG', () {
    final f = GameFinder(shippedCatalog(), MemLibFs());
    for (final name in ['oDFe.x64.exe', 'oDFe.vk.x64.exe', 'oDFe.ded.x64.exe', 'oDFe.x64', 'oDFe.vk.x64', 'odfe.x64.exe']) {
      for (final p in ['D:/x/$name', 'C:/Games/defrag/$name', 'C:/Games/DeFRaG/$name', 'C:/Games/oDFe/$name', 'C:/Program Files (x86)/Steam/steamapps/common/Quake 3 Arena/$name']) {
        expect(f.defForExe(p)?.key, 'quake3', reason: p);
      }
    }
    expect(f.defForExe('D:/x/quake3e.x64.exe')?.key, 'quake3');
    expect(f.defForExe('D:/x/Quake3-UrT.exe')?.key, 'urbanterror');
    expect(f.defForExe('D:/x/openarena.exe')?.key, 'openarena');
  });

  test('08 G24e: every Quake 3 client offers DeFRaG 1.91.31 of q3defrag.org, pinned, never ticked, where it reads mods', () {
    final zip = zips['defrag_1.91.31.zip']!;
    expect([zip['size'], zip['programs']], [4029595, ['defrag/misc/tools/DemosViewer.exe']]);
    final modFiles = files('defrag_1.91.31.zip');
    expect(modFiles, hasLength(330));
    const place = {'ioquake3': 'ioquake3/', 'Quake3e': '', 'CNQ3': '', 'oDFe': ''};
    for (final os in [win, linux]) {
      for (final m in clientsFor(os, 'quake3')) {
        final d = m.extras.where((i) => i.name.startsWith('DeFRaG')).single;
        expect([d.name, d.group, d.isDefault, d.into], ['DeFRaG 1.91.31', 'DeFRaG', false, place[m.name]], reason: m.name);
        expect(d.spec, 'url:https://q3defrag.org/files/defrag/defrag_1.91.31.zip#${zip['sha256']}', reason: m.name);
        final placed = [for (final n in modFiles) placeEntry(d, n)].whereType<String>().toList();
        // every file but the one program of the tools folder (G32), all in the mod folder of that client
        expect(placed, hasLength(modFiles.length - 1), reason: m.name);
        expect(placed, everyElement(startsWith('${place[m.name]}defrag/')), reason: m.name);
        expect(placed, contains('${place[m.name]}defrag/zz-defrag_vm_191.pk3'), reason: m.name);
        expect(placeEntry(d, 'defrag/misc/tools/DemosViewer.exe'), isNull, reason: m.name);
        expect(placed.every(safeRelative), isTrue, reason: m.name);
      }
    }
    expect((zip['unpacked']! as int) < maxUnpackedBytes, isTrue);
    // an option is no client spec: never offered as an update of a client (G39a)
    expect([for (final m in clientsFor(win, 'quake3')) m.source].where((s) => s.contains('defrag')), isEmpty);
  });

  test('08 G24f: Quake3e is pinned to dated tag 2026-10-14; oDFe links GitHub releases manually', () {
    final w = client(win, 'quake3', 'oDFe'), l = client(linux, 'quake3', 'oDFe');
    final q3eW = client(win, 'quake3', 'Quake3e'), q3eL = client(linux, 'quake3', 'Quake3e');
    expect([w.exe, l.exe], ['oDFe.x64.exe', 'oDFe.x64']);
    expect(w.about, 'Engine of the DeFRaG community. Needs pak0 to pak8 in baseq3, see the patch data');
    expect([w.isDefault, w.openFolder, w.servers, w.available], [false, q3eW.openFolder, q3eW.servers, q3eW.available]);
    expect(w.client!.manual, isTrue);
    expect(l.client!.manual, isTrue);
    expect(w.client!.page, 'https://github.com/Defrag-racing/oDFe/releases');
    expect(q3eW.source, 'github:ec-/Quake3e/quake3e-windows-x86_64.zip@2026-10-14#33cc1017bf48de2b1256f74e063387e6e3b8507de309622a0e082c5b9b58279b');
    expect(q3eL.source, 'github:ec-/Quake3e/quake3e-linux-x86_64.zip@2026-10-14#2bb1e9e2cf6044d38995676d6c2729123a6ab48590b6ef66f9ea9c3361d643f6');
    expect([validFetchSpec(q3eW.source), validFetchSpec(q3eL.source)], [true, true]);
  });

  test('08 G24f, G29, G38: ReleaseResolver checks digest when resolving a GitHub spec; missing or mismatched digest fails', () async {
    const spec = 'github:Defrag-racing/oDFe/oDFe-windows-x86_64.zip';
    final real = zips['oDFe-windows-x86_64.zip']!;
    const dl = 'https://github.com/Defrag-racing/oDFe/releases/download/latest/oDFe-windows-x86_64.zip';
    final body = utf8.encode('oDFe build of the test');
    final digest = sha256Hex(body);
    var listed = <String, Object?>{'digest': 'sha256:${real['sha256']}', 'size': real['size']};
    var served = body;
    String release() => jsonEncode({
          'tag_name': 'latest',
          'published_at': '2026-08-04T23:35:46Z',
          'assets': [
            {'name': 'oDFe-linux-x86_64.zip', 'size': 2190801, 'browser_download_url': dl.replaceFirst('windows', 'linux'), 'digest': 'sha256:${'1' * 64}'},
            {'name': 'oDFe-windows-x86_64.zip', 'browser_download_url': dl, ...listed},
          ],
        });
    final tr = MemTransport({
      'https://api.github.com/repos/Defrag-racing/oDFe/releases/latest': (h) => answer(200, utf8.encode(release())),
      dl: (h) => answer(200, served),
    });
    var now = 0;
    ReleaseResolver resolver() => ReleaseResolver(tr, MemLibFs(), 'C:/cache/releases', nowMs: () => now += releaseFreshMs * 2);
    final a = await resolver().resolve(spec);
    expect([a.name, a.release, a.size, a.sha256, a.url], ['oDFe-windows-x86_64.zip', 'latest', real['size'], real['sha256'], dl]);
    expect(tr.asked, ['https://api.github.com/repos/Defrag-racing/oDFe/releases/latest']);
    listed = {'digest': 'sha256:$digest', 'size': body.length};
    final (_, check) = await fetchChecked(Downloader(tr), await resolver().resolve(spec));
    expect(check, 'SHA-256');
    served = utf8.encode('oDFe build of the test, rebuilt');
    listed = {'digest': 'sha256:$digest', 'size': served.length};
    await expectLater(fetchChecked(Downloader(tr), await resolver().resolve(spec)),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', contains('differs from the announced one'))));
    listed = {'size': served.length};
    final bare = await resolver().resolve(spec);
    expect([bare.sha256, bare.md5], ['', '']);
    await expectLater(fetchChecked(Downloader(tr), bare), throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', contains('lists no checksum'))));
  });

  test('08 G27: q3defrag.org only over https and only with the checksum of the file', () {
    const url = 'https://q3defrag.org/files/defrag/defrag_1.91.31.zip';
    final sha = 'a' * 64;
    expect(directHosts, contains('q3defrag.org'));
    expect(fetchSpecFromUrl(url, sha256: sha), 'url:$url#$sha');
    expect(fetchSpecFromUrl(url), isNull);
    expect(fetchSpecFromUrl(url.replaceFirst('https:', 'http:'), sha256: sha), isNull);
    for (final other in ['www.q3defrag.org', 'q3defrag.org.example.org', 'dl.defrag.racing', 'defrag.racing']) {
      expect(fetchSpecFromUrl(url.replaceFirst('q3defrag.org', other), sha256: sha), isNull, reason: other);
    }
  });

  test('08 G24d: ioquakezero is the Quake Live client, linked as a manual GitHub release download', () {
    expect(clientsFor(win, 'quakelive').map((m) => m.name), ['ioquakezero']);
    final w = client(win, 'quakelive', 'ioquakezero'), l = client(linux, 'quakelive', 'ioquakezero');
    expect([w.exe, l.exe], ['bin/ioquakelive.x86_64.exe', 'bin/ioquakelive.x86_64']);
    // the game is not free (G25a): pak00.pk3 of Quake Live on Steam, the notes say so
    expect([w.available, w.servers, w.info, w.extras.length], [false, true, 'Download from GitHub releases', 1]);
    expect(w.notes.join(' '), allOf(contains('Quake Live on Steam'), contains('pak00.pk3')));
    for (final m in [w, l]) {
      final c = m.client!;
      expect(c.manual, isTrue);
      expect(c.page, 'https://github.com/foressssst/quakezero/releases');
      expect(m.source, isEmpty);
    }
  });

  test('08 G16c: the programs of ioquakezero name Quake Live in any folder', () {
    final f = GameFinder(shippedCatalog(), MemLibFs());
    for (final name in ['ioquakelive.x86_64.exe', 'ioquakelive-vulkan.x86_64.exe', 'ioquakelive.x86_64']) {
      for (final p in ['D:/x/bin/$name', 'C:/Games/ioquakezero/bin/$name', 'C:/Games/QL/$name']) {
        expect(f.defForExe(p)?.key, 'quakelive', reason: p);
      }
    }
    expect(f.defForExe('D:/x/quake3e.x64.exe')?.key, 'quake3');
    expect(f.defForExe('D:/x/ioquake3.x86_64.exe')?.key, 'quake3');
  });
}
