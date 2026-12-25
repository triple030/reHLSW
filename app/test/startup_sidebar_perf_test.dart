import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/file_reload.dart';
import 'package:rehlsw/core/lang.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'model_test.dart' show q3, q3Net;
import 'support.dart';

class _CountingFs extends plat.MemFs {
  final List<String> reads = <String>[];
  final List<String> lists = <String>[];

  @override
  Uint8List? read(String path, {int max = 1 << 30}) {
    reads.add(plat.MemFs.norm(path));
    return super.read(path, max: max);
  }

  @override
  List<String> list(String dir) {
    lists.add(plat.MemFs.norm(dir));
    return super.list(dir);
  }
}

void main() {
  tearDown(() => Lang.use('English', const {}));

  group('lazy language loading (Lang)', () {
    test('Lang.files and English activation read zero language files; activating one reads only that file and caches it', () {
      final fs = _CountingFs()
        ..write('/shipped/lang/German.txt', utf8.encode('@name = Deutsch\n@version = 10\nConnect => Verbinden\n'))
        ..write('/shipped/lang/French.txt', utf8.encode('@name = Francais\n@version = 10\nConnect => Connecter\n'))
        ..write('/shipped/lang/Spanish.txt', utf8.encode('@name = Espanol\n@version = 10\nConnect => Conectar\n'))
        ..write('/shipped/lang/_template.txt', utf8.encode('@version = 1\n'));

      final langs = Lang.files(fs, '/shipped', '/user');
      expect(fs.lists, isEmpty, reason: 'Lang.files should not list shipped dir eagerly');
      expect(fs.reads, isEmpty, reason: 'Lang.files should not read any language files eagerly');

      Lang.load(langs, 'English');
      expect(fs.reads, isEmpty, reason: 'Selecting English should not read any language file');
      expect(tr('Connect'), 'Connect');

      Lang.load(langs, 'German');
      expect(tr('Connect'), 'Verbinden');
      expect(fs.reads.where((p) => p.contains('/shipped/lang/')), <String>['/shipped/lang/German.txt']);
      expect(fs.reads.any((p) => p.contains('French.txt')), isFalse);
      expect(fs.reads.any((p) => p.contains('Spanish.txt')), isFalse);

      // Second lookup reuses cached parsed map without re-reading shipped file.
      final first = langs.entries('German');
      final shippedReadsBefore = fs.reads.where((p) => p.contains('/shipped/lang/')).length;
      final second = langs.entries('German');
      expect(identical(first, second), isTrue);
      expect(fs.reads.where((p) => p.contains('/shipped/lang/')).length, shippedReadsBefore);

      // Editing the user override file invalidates the cached entries map.
      fs.write('/user/lang/German.txt', utf8.encode('Connect => Direkt verbinden\n'));
      Lang.load(langs, 'German');
      expect(tr('Connect'), 'Direkt verbinden');
    });

    test('IoFs available() and warm ensureUserFiles() resolve display names and versions cleanly', () {
      final dir = Directory.systemTemp.createTempSync('rehlsw-lazy-lang');
      addTearDown(() => dir.deleteSync(recursive: true));

      final langs = Lang.files(const plat.IoFs(), '../data', dir.path);
      final avail = langs.available();
      expect(avail.first, (key: 'English', name: 'English'));
      expect(avail.any((e) => e.key == 'German' && e.name == 'Deutsch'), isTrue);

      final firstCopy = langs.ensureUserFiles();
      expect(firstCopy['German'], 'copied');
      expect(firstCopy['_template'], 'copied');

      final secondCopy = langs.ensureUserFiles();
      expect(secondCopy['German'], 'kept');
      expect(secondCopy['_template'], 'kept');
    });
  });

  group('non-blocking file_reload checks', () {
    test('async stamp helpers match synchronous stamp format', () async {
      final dir = Directory.systemTemp.createTempSync('rehlsw-async-stamp');
      addTearDown(() => dir.deleteSync(recursive: true));

      expect(await fileStampAsync('${dir.path}/missing.yml'), fileStamp('${dir.path}/missing.yml'));
      expect(await filesStampAsync('${dir.path}/missing', (_) => true), filesStamp('${dir.path}/missing', (_) => true));
      expect(await GameFilesReload.userStampAsync(dir.path), GameFilesReload.userStamp(dir.path));

      File('${dir.path}/games_user.yml').writeAsStringSync('games:\n  testg:\n    title: Test G\n');
      Directory('${dir.path}/usergames').createSync();
      File('${dir.path}/usergames/a.yml').writeAsStringSync('games: {}\n');
      File('${dir.path}/usergames/b.yml').writeAsStringSync('games: {}\n');
      File('${dir.path}/usergames/skip.txt').writeAsStringSync('ignore\n');

      expect(
        await filesStampAsync('${dir.path}/usergames', (n) => n.toLowerCase().endsWith('.yml')),
        filesStamp('${dir.path}/usergames', (n) => n.toLowerCase().endsWith('.yml')),
      );
      expect(await GameFilesReload.userStampAsync(dir.path), GameFilesReload.userStamp(dir.path));
    });

    test('ReloadWatch.async skips overlapping ticks and fires when stamp changes', () async {
      var stampValue = 'v1';
      var calls = 0;
      var changes = 0;
      final gate = Completer<void>();

      final watch = ReloadWatch.async(
        () async {
          calls++;
          if (calls == 2) {
            await gate.future;
          }
          return stampValue;
        },
        () => changes++,
      );

      // First tick records baseline without firing changed.
      expect(await watch.tickAsync(), isFalse);
      expect(calls, 1);
      expect(changes, 0);

      // Start an in-flight check and fire an overlapping tick while blocked.
      stampValue = 'v2';
      final first = watch.tickAsync();
      expect(watch.checking, isTrue);
      expect(await watch.tickAsync(), isFalse, reason: 'overlapping tick must be skipped');
      expect(calls, 2);

      gate.complete();
      expect(await first, isTrue);
      expect(watch.checking, isFalse);
      expect(changes, 1);

      // Unchanged next tick returns false.
      expect(await watch.tickAsync(), isFalse);
      expect(changes, 1);
    });

    test('GameFilesReload supports asyncStamp via watch.tickAsync', () async {
      final dir = Directory.systemTemp.createTempSync('rehlsw-reload-async');
      addTearDown(() => dir.deleteSync(recursive: true));

      final user = File('${dir.path}/games_user.yml')..writeAsStringSync('games:\n  alpha1:\n    title: Alpha One\n');
      Catalog build() => Catalog.build(DirCatalogFiles('../data', userDir: dir.path));
      final c = build();
      var redraws = 0;

      final reload = GameFilesReload(
        catalog: c,
        build: build,
        stamp: () => GameFilesReload.userStamp(dir.path),
        asyncStamp: () => GameFilesReload.userStampAsync(dir.path),
        onReloaded: () => redraws++,
      );

      expect(await reload.watch.tickAsync(), isFalse);
      user.writeAsStringSync('games:\n  alpha2:\n    title: Alpha Two Longer\n');
      expect(await reload.watch.tickAsync(), isTrue);
      expect(c.byKey('alpha2')?.name, 'Alpha Two Longer');
      expect(redraws, 1);
    });
  });

  group('off-thread cache write (_CacheJob)', () {
    test('IoFs cache save writes atomically off-thread, coalesces concurrent saves, and leaves no temp files', () async {
      final dir = Directory.systemTemp.createTempSync('rehlsw-cache-io');
      addTearDown(() => dir.deleteSync(recursive: true));

      final rows = <ServerRecord>[
        for (var i = 0; i < 250; i++) rec('IO Server $i', '10.2.0.${1 + i % 250}', 27960 + (i ~/ 250)),
      ];
      final m = ServersModel(
        catalog: catalog,
        net: FakeNet(internet: <String, List<ServerRecord>>{q3: rows}),
        settings: plat.Settings()..setBool('srv.hideDead', false),
        fs: const plat.IoFs(),
        userDir: dir.path,
      )
        ..setTab(ServersTab.internet)
        ..chooseGame(q3);

      while (m.scanning) {
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      // Trigger a second save immediately while the first off-thread write may still be in flight.
      m.saveCache();
      await m.pendingCacheWrite;

      final cacheFile = File('${dir.path}/servers.cache.json');
      expect(cacheFile.existsSync(), isTrue);
      final onDisk = cacheFile.readAsBytesSync();
      final g = m.internetList!;
      final expected = ServersModel.cacheBytes(<(String, String, int, List<ServerRecord>)>[
        (g.game, g.at!.toUtc().toIso8601String(), g.leftOut, <ServerRecord>[for (final r in g.rows) r.rec]),
      ]);
      expect(onDisk, expected);

      final leftovers = dir.listSync().where((e) => e.path.endsWith('.tmp')).toList();
      expect(leftovers, isEmpty, reason: 'no leftover temp files after atomic rename');

      m.dispose();
    });

    test('IoFs off-thread cache save cleanly replaces corrupt existing cache and reloads cleanly', () async {
      final dir = Directory.systemTemp.createTempSync('rehlsw-cache-bad');
      addTearDown(() => dir.deleteSync(recursive: true));

      final cachePath = '${dir.path}/servers.cache.json';
      File(cachePath).writeAsStringSync('{corrupt-json');

      final rows = <ServerRecord>[rec('Fresh 1', '10.3.0.1', 27960)];
      final m = ServersModel(
        catalog: catalog,
        net: FakeNet(internet: <String, List<ServerRecord>>{q3: rows}),
        settings: plat.Settings()..setBool('srv.hideDead', false),
        fs: const plat.IoFs(),
        userDir: dir.path,
      )
        ..setTab(ServersTab.internet)
        ..chooseGame(q3);

      while (m.scanning) {
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      await m.pendingCacheWrite;

      final decoded = jsonDecode(File(cachePath).readAsStringSync()) as Map<String, Object?>;
      expect(decoded['Schema'], 2);
      final lists = decoded['Lists']! as List<Object?>;
      final savedRows = (lists.single! as Map<String, Object?>)['Rows']! as List<Object?>;
      expect((savedRows.single! as Map<String, Object?>)['name'], 'Fresh 1');
      m.dispose();
    });

    test('IoFs flushCache writes synchronously for large sliced cache before dispose', () async {
      final dir = Directory.systemTemp.createTempSync('rehlsw-cache-flush');
      addTearDown(() => dir.deleteSync(recursive: true));

      final rows = <ServerRecord>[
        for (var i = 0; i < 4500; i++) rec('Bulk $i', '10.4.${i ~/ 250}.${1 + i % 250}', 27960),
      ];
      final m = ServersModel(
        catalog: catalog,
        net: FakeNet(internet: <String, List<ServerRecord>>{q3: rows}),
        settings: plat.Settings()..setBool('srv.hideDead', false),
        fs: const plat.IoFs(),
        userDir: dir.path,
      )
        ..setTab(ServersTab.internet)
        ..chooseGame(q3);

      while (m.scanning) {
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      m
        ..flushCache()
        ..dispose();

      final decoded = jsonDecode(File('${dir.path}/servers.cache.json').readAsStringSync()) as Map<String, Object?>;
      final lists = decoded['Lists']! as List<Object?>;
      final savedRows = (lists.single! as Map<String, Object?>)['Rows']! as List<Object?>;
      expect(savedRows, hasLength(4500));
    });

    test('IoFs flushCache is never overwritten by an older in-flight off-thread cache write', () async {
      final dir = Directory.systemTemp.createTempSync('rehlsw-cache-race');
      addTearDown(() => dir.deleteSync(recursive: true));

      final rows = <ServerRecord>[
        for (var i = 0; i < 1500; i++) rec('Old $i', '10.5.${i ~/ 250}.${1 + i % 250}', 27960),
      ];
      final m = ServersModel(
        catalog: catalog,
        net: FakeNet(internet: <String, List<ServerRecord>>{q3: rows}),
        settings: plat.Settings()..setBool('srv.hideDead', false),
        fs: const plat.IoFs(),
        userDir: dir.path,
      )
        ..setTab(ServersTab.internet)
        ..chooseGame(q3);

      while (m.scanning) {
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      // First off-thread write is now in flight with "Old 0". Mutate row, queue newer save, and flush synchronously.
      m.internetList!.rows.first.answer(rec('Newer 0', '10.5.0.1', 27960));
      m.saveCache();
      m.flushCache();
      await m.pendingCacheWrite;

      final decoded = jsonDecode(File('${dir.path}/servers.cache.json').readAsStringSync()) as Map<String, Object?>;
      final lists = decoded['Lists']! as List<Object?>;
      final savedRows = (lists.single! as Map<String, Object?>)['Rows']! as List<Object?>;
      expect((savedRows.first! as Map<String, Object?>)['name'], 'Newer 0');
      final leftovers = dir.listSync().where((e) => e.path.endsWith('.tmp')).toList();
      expect(leftovers, isEmpty);
      m.dispose();
    });
  });

  group('game picker popup rendering and selection', () {
    testWidgets('GamePicker opens, filters, and picks a game cleanly', (t) async {
      final m = model(net: q3Net());
      await pumpApp(t, m);

      await t.tap(find.byKey(const ValueKey<String>('game-picker')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('game-picker-popup')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('popup-heading:All games')), findsOneWidget);

      await t.enterText(find.byKey(const ValueKey<String>('game-picker:filter')), 'Quake 3');
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('popup:$q3')), findsOneWidget);

      await t.tap(find.byKey(const ValueKey<String>('popup:$q3')));
      await t.pumpAndSettle();
      expect(m.game, q3);
      expect(find.byKey(const ValueKey<String>('game-picker-popup')), findsNothing);
    });
  });
}
