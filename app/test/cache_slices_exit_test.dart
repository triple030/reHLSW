// 05 L27c: while a cache write runs in slices the file on disk is always a whole old or new cache; the clean end
// (13 S43b) finishes it even when stopping the services throws; a file another program held is left alone (L27b).
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/clean_exit.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

const _path = '/user/servers.cache.json';

List<ServerRecord> _rows(String tag) => [for (var i = 0; i < 9000; i++) rec('$tag $i', '10.1.${i ~/ 250}.${1 + i % 250}', 27960)];

Future<void> _scanned(ServersModel m) async {
  while (m.scanning) {
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

/// A model whose Quake 3 scan found 9000 [tag] rows; its cache write runs in slices.
Future<(ServersModel, plat.MemFs, List<ServerRecord>)> _model(String tag, {plat.MemFs? fs}) async {
  final rows = _rows(tag);
  final f = fs ?? plat.MemFs();
  final m = model(net: FakeNet(internet: {'Quake 3 Arena': rows}), fs: f)
    ..setTab(ServersTab.internet)
    ..chooseGame('Quake 3 Arena');
  await _scanned(m);
  return (m, f, rows);
}

/// The names of the cached rows, or null when the bytes are no whole cache file.
List<String>? _names(Uint8List? b) {
  try {
    final j = jsonDecode(utf8.decode(b!)) as Map<String, Object?>;
    return [
      for (final l in j['Lists']! as List<Object?>)
        for (final r in (l! as Map<String, Object?>)['Rows']! as List<Object?>) (r! as Map<String, Object?>)['name']! as String,
    ];
  } on Object {
    return null;
  }
}

void main() {
  test('between slices the file is the whole old cache; a second save wins; the end is the whole new cache', () async {
    final (m, fs, rows) = await _model('old');
    m.flushCache();
    final old = fs.read(_path);
    expect(_names(old), hasLength(9000));

    ServersModel.cacheTurns = <int>[];
    addTearDown(() => ServersModel.cacheTurns = null);
    // Refresh all: another scan finds other rows; its end writes in slices
    rows
      ..clear()
      ..addAll(_rows('new'));
    await m.refreshAll();
    await _scanned(m);
    final seen = <List<String>?>[];
    for (var i = 0; i < 3; i++) {
      seen.add(_names(fs.read(_path)));
      await Future<void>.delayed(Duration.zero);
    }
    // a save while the slices run: the newer one replaces it
    m.saveCache();
    while (identical(fs.read(_path), old) || _names(fs.read(_path))!.first.startsWith('old ')) {
      seen.add(_names(fs.read(_path)));
      await Future<void>.delayed(Duration.zero);
    }
    for (final s in seen) {
      expect(s, isNotNull, reason: 'never a cut file');
      expect(s!.every((n) => n.startsWith('old ')) || s.every((n) => n.startsWith('new ')), isTrue, reason: 'never mixed');
    }
    expect(seen.first!.first, startsWith('old '), reason: 'the old file stays while slices run');
    final now = _names(fs.read(_path))!;
    expect(now, hasLength(9000));
    expect(now.every((n) => n.startsWith('new ')), isTrue);
    expect(ServersModel.cacheTurns, isNotEmpty);
    expect(ServersModel.cacheTurns!.every((n) => n <= ServersModel.cacheSlice), isTrue);
    m.dispose();
  });

  test('the clean end finishes a cache write in slices, even when stopping the services throws', () async {
    final (m, fs, _) = await _model('end');
    expect(fs.read(_path), isNull, reason: 'the scan end writes in slices');
    final exit = CleanExit(
      stopServices: () => throw StateError('a service would not stop'),
      flushFiles: m.flushCache,
      saveNow: () {},
      releaseLock: () {},
    );
    await exit.run();
    expect(_names(fs.read(_path)), hasLength(9000));
    m.dispose();
  });

  test('a cache file another program held at the start is not written by the slices (L27b)', () async {
    final fs = _HeldFs()..files[_path] = Uint8List.fromList(utf8.encode('{"Schema":2,"Lists":[]}'));
    final (m, _, _) = await _model('held', fs: fs);
    fs.holding = false;
    m.saveCache();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    m
      ..flushCache()
      ..dispose();
    expect(utf8.decode(fs.files[_path]!), '{"Schema":2,"Lists":[]}');
  });
}

class _HeldFs extends plat.MemFs {
  bool holding = true;
  @override
  Uint8List? read(String path, {int max = 1 << 30}) => holding && path == _path ? null : super.read(path, max: max);
}
