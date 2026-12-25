import 'dart:convert';
import 'dart:io' show FileSystemException;
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/library_adapter.dart' show MemTransport, answer;
import 'library_test.dart' show makeZip;

/// Files held open by a writer cannot be deleted, as on Windows.
class _HeldFs extends MemLibFs {
  final Set<String> open = {};
  @override
  LibFsWriter openWrite(String path) {
    open.add(path);
    return _HeldWriter(this, path, super.openWrite(path));
  }

  @override
  void delete(String path) {
    if (open.contains(path)) throw FileSystemException('The file is in use', path);
    super.delete(path);
  }
}

class _HeldWriter implements LibFsWriter {
  _HeldWriter(this.fs, this.path, this.inner);
  final _HeldFs fs;
  final String path;
  final LibFsWriter inner;
  @override
  void add(List<int> bytes) => inner.add(bytes);
  @override
  void close() {
    inner.close();
    fs.open.remove(path);
  }
}

class _BrokenInflater implements ChunkInflater {
  @override
  bool add(Uint8List packed, bool Function(Uint8List part) out) => throw const FormatException('bad deflate data');
  @override
  bool finish(bool Function(Uint8List part) out) => throw const FormatException('bad deflate data');
}

void main() {
  test('08 G36 a broken deflate stream returns a reason and leaves no part file', () async {
    final pak = Uint8List.fromList(List.generate(1 << 16, (i) => i % 251));
    final zip = makeZip([('ID1/PAK0.PAK', pak, true)]);
    final t = MemTransport({
      'https://api.github.com/repos/nQuake/distfiles/releases/latest': (h) => answer(
          200,
          utf8.encode(jsonEncode({
            'tag_name': 'qsw',
            'assets': [
              {
                'name': 'qsw106.zip',
                'size': zip.length,
                'browser_download_url': 'https://github.com/nQuake/distfiles/releases/download/qsw/qsw106.zip',
                'digest': 'sha256:${sha256Hex(zip)}',
              }
            ],
          }))),
      'https://github.com/nQuake/distfiles/releases/download/qsw/qsw106.zip': (h) => answer(200, zip),
    });
    final fs = _HeldFs()..mkdirs('C:/Games/ezQuake');
    final g = LibraryEntry(id: '00000000-0000-0000-0000-000000000001')
      ..gameKey = 'quakeworld'
      ..path = 'C:/Games/ezQuake';
    final err = await QuakeShareware.install(fs, g, ReleaseResolver(t, fs, 'C:/cache', nowMs: () => 0), Downloader(t), _BrokenInflater.new,
        expectSize: pak.length, expectSha256: sha256Hex(pak));
    expect(err, isNotNull);
    expect(fs.open, isEmpty);
    expect(fs.files('C:/Games/ezQuake/id1'), isEmpty);
  });
}
