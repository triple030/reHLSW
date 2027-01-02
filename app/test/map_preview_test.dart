import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/map_preview.dart';
import 'package:rehlsw/core/map_preview_io.dart' show clearGameRootsForTest, setGameRootForTest;
import 'package:rehlsw/core/pk3_io.dart';
import 'package:rehlsw/core/ui_settings.dart';
import 'package:rehlsw/ui/servers/details_band.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'qa_fonts.dart';
import 'support.dart';

/// Valid 1x1 red PNG (67 bytes, real zlib-compressed IDAT + valid CRCs).
final Uint8List _validPng1x1 = Uint8List.fromList(const <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53,
  0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41,
  0x54, 0x08, 0xD7, 0x63, 0xF8, 0xCF, 0xC0, 0x00,
  0x00, 0x03, 0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D,
  0xB0, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E,
  0x44, 0xAE, 0x42, 0x60, 0x82,
]);

Uint8List _rgbaVtf(int r, int g, int b) {
  const w = 2;
  const h = 2;
  const headerSize = 80;
  final out = Uint8List(headerSize + w * h * 4);
  final bd = ByteData.sublistView(out);
  out[0] = 0x56;
  out[1] = 0x54;
  out[2] = 0x46;
  out[3] = 0x00;
  bd.setUint32(4, 7, Endian.little);
  bd.setUint32(8, 2, Endian.little);
  bd.setUint32(12, headerSize, Endian.little);
  bd.setUint16(16, w, Endian.little);
  bd.setUint16(18, h, Endian.little);
  bd.setUint16(24, 1, Endian.little);
  bd.setUint32(52, 0, Endian.little); // RGBA8888
  out[56] = 1;
  bd.setUint32(57, 0xFFFFFFFF, Endian.little);
  bd.setUint16(63, 1, Endian.little);
  for (var i = 0; i < w * h; i++) {
    final o = headerSize + i * 4;
    out[o] = r;
    out[o + 1] = g;
    out[o + 2] = b;
    out[o + 3] = 255;
  }
  return out;
}

Uint8List _tga2x2(int r, int g, int b) {
  final out = Uint8List(18 + 2 * 2 * 3);
  final bd = ByteData.sublistView(out);
  out[2] = 2; // uncompressed true-color
  bd.setUint16(12, 2, Endian.little);
  bd.setUint16(14, 2, Endian.little);
  out[16] = 24;
  out[17] = 0x20;
  for (var i = 0; i < 4; i++) {
    final o = 18 + i * 3;
    out[o] = b;
    out[o + 1] = g;
    out[o + 2] = r;
  }
  return out;
}

Uint8List _iwiDxt1() {
  final out = Uint8List(28 + 8);
  final bd = ByteData.sublistView(out);
  out[0] = 0x49; // I
  out[1] = 0x57; // W
  out[2] = 0x69; // i
  out[3] = 6; // CoD4 v6
  out[4] = 0x0B; // DXT1
  out[5] = 0x02; // nomipmaps
  bd.setUint16(6, 4, Endian.little);
  bd.setUint16(8, 4, Endian.little);
  bd.setUint16(10, 1, Endian.little);
  bd.setUint32(12, out.length, Endian.little);
  out.setRange(28, 36, const <int>[0x00, 0xF8, 0x1F, 0x00, 0x00, 0x00, 0x00, 0x00]);
  return out;
}

Uint8List _buildVpkV2(List<({String ext, String dir, String name, Uint8List data})> entries) {
  final tree = BytesBuilder();
  final inline = BytesBuilder();
  final byExt = <String, Map<String, List<({String name, Uint8List data})>>>{};
  for (final e in entries) {
    ((byExt[e.ext] ??= <String, List<({String name, Uint8List data})>>{})[e.dir] ??=
            <({String name, Uint8List data})>[])
        .add((name: e.name, data: e.data));
  }
  void cstr(String s) {
    tree.add(s.codeUnits);
    tree.addByte(0);
  }

  for (final extE in byExt.entries) {
    cstr(extE.key);
    for (final dirE in extE.value.entries) {
      cstr(dirE.key);
      for (final f in dirE.value) {
        cstr(f.name);
        final off = inline.length;
        inline.add(f.data);
        final meta = Uint8List(18);
        final bd = ByteData.sublistView(meta);
        bd.setUint16(6, 0x7FFF, Endian.little);
        bd.setUint32(8, off, Endian.little);
        bd.setUint32(12, f.data.length, Endian.little);
        bd.setUint16(16, 0xFFFF, Endian.little);
        tree.add(meta);
      }
      tree.addByte(0);
    }
    tree.addByte(0);
  }
  tree.addByte(0);

  final treeBytes = tree.takeBytes();
  final inlineBytes = inline.takeBytes();
  final hdr = Uint8List(28);
  final hbd = ByteData.sublistView(hdr);
  hbd.setUint32(0, 0x55AA1234, Endian.little);
  hbd.setUint32(4, 2, Endian.little);
  hbd.setUint32(8, treeBytes.length, Endian.little);
  hbd.setUint32(12, inlineBytes.length, Endian.little);
  return (BytesBuilder()
        ..add(hdr)
        ..add(treeBytes)
        ..add(inlineBytes))
      .takeBytes();
}

/// Builds a minimal valid ZIP archive with optional raw deflate and optional header size spoofing.
Uint8List _buildZip(
  List<({String name, Uint8List data, bool deflate, int? fakeUncompressedSize})> entries,
) {
  final body = BytesBuilder();
  final cd = BytesBuilder();
  for (final e in entries) {
    final nameBytes = e.name.codeUnits;
    final compData = e.deflate ? Uint8List.fromList(ZLibEncoder(raw: true).convert(e.data)) : e.data;
    final method = e.deflate ? 8 : 0;
    final reportedUncomp = e.fakeUncompressedSize ?? e.data.length;
    final localOff = body.length;

    final lfh = Uint8List(30);
    final lbd = ByteData.sublistView(lfh);
    lbd.setUint32(0, 0x04034B50, Endian.little);
    lbd.setUint16(4, 20, Endian.little);
    lbd.setUint16(8, method, Endian.little);
    lbd.setUint32(18, compData.length, Endian.little);
    lbd.setUint32(22, reportedUncomp, Endian.little);
    lbd.setUint16(26, nameBytes.length, Endian.little);
    body
      ..add(lfh)
      ..add(nameBytes)
      ..add(compData);

    final cdh = Uint8List(46);
    final cbd = ByteData.sublistView(cdh);
    cbd.setUint32(0, 0x02014B50, Endian.little);
    cbd.setUint16(4, 20, Endian.little);
    cbd.setUint16(6, 20, Endian.little);
    cbd.setUint16(10, method, Endian.little);
    cbd.setUint32(20, compData.length, Endian.little);
    cbd.setUint32(24, reportedUncomp, Endian.little);
    cbd.setUint16(28, nameBytes.length, Endian.little);
    cbd.setUint32(42, localOff, Endian.little);
    cd
      ..add(cdh)
      ..add(nameBytes);
  }
  final cdOffset = body.length;
  final cdBytes = cd.takeBytes();
  final eocd = Uint8List(22);
  final ebd = ByteData.sublistView(eocd);
  ebd.setUint32(0, 0x06054B50, Endian.little);
  ebd.setUint16(8, entries.length, Endian.little);
  ebd.setUint16(10, entries.length, Endian.little);
  ebd.setUint32(12, cdBytes.length, Endian.little);
  ebd.setUint32(16, cdOffset, Endian.little);

  return (BytesBuilder()
        ..add(body.takeBytes())
        ..add(cdBytes)
        ..add(eocd))
      .takeBytes();
}

Future<ui.Image> _solidImage(int width, int height) {
  final pixels = Uint8List(width * height * 4);
  for (var i = 0; i < pixels.length; i += 4) {
    pixels[i] = 60;
    pixels[i + 1] = 80;
    pixels[i + 2] = 90;
    pixels[i + 3] = 255;
  }
  final c = Completer<ui.Image>();
  ui.decodeImageFromPixels(pixels, width, height, ui.PixelFormat.rgba8888, c.complete);
  return c.future;
}

/// Builds a valid minimal RGB PNG with custom [width] x [height] so tests can verify which fallback image loaded.
Uint8List _validPngOfSize(int width, int height) {
  int crc32(List<int> data) {
    var crc = 0xFFFFFFFF;
    for (final b in data) {
      crc ^= b;
      for (var i = 0; i < 8; i++) {
        crc = (crc & 1) != 0 ? (crc >>> 1) ^ 0xEDB88320 : (crc >>> 1);
      }
    }
    return crc ^ 0xFFFFFFFF;
  }

  Uint8List chunk(String type, List<int> data) {
    final out = Uint8List(12 + data.length);
    final bd = ByteData.sublistView(out);
    bd.setUint32(0, data.length, Endian.big);
    out.setRange(4, 8, type.codeUnits);
    out.setRange(8, 8 + data.length, data);
    bd.setUint32(8 + data.length, crc32(out.sublist(4, 8 + data.length)), Endian.big);
    return out;
  }

  final ihdr = Uint8List(13);
  final hbd = ByteData.sublistView(ihdr);
  hbd.setUint32(0, width, Endian.big);
  hbd.setUint32(4, height, Endian.big);
  ihdr[8] = 8; // bit depth
  ihdr[9] = 2; // RGB
  final rawScanlines = Uint8List(height * (1 + width * 3));
  final idatData = ZLibEncoder().convert(rawScanlines);

  return (BytesBuilder()
        ..add(const <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        ..add(chunk('IHDR', ihdr))
        ..add(chunk('IDAT', idatData))
        ..add(chunk('IEND', const <int>[])))
      .takeBytes();
}

void main() {
  setUpAll(loadRealFonts);

  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('rehlsw_map_preview_test_');
  });

  tearDown(() {
    MapPreviewLoader.setTestLoader(null);
    MapPreviewLoader.setUserDataDir(null);
    MapPreviewLoader.setShippedDataDir(null);
    clearGameRootsForTest();
    MapPreviewLoader.clearCache();
    if (tmp.existsSync()) {
      tmp.deleteSync(recursive: true);
    }
  });

  test('catalog normalizes Wave 1 + Wave 2 keys/titles and extracts library dirs', () {
    expect(normalizeMapPreviewGameKey('Counter-Strike 2'), 'counterstrike2');
    expect(normalizeMapPreviewGameKey('cs2'), 'counterstrike2');
    expect(normalizeMapPreviewGameKey('Counter-Strike: Global Offensive'), 'counterstrike_go');
    expect(normalizeMapPreviewGameKey('csgo'), 'counterstrike_go');
    expect(normalizeMapPreviewGameKey('Team Fortress 2'), 'teamfortress2');
    expect(normalizeMapPreviewGameKey('tf2'), 'teamfortress2');
    expect(normalizeMapPreviewGameKey('Day of Defeat: Source'), 'dod_source');
    expect(normalizeMapPreviewGameKey('dods'), 'dod_source');
    expect(normalizeMapPreviewGameKey('Counter-Strike: Source'), 'cs_source');
    expect(normalizeMapPreviewGameKey('css'), 'cs_source');
    expect(normalizeMapPreviewGameKey("Garry's Mod"), 'garrysmod');
    expect(normalizeMapPreviewGameKey('gmod'), 'garrysmod');
    expect(normalizeMapPreviewGameKey('Quake Live'), 'quakelive');
    expect(normalizeMapPreviewGameKey('Wolfenstein - Enemy Territory'), 'wolfenstein_et');
    expect(normalizeMapPreviewGameKey('Call of Duty 4'), 'callofduty4');
    expect(normalizeMapPreviewGameKey('Battlefield 2'), 'battlefield2');
    expect(normalizeMapPreviewGameKey('Unknown Game'), isNull);

    final entry = LibraryEntry(id: '1')
      ..gameKey = 'jediacademy'
      ..exePath = r'C:\Games\JediAcademy\GameData\jamp.exe';
    final dirs = libraryInstallDirsFor(<LibraryEntry>[entry], 'jediacademy');
    expect(dirs, containsAll(<String>[r'C:\Games\JediAcademy\GameData', r'C:\Games\JediAcademy']));
  });

  test('Pk3LevelshotIndex reads stored/deflated levelshots in priority order and blocks zip bombs', () {
    final sep = Platform.pathSeparator;
    final baseDir = Directory('${tmp.path}${sep}baseq3')..createSync(recursive: true);

    final tgaOld = _tga2x2(10, 20, 30);
    final tgaNew = _tga2x2(200, 100, 50);

    // pak0.pk3 has old version of q3dm17.tga + oversized declared zip bomb
    File('${baseDir.path}${sep}pak0.pk3').writeAsBytesSync(
      _buildZip([
        (name: 'levelshots/q3dm17.tga', data: tgaOld, deflate: true, fakeUncompressedSize: null),
        (name: 'levelshots/big_declared.tga', data: tgaOld, deflate: true, fakeUncompressedSize: pk3MaxEntryBytes + 1),
        (name: 'maps/q3dm17.bsp', data: Uint8List(64), deflate: false, fakeUncompressedSize: null),
      ]),
    );

    // pak1.pk3 overrides q3dm17.tga and adds a deflated PNG plus a lying-header zip bomb (128 KB zeros claiming 100 B)
    final bombPayload = Uint8List(128 * 1024);
    File('${baseDir.path}${sep}pak1.pk3').writeAsBytesSync(
      _buildZip([
        (name: 'levelshots/q3dm17.tga', data: tgaNew, deflate: false, fakeUncompressedSize: null),
        (name: 'levelshots/q3tourney2.png', data: _validPng1x1, deflate: true, fakeUncompressedSize: null),
        (name: 'levelshots/lying_bomb.tga', data: bombPayload, deflate: true, fakeUncompressedSize: 100),
      ]),
    );

    final idx = Pk3LevelshotIndex.build(<String>[tmp.path], subdirs: const <String>['baseq3']);
    // big_declared was rejected at central-directory scan time
    expect(idx.candidatesFor('big_declared'), isEmpty);

    // pak1 overrides pak0 for q3dm17
    final cands = idx.candidatesFor('q3dm17');
    expect(cands.length, 2);
    final firstBytes = cands.first.$2.read();
    expect(firstBytes, tgaNew);

    // Deflated PNG inflates cleanly
    final pngBytes = idx.candidatesFor('q3tourney2').single.$2.read();
    expect(pngBytes, _validPng1x1);

    // Lying zip-bomb header aborts safely when exceeding maxBytes (64 KB cap for fast test)
    final bombCand = idx.candidatesFor('lying_bomb').single.$2;
    expect(bombCand.read(maxBytes: 64 * 1024), isNull);
  });

  testWidgets('Wave 1 Source/Source 2 providers decode CS2 vtex_c, CSGO, TF2, DoDS, CSS, L4D1, and GMod', (t) async {
    final sep = Platform.pathSeparator;

    // 1. CS2: 360p/<map>_png.vtex_c and 720p/<map>_1_png.vtex_c fallback
    final cs2Root = Directory('${tmp.path}${sep}cs2')..createSync();
    final cs2Dir = Directory('${cs2Root.path}${sep}game${sep}csgo')..createSync(recursive: true);
    final wrappedPng = (BytesBuilder()
          ..add(Uint8List(64))
          ..add(_validPng1x1))
        .takeBytes();
    File('${cs2Dir.path}${sep}pak01_dir.vpk').writeAsBytesSync(
      _buildVpkV2([
        (ext: 'vtex_c', dir: 'panorama/images/map_icons/screenshots/360p', name: 'de_dust2_png', data: wrappedPng),
        (ext: 'vtex_c', dir: 'panorama/images/map_icons/screenshots/720p', name: 'de_ancient_1_png', data: wrappedPng),
      ]),
    );
    setGameRootForTest('counterstrike2', cs2Root.path);

    // 2. TF2: menu_photos_<map>.vtf preferred, fallback to menu_thumb_<map>.vtf
    final tf2Root = Directory('${tmp.path}${sep}tf2')..createSync();
    final tfDir = Directory('${tf2Root.path}${sep}tf')..createSync(recursive: true);
    File('${tfDir.path}${sep}tf2_textures_dir.vpk').writeAsBytesSync(
      _buildVpkV2([
        (ext: 'vtf', dir: 'materials/vgui/maps', name: 'menu_photos_cp_dustbowl', data: _rgbaVtf(10, 20, 30)),
        (ext: 'vtf', dir: 'materials/vgui/maps', name: 'menu_thumb_pl_badwater', data: _rgbaVtf(40, 50, 60)),
      ]),
    );
    setGameRootForTest('teamfortress2', tf2Root.path);

    // 3. Garry's Mod: loose garrysmod/maps/thumb/<map>.png
    final gmodRoot = Directory('${tmp.path}${sep}gmod')..createSync();
    final gmodThumb = Directory('${gmodRoot.path}${sep}garrysmod${sep}maps${sep}thumb')..createSync(recursive: true);
    File('${gmodThumb.path}${sep}gm_construct.png').writeAsBytesSync(_validPng1x1);
    setGameRootForTest('garrysmod', gmodRoot.path);

    await t.runAsync(() async {
      final dust2 = await MapPreviewLoader.load('Counter-Strike 2', 'workshop/12345/de_dust2.bsp');
      expect(dust2, isNotNull);
      expect(dust2!.width, 1);
      dust2.dispose();

      final ancient = await MapPreviewLoader.load('counterstrike2', 'de_ancient');
      expect(ancient, isNotNull);
      ancient!.dispose();

      final missingCs2 = await MapPreviewLoader.load('counterstrike2', 'de_not_real');
      expect(missingCs2, isNull);

      final tfPhoto = await MapPreviewLoader.load('Team Fortress 2', 'cp_dustbowl');
      expect(tfPhoto, isNotNull);
      expect(tfPhoto!.width, 2);
      tfPhoto.dispose();

      final tfThumb = await MapPreviewLoader.load('teamfortress2', 'pl_badwater');
      expect(tfThumb, isNotNull);
      tfThumb!.dispose();

      final gmod = await MapPreviewLoader.load("Garry's Mod", 'gm_construct');
      expect(gmod, isNotNull);
      gmod!.dispose();
    });
  });

  testWidgets('Wave 2 providers decode ET _cc pk3, CoD4 .iwd/.iwi, and BF2 loadmap.png via candidateDirs', (t) async {
    final sep = Platform.pathSeparator;

    // 1. Wolfenstein: Enemy Territory (_cc TGA fallback inside .pk3)
    final etRoot = Directory('${tmp.path}${sep}et')..createSync();
    final etMain = Directory('${etRoot.path}${sep}etmain')..createSync();
    File('${etMain.path}${sep}pak0.pk3').writeAsBytesSync(
      _buildZip([
        (name: 'levelshots/oasis_cc.tga', data: _tga2x2(120, 140, 160), deflate: true, fakeUncompressedSize: null),
      ]),
    );
    setGameRootForTest('wolfenstein_et', etRoot.path);

    // 2. Call of Duty 4 (.iwd ZIP -> images/loadscreen_<map>.iwi)
    final cod4Root = Directory('${tmp.path}${sep}cod4')..createSync();
    final cod4Main = Directory('${cod4Root.path}${sep}main')..createSync();
    File('${cod4Main.path}${sep}iw_07.iwd').writeAsBytesSync(
      _buildZip([
        (name: 'images/loadscreen_mp_crash.iwi', data: _iwiDxt1(), deflate: true, fakeUncompressedSize: null),
      ]),
    );
    setGameRootForTest('callofduty4', cod4Root.path);

    // 3. Battlefield 2 (loaded purely via candidateDirs, no Steam AppID and no test root override)
    final bf2Root = Directory('${tmp.path}${sep}bf2')..createSync();
    final bf2Info = Directory('${bf2Root.path}${sep}mods${sep}bf2${sep}Levels${sep}Strike_at_Karkand${sep}info')
      ..createSync(recursive: true);
    File('${bf2Info.path}${sep}loadmap.png').writeAsBytesSync(_validPng1x1);

    await t.runAsync(() async {
      final et = await MapPreviewLoader.load('wolfenstein_et', 'oasis');
      expect(et, isNotNull);
      expect(et!.width, 2);
      et.dispose();

      final cod4 = await MapPreviewLoader.load('Call of Duty 4', 'mp_crash');
      expect(cod4, isNotNull);
      expect(cod4!.width, 4);
      cod4.dispose();

      final bf2 = await MapPreviewLoader.load('Battlefield 2', 'strike_at_karkand', candidateDirs: <String>[bf2Root.path]);
      expect(bf2, isNotNull);
      expect(bf2!.width, 1);
      bf2.dispose();
    });
  });

  testWidgets('DetailsBand shows Map preview for non-L4D2 game with plain footer and hides cleanly on miss', (t) async {
    final sample = await t.runAsync(() => _solidImage(320, 180));
    addTearDown(() => sample?.dispose());
    MapPreviewLoader.setTestLoader((game, map) async {
      if (normalizeMapPreviewGameKey(game) == 'counterstrike2' && map == 'de_dust2') {
        return sample!.clone();
      }
      return null;
    });

    const cs2Name = 'Counter-Strike 2';
    final net = FakeNet(
      internet: <String, List<ServerRecord>>{
        cs2Name: const <ServerRecord>[
          ServerRecord(
            name: 'Dust2 Community',
            game: cs2Name,
            players: 10,
            max: 20,
            map: 'de_dust2',
            pingMs: 22,
            host: '198.51.100.10',
            port: 27015,
          ),
          ServerRecord(
            name: 'Custom Surf',
            game: cs2Name,
            players: 5,
            max: 24,
            map: 'surf_missing_preview',
            pingMs: 30,
            host: '198.51.100.11',
            port: 27015,
          ),
        ],
      },
    );
    final m = model(net: net);
    m.chooseGame(cs2Name);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view.firstWhere((r) => r.rec.map == 'de_dust2'));
    final uiSettings = UiSettings(m.settings)..setInfo(true)..setFilters(false);

    await pumpApp(t, m, ui: uiSettings, size: const Size(1280, 760));
    await t.pump();
    await t.pump();

    expect(find.byKey(const ValueKey<String>('details:map-preview')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('details:map-preview-title')),
        matching: find.text('de_dust2'),
      ),
      findsOneWidget,
    );

    // Switch to a map with no local preview: Map column hides completely (no empty placeholder box).
    m.select(m.view.firstWhere((r) => r.rec.map == 'surf_missing_preview'));
    await t.pump();
    await t.pump();
    expect(find.byKey(const ValueKey<String>('details:map-preview')), findsNothing);
    expect(find.byType(DetailsBand), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('live smoke test against locally installed Steam games (auto-skipped if absent)', (t) async {
    const common = r'C:\Program Files (x86)\Steam\steamapps\common';
    final cases = <({String dir, String game, String map})>[
      (dir: '$common\\Counter-Strike Global Offensive', game: 'counterstrike2', map: 'de_dust2'),
      (dir: '$common\\Counter-Strike Global Offensive', game: 'counterstrike2', map: 'de_mirage'),
      (dir: '$common\\csgo legacy', game: 'counterstrike_go', map: 'de_train'),
      (dir: '$common\\Day of Defeat Source', game: 'dod_source', map: 'dod_avalanche'),
      (dir: '$common\\Quake Live', game: 'quakelive', map: 'aerowalk'),
      (dir: '$common\\Return to Castle Wolfenstein', game: 'rtcw', map: 'mp_beach'),
      (dir: '$common\\Return to Castle Wolfenstein', game: 'rtcw', map: 'mp_tram'),
      (dir: '$common\\Left 4 Dead 2', game: 'left4dead2', map: 'c2m1_highway'),
    ];

    await t.runAsync(() async {
      for (final c in cases) {
        if (!Directory(c.dir).existsSync()) continue;
        setGameRootForTest(c.game, c.dir);
        final img = await MapPreviewLoader.load(c.game, c.map);
        expect(img, isNotNull, reason: 'Failed live smoke load for ${c.game} / ${c.map}');
        expect(img!.width, greaterThan(0), reason: '${c.game} / ${c.map}');
        expect(img.width, lessThanOrEqualTo(640), reason: '${c.game} / ${c.map} width clamp');
        expect(img.height, lessThanOrEqualTo(640), reason: '${c.game} / ${c.map} height clamp');
        img.dispose();
      }
    });
  });

  test('generic user mapshots candidate sanitization and WARDOGS Sky fallback order', () {
    expect(sanitizeMapshotSegment('wardogs'), 'wardogs');
    expect(sanitizeMapshotSegment('../wardogs'), '');
    expect(sanitizeMapshotSegment(r'a\b'), '');
    expect(sanitizeMapshotSegment('a/b'), '');
    expect(sanitizeMapshotSegment('bad:name'), '');

    expect(
      wardogsMapshotCandidates('Bakurani (Clear, morning)'),
      <String>['bakurani_dayearlyclear', 'bakurani_clear_morning', 'bakurani_clear', 'bakurani'],
    );
    expect(
      wardogsMapshotCandidates('Bakurani (Clear, morning)', rawSky: 'str:DayStartClear'),
      <String>['bakurani_daystartclear', 'bakurani_clear_morning', 'bakurani_clear', 'bakurani'],
    );
    expect(
      wardogsMapshotCandidates('Ozeti (Clear, night)', rawSky: 'NightClear'),
      <String>['ozeti_nightclear', 'ozeti_clear_night', 'ozeti_clear', 'ozeti'],
    );
    expect(wardogsMapshotCandidates('Bakurani'), <String>['bakurani']);
    expect(wardogsMapshotCandidates('../secret'), isEmpty);
    expect(wardogsMapshotCandidates(r'..\..\secret'), isEmpty);
    expect(userMapshotCandidates('arma3', '../../etc/passwd'), isEmpty);
    expect(userMapshotCandidates('../arma3', 'altis'), isEmpty);
    expect(userMapshotCandidates('arma3', 'Altis'), <String>['altis']);
  });

  testWidgets('generic local mapshots folder loads non-archive games, blocks traversal, and resolves WARDOGS Sky fallback chain', (t) async {
    final sep = Platform.pathSeparator;
    final armaDir = Directory('${tmp.path}${sep}mapshots${sep}arma3')..createSync(recursive: true);
    final wdDir = Directory('${tmp.path}${sep}mapshots${sep}wardogs')..createSync(recursive: true);
    // Secret file outside mapshots/ to verify traversal rejection.
    File('${tmp.path}${sep}secret.png').writeAsBytesSync(_validPngOfSize(9, 1));
    File('${armaDir.path}${sep}altis.png').writeAsBytesSync(_validPngOfSize(7, 1));

    // WARDOGS fallback files with distinct widths: 4 -> 3 -> 2 -> 1.
    final fSky = File('${wdDir.path}${sep}bakurani_dayearlyclear.png')..writeAsBytesSync(_validPngOfSize(4, 1));
    final fWeatherTime = File('${wdDir.path}${sep}bakurani_clear_morning.png')..writeAsBytesSync(_validPngOfSize(3, 1));
    final fWeather = File('${wdDir.path}${sep}bakurani_clear.png')..writeAsBytesSync(_validPngOfSize(2, 1));
    File('${wdDir.path}${sep}bakurani.png').writeAsBytesSync(_validPngOfSize(1, 1));
    File('${wdDir.path}${sep}bakurani_nightclear.png').writeAsBytesSync(_validPngOfSize(5, 1));

    MapPreviewLoader.setUserDataDir(tmp.path);

    expect(MapPreviewLoader.supportsGame('arma3'), isTrue);
    expect(MapPreviewLoader.supportsGame('wardogs'), isTrue);
    expect(MapPreviewLoader.supportsGame('dayz'), isFalse, reason: 'no mapshots/dayz directory exists');

    await t.runAsync(() async {
      // Generic non-archive game (Arma 3).
      final altis = await MapPreviewLoader.load('arma3', 'Altis');
      expect(altis, isNotNull);
      expect(altis!.width, 7);
      altis.dispose();

      // Path traversal must be rejected.
      expect(await MapPreviewLoader.load('arma3', '../../secret'), isNull);
      expect(await MapPreviewLoader.load('../arma3', 'altis'), isNull);
      expect(await MapPreviewLoader.load('wardogs', '../secret'), isNull);

      // Step 1: exact Sky key match (bakurani_dayearlyclear.png -> width 4).
      final img1 = await MapPreviewLoader.load('wardogs', 'Bakurani (Clear, morning)');
      expect(img1, isNotNull);
      expect(img1!.width, 4);
      img1.dispose();

      // Future raw Sky token (NightClear -> bakurani_nightclear.png -> width 5) works without hardcoded mapping.
      final imgFuture = await MapPreviewLoader.load('wardogs', 'Bakurani (Clear, night)', sky: 'NightClear');
      expect(imgFuture, isNotNull);
      expect(imgFuture!.width, 5);
      imgFuture.dispose();

      // Step 2: remove _dayearlyclear -> falls back to bakurani_clear_morning.png (width 3).
      fSky.deleteSync();
      MapPreviewLoader.clearCache();
      final img2 = await MapPreviewLoader.load('wardogs', 'Bakurani (Clear, morning)');
      expect(img2, isNotNull);
      expect(img2!.width, 3);
      img2.dispose();

      // Step 3: remove _clear_morning -> falls back to bakurani_clear.png (width 2).
      fWeatherTime.deleteSync();
      MapPreviewLoader.clearCache();
      final img3 = await MapPreviewLoader.load('wardogs', 'Bakurani (Clear, morning)');
      expect(img3, isNotNull);
      expect(img3!.width, 2);
      img3.dispose();

      // Step 4: remove _clear -> falls back to bakurani.png (width 1).
      fWeather.deleteSync();
      MapPreviewLoader.clearCache();
      final img4 = await MapPreviewLoader.load('wardogs', 'Bakurani (Clear, morning)');
      expect(img4, isNotNull);
      expect(img4!.width, 1);
      img4.dispose();
    });
  });

  testWidgets('DetailsBand upgrades WARDOGS map preview smoothly from base map to sky thumbnail when live detail arrives', (t) async {
    final sep = Platform.pathSeparator;
    final wdDir = Directory('${tmp.path}${sep}mapshots${sep}wardogs')..createSync(recursive: true);
    File('${wdDir.path}${sep}bakurani.png').writeAsBytesSync(_validPngOfSize(2, 1));
    File('${wdDir.path}${sep}bakurani_dayearlyclear.png').writeAsBytesSync(_validPngOfSize(6, 1));
    MapPreviewLoader.setUserDataDir(tmp.path);

    const wdInvite = 'https://wardogserverlist.com/join?key=id%7Cpreview-upgrade-1';
    final detailGate = Completer<WardogsDetail?>();
    final net = FakeNet(
      internet: <String, List<ServerRecord>>{
        'WARDOGS': const <ServerRecord>[
          ServerRecord(
            name: 'Bakurani Live Upgrade',
            game: 'WARDOGS',
            gameKey: 'wardogs',
            players: 42,
            max: 100,
            map: 'Bakurani',
            mode: 'KOTH',
            region: 'EU Central',
            version: 'Community',
            pingMs: 0,
            host: '',
            port: 0,
            invite: wdInvite,
            joinCode: 'preview-upgrade-1',
          ),
        ],
      },
      onWardogsDetail: (_, _) => detailGate.future,
    );

    final m = model(net: net);
    m.chooseGame('WARDOGS');
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    m.select(m.view.single);
    final uiSettings = UiSettings(m.settings)..setInfo(true)..setFilters(false);

    await pumpApp(t, m, ui: uiSettings, size: const Size(1280, 760));
    await t.pump();
    // Wait for background worker isolate + image codec to decode bakurani.png.
    for (var i = 0; i < 20 && find.byKey(const ValueKey<String>('details:map-preview-image')).evaluate().isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump();
    }

    final imgFinder = find.byKey(const ValueKey<String>('details:map-preview-image'));
    expect(imgFinder, findsOneWidget);
    expect(t.widget<RawImage>(imgFinder).image?.width, 2, reason: 'initial preview shows base bakurani.png');

    // Now live detail arrives with weather + raw wardogs_sky -> thumbnail upgrades to bakurani_dayearlyclear.png (width 6).
    detailGate.complete(
      const WardogsDetail(
        record: ServerRecord(
          name: 'Bakurani Live Upgrade',
          game: 'WARDOGS',
          gameKey: 'wardogs',
          players: 45,
          max: 100,
          map: 'Bakurani (Clear, morning)',
          mode: 'KOTH',
          region: 'EU Central',
          version: 'Community',
          pingMs: 0,
          host: '',
          port: 0,
          invite: wdInvite,
          joinCode: 'preview-upgrade-1',
          raw: <String, String>{'Weather': 'Clear, morning', 'wardogs_sky': 'DayEarlyClear'},
        ),
        rules: <String, String>{'Weather': 'Clear, morning'},
      ),
    );
    await t.pump();
    for (var i = 0; i < 20 && t.widget<RawImage>(imgFinder).image?.width != 6; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump();
    }

    expect(imgFinder, findsOneWidget);
    expect(t.widget<RawImage>(imgFinder).image?.width, 6, reason: 'live detail upgrades preview to sky-specific thumbnail');
    expect(find.descendant(of: find.byType(DetailsBand), matching: find.text('wardogs_sky')), findsNothing);

    await t.pumpWidget(const SizedBox());
  });

  testWidgets('mapshots mtime refresh picks up newly dropped PNGs, avoids slash-key collision, and falls back on corrupt sky PNG', (t) async {
    final sep = Platform.pathSeparator;
    final armaDir = Directory('${tmp.path}${sep}mapshots${sep}arma3')..createSync(recursive: true);
    final wdDir = Directory('${tmp.path}${sep}mapshots${sep}wardogs')..createSync(recursive: true);
    File('${armaDir.path}${sep}altis.png').writeAsBytesSync(_validPngOfSize(7, 1));
    File('${wdDir.path}${sep}bakurani.png').writeAsBytesSync(_validPngOfSize(2, 1));

    // Corrupt sky PNG: valid PNG signature + IHDR dimensions (4x1) so encodedImageDimensions passes,
    // but illegal bit-depth/color-type (99) so Flutter codec decode fails and must fall back to bakurani.png.
    final corruptSky = Uint8List.fromList(<int>[
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
      0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
      0x00, 0x00, 0x00, 0x04, 0x00, 0x00, 0x00, 0x01,
      0x03, 0x63, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
    ]);
    File('${wdDir.path}${sep}bakurani_daylaterain.png').writeAsBytesSync(corruptSky);

    MapPreviewLoader.setUserDataDir(tmp.path);

    await t.runAsync(() async {
      // L17: Invalid slash-containing map name does NOT poison the miss cache for valid 'altis'.
      expect(await MapPreviewLoader.load('arma3', 'foo/altis'), isNull);
      final altis = await MapPreviewLoader.load('arma3', 'altis');
      expect(altis, isNotNull, reason: 'miss on foo/altis must not poison altis cache key');
      expect(altis!.width, 7);
      altis.dispose();

      // L18: Corrupt sky PNG falls back cleanly to base map bakurani.png (width 2).
      final fallback = await MapPreviewLoader.load('wardogs', 'Bakurani (Rain, afternoon)', sky: 'DayLateRain');
      expect(fallback, isNotNull, reason: 'corrupt sky PNG must fall back to base map');
      expect(fallback!.width, 2);
      fallback.dispose();

      // M11: Miss and base-map fallback refresh automatically when a new PNG is dropped into mapshots/ (no clearCache!).
      expect(await MapPreviewLoader.load('arma3', 'stratis'), isNull);
      final initialBase = await MapPreviewLoader.load('wardogs', 'Bakurani (Clear, morning)', sky: 'DayEarlyClear');
      expect(initialBase?.width, 2);
      initialBase?.dispose();

      // Wait briefly so filesystem directory mtime advances cleanly on all platforms, then drop new PNGs.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      File('${armaDir.path}${sep}stratis.png').writeAsBytesSync(_validPngOfSize(9, 1));
      File('${wdDir.path}${sep}bakurani_dayearlyclear.png').writeAsBytesSync(_validPngOfSize(6, 1));

      final stratis = await MapPreviewLoader.load('arma3', 'stratis');
      expect(stratis, isNotNull, reason: 'newly dropped PNG picked up without restart or clearCache');
      expect(stratis!.width, 9);
      stratis.dispose();

      final upgraded = await MapPreviewLoader.load('wardogs', 'Bakurani (Clear, morning)', sky: 'DayEarlyClear');
      expect(upgraded, isNotNull);
      expect(upgraded!.width, 6, reason: 'newly dropped sky PNG supersedes cached base-map fallback');
      upgraded.dispose();

      // M10: Non-canonical userDataDir (with sub/..) resolves cleanly, while a symlinked mapshots root outside userDataDir is rejected.
      final sub = Directory('${tmp.path}${sep}sub')..createSync();
      MapPreviewLoader.setUserDataDir('${sub.path}$sep..');
      final canonOk = await MapPreviewLoader.load('arma3', 'altis');
      expect(canonOk, isNotNull);
      expect(canonOk!.width, 7);
      canonOk.dispose();

      final outsideDir = Directory('${tmp.path}${sep}outside_target')..createSync();
      final outsideGame = Directory('${outsideDir.path}${sep}arma3')..createSync();
      File('${outsideGame.path}${sep}escape.png').writeAsBytesSync(_validPngOfSize(8, 1));
      final jailDir = Directory('${tmp.path}${sep}jail_user')..createSync();
      var linkCreated = false;
      try {
        Link('${jailDir.path}${sep}mapshots').createSync(outsideDir.path);
        linkCreated = true;
      } on FileSystemException {
        linkCreated = false;
      }
      if (linkCreated) {
        MapPreviewLoader.setUserDataDir(jailDir.path);
        expect(MapPreviewLoader.supportsGame('arma3'), isFalse);
        expect(await MapPreviewLoader.load('arma3', 'escape'), isNull);
      }
    });
  });

  test('squareDisplayAspectFor applies exact ratios for CoD/RtCW/Q3<=128 and leaves pro Q3 and other games untouched', () {
    expect(squareDisplayAspectFor(mapPreviewSpecFor('callofduty2'), 512, 512), closeTo(16 / 9, 1e-9));
    expect(squareDisplayAspectFor(mapPreviewSpecFor('callofduty4'), 1024, 1024), closeTo(16 / 9, 1e-9));
    expect(squareDisplayAspectFor(mapPreviewSpecFor('rtcw'), 512, 512), closeTo(4 / 3, 1e-9));
    expect(squareDisplayAspectFor(mapPreviewSpecFor('callofduty'), 512, 512), closeTo(4 / 3, 1e-9));
    expect(squareDisplayAspectFor(mapPreviewSpecFor('callofduty_uo'), 512, 512), closeTo(4 / 3, 1e-9));
    expect(squareDisplayAspectFor(mapPreviewSpecFor('quake3'), 128, 128), closeTo(4 / 3, 1e-9));
    expect(squareDisplayAspectFor(mapPreviewSpecFor('quake3'), 512, 512), isNull, reason: '512x512 Q3 pro wireframes stay square');
    expect(squareDisplayAspectFor(mapPreviewSpecFor('callofduty2'), 640, 360), isNull, reason: 'non-square textures stay native');
    for (final k in const <String>[
      'wolfenstein_et',
      'warfork',
      'warsow',
      'dod_source',
      'cs_source',
      'teamfortress2',
      'garrysmod',
      'quakelive',
      'counterstrike2',
      'counterstrike_go',
      'left4dead2',
      'left4dead',
      'battlefield2',
      'battlefield2142',
    ]) {
      expect(squareDisplayAspectFor(mapPreviewSpecFor(k), 512, 512), isNull, reason: '$k must not stretch');
    }
  });

  testWidgets('square aspect correction fixes CoD2 IWI, RtCW PNG, and Q3 128x128 while preserving Q3 512x512 and user mapshots', (t) async {
    final sep = Platform.pathSeparator;

    Uint8List squareTga(int size) {
      final out = Uint8List(18 + size * size * 3);
      final bd = ByteData.sublistView(out);
      out[2] = 2;
      bd.setUint16(12, size, Endian.little);
      bd.setUint16(14, size, Endian.little);
      out[16] = 24;
      out[17] = 0x20;
      return out;
    }

    // CoD2 square 64x64 RGBA/TGA-like IWI (uncompressed RGB24 format 0x02) -> 64x36 (16:9).
    final cod2Dir = Directory('${tmp.path}${sep}cod2${sep}main')..createSync(recursive: true);
    const iwiSize = 64;
    final iwiBytes = Uint8List(28 + iwiSize * iwiSize * 3);
    final ibd = ByteData.sublistView(iwiBytes);
    iwiBytes[0] = 0x49;
    iwiBytes[1] = 0x57;
    iwiBytes[2] = 0x69;
    iwiBytes[3] = 5;
    iwiBytes[4] = 0x02;
    iwiBytes[5] = 0x02;
    ibd.setUint16(6, iwiSize, Endian.little);
    ibd.setUint16(8, iwiSize, Endian.little);
    ibd.setUint16(10, 1, Endian.little);
    ibd.setUint32(12, iwiBytes.length, Endian.little);
    File('${cod2Dir.path}${sep}iw_00.iwd').writeAsBytesSync(
      _buildZip([(name: 'images/loadscreen_mp_toujane.iwi', data: iwiBytes, deflate: false, fakeUncompressedSize: null)]),
    );
    setGameRootForTest('callofduty2', '${tmp.path}${sep}cod2');

    // RtCW encoded 512x512 PNG -> 512x384 (4:3).
    final rtcwDir = Directory('${tmp.path}${sep}rtcw${sep}main')..createSync(recursive: true);
    File('${rtcwDir.path}${sep}mp_pak0.pk3').writeAsBytesSync(
      _buildZip([(name: 'levelshots/mp_beach.png', data: _validPngOfSize(512, 512), deflate: false, fakeUncompressedSize: null)]),
    );
    setGameRootForTest('rtcw', '${tmp.path}${sep}rtcw');

    // Q3 128x128 TGA -> 128x96 (4:3); Q3 512x512 PNG -> stays 512x512.
    final q3Dir = Directory('${tmp.path}${sep}q3${sep}baseq3')..createSync(recursive: true);
    File('${q3Dir.path}${sep}pak0.pk3').writeAsBytesSync(
      _buildZip([
        (name: 'levelshots/q3dm17.tga', data: squareTga(128), deflate: false, fakeUncompressedSize: null),
        (name: 'levelshots/pro-q3dm6.png', data: _validPngOfSize(512, 512), deflate: false, fakeUncompressedSize: null),
      ]),
    );
    setGameRootForTest('quake3', '${tmp.path}${sep}q3');

    // User mapshot override for RtCW stays square (never stretched).
    final userDir = Directory('${tmp.path}${sep}user')..createSync(recursive: true);
    final userRtcw = Directory('${userDir.path}${sep}mapshots${sep}rtcw')..createSync(recursive: true);
    File('${userRtcw.path}${sep}mp_custom.png').writeAsBytesSync(_validPngOfSize(200, 200));
    MapPreviewLoader.setUserDataDir(userDir.path);

    await t.runAsync(() async {
      final cod2 = await MapPreviewLoader.load('callofduty2', 'mp_toujane');
      expect(cod2, isNotNull);
      expect(cod2!.width, 64);
      expect(cod2.height, 36);
      cod2.dispose();

      final rtcw = await MapPreviewLoader.load('rtcw', 'mp_beach');
      expect(rtcw, isNotNull);
      expect(rtcw!.width, 512);
      expect(rtcw.height, 384);
      rtcw.dispose();

      final q3Stock = await MapPreviewLoader.load('quake3', 'q3dm17');
      expect(q3Stock, isNotNull);
      expect(q3Stock!.width, 128);
      expect(q3Stock.height, 96);
      q3Stock.dispose();

      final q3Pro = await MapPreviewLoader.load('quake3', 'pro-q3dm6');
      expect(q3Pro, isNotNull);
      expect(q3Pro!.width, 512);
      expect(q3Pro.height, 512);
      q3Pro.dispose();

      final userShot = await MapPreviewLoader.load('rtcw', 'mp_custom');
      expect(userShot, isNotNull);
      expect(userShot!.width, 200);
      expect(userShot.height, 200);
      userShot.dispose();
    });
  });

  testWidgets('shipped mapshots fallback supports WARDOGS, lets user overrides win, and recovers from corrupt user file', (t) async {
    final sep = Platform.pathSeparator;
    final userDir = Directory('${tmp.path}${sep}user_data')..createSync(recursive: true);
    final shippedDir = Directory('${tmp.path}${sep}shipped_data')..createSync(recursive: true);
    final shippedWd = Directory('${shippedDir.path}${sep}mapshots${sep}wardogs')..createSync(recursive: true);
    File('${shippedWd.path}${sep}bakurani.png').writeAsBytesSync(_validPngOfSize(12, 6));
    File('${shippedWd.path}${sep}bakurani_dayearlyclear.png').writeAsBytesSync(_validPngOfSize(14, 6));

    MapPreviewLoader.setUserDataDir(userDir.path);
    MapPreviewLoader.setShippedDataDir(shippedDir.path);

    expect(MapPreviewLoader.supportsGame('wardogs'), isTrue);
    expect(MapPreviewLoader.hasLocalAssets('wardogs'), isTrue);

    await t.runAsync(() async {
      final shipped = await MapPreviewLoader.load('wardogs', 'Bakurani (Clear, morning)', sky: 'DayEarlyClear');
      expect(shipped, isNotNull);
      expect(shipped!.width, 14);
      shipped.dispose();

      // Corrupt user override with identical candidate stem must fall back to valid shipped mapshot.
      final userWd = Directory('${userDir.path}${sep}mapshots${sep}wardogs')..createSync(recursive: true);
      final corrupt = Uint8List.fromList(<int>[
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x00, 0x04, 0x00, 0x00, 0x00, 0x01,
        0x03, 0x63, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      File('${userWd.path}${sep}bakurani_dayearlyclear.png').writeAsBytesSync(corrupt);

      final recovered = await MapPreviewLoader.load('wardogs', 'Bakurani (Clear, morning)', sky: 'DayEarlyClear');
      expect(recovered, isNotNull);
      expect(recovered!.width, 14, reason: 'corrupt user PNG must not block valid shipped mapshot');
      recovered.dispose();

      // Valid user override immediately supersedes cached shipped fallback.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      File('${userWd.path}${sep}bakurani_dayearlyclear.png').writeAsBytesSync(_validPngOfSize(20, 6));
      final override = await MapPreviewLoader.load('wardogs', 'Bakurani (Clear, morning)', sky: 'DayEarlyClear');
      expect(override, isNotNull);
      expect(override!.width, 20);
      override.dispose();

      // Real repository bundled data/mapshots/wardogs contains all 24 slim JPEGs and loads cleanly.
      final repoData = Directory('${Directory.current.parent.path}${sep}data');
      final repoWd = Directory('${repoData.path}${sep}mapshots${sep}wardogs');
      final jpgs = repoWd.listSync().whereType<File>().where((f) => f.path.toLowerCase().endsWith('.jpg')).toList();
      expect(jpgs.length, 24);
      final totalBytes = jpgs.fold<int>(0, (s, f) => s + f.lengthSync());
      expect(totalBytes, lessThan(700 * 1024));

      MapPreviewLoader.setUserDataDir(null);
      MapPreviewLoader.setShippedDataDir(repoData.path);
      final real = await MapPreviewLoader.load('wardogs', 'Bakurani (Clear, morning)', sky: 'DayEarlyClear');
      expect(real, isNotNull);
      expect(real!.width, 640);
      expect(real.height, 238);
      real.dispose();
    });
  });
}
