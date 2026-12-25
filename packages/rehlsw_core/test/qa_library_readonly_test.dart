// A data folder that takes no file (read only, full disk): saving the library never throws,
// the entries stay for this run (08 G1b).
import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

/// Every write fails as on a read only folder or a full disk.
class _NoWrites extends MemLibFs {
  @override
  void writeAtomic(String path, List<int> bytes) => throw const FileSystemLikeError();
}

class FileSystemLikeError implements Exception {
  const FileSystemLikeError();
}

void main() {
  heldTests();
  upgradeTests();
  test('save and saveAliases on a folder that takes no file keep the entries and do not throw (G1b)', () {
    final lib = Library(_NoWrites(), '/user')..load();
    lib.entries.add(LibraryEntry(id: '00000000-0000-4000-8000-000000000001')..title = 'Quake 3 Arena');
    expect(lib.save, returnsNormally);
    expect(lib.saved, isFalse);
    expect(() => lib.rename('00000000-0000-4000-8000-000000000001', 'Q3'), returnsNormally);
    expect(lib.entries, hasLength(1));
    expect(lib.titleOf(lib.entries.first), 'Q3');
  });
}

/// A file another program holds: its size is known, reading it fails.
class _Held extends MemLibFs {
  bool holding = true;
  @override
  Uint8List? read(String path, {required int max}) => holding && path.endsWith('library.json') ? null : super.read(path, max: max);
}

void heldTests() {
  test('a library.json another program holds is not broken: not moved aside, not written over (G1c)', () {
    final fs = _Held()..writeAtomic('/user/library.json', utf8.encode('[{"Id": "00000000-0000-4000-8000-000000000001", "Title": "Quake 3 Arena"}]'));
    final lib = Library(fs, '/user')..load();
    // the start says so (13 S13b)
    expect(lib.held, isTrue);
    fs.holding = false;
    lib.entries.add(LibraryEntry(id: '00000000-0000-4000-8000-000000000002')..title = 'New');
    lib.save();
    expect(fs.exists('/user/library.json.bad'), isFalse);
    expect(utf8.decode(fs.read('/user/library.json', max: 1 << 20)!), contains('Quake 3 Arena'));
  });
}

void upgradeTests() {
  test('an install time with an offset (old app library.json) keeps its instant through a save (G1d)', () {
    final fs = MemLibFs()
      ..writeAtomic('/user/library.json', utf8.encode('[{"Id": "00000000-0000-4000-8000-000000000001", "Title": "Q3", "InstalledOn": "2026-11-25T19:16:38.4543849+01:00"}]'));
    final lib = Library(fs, '/user')..load();
    final at = lib.entries.single.installedOn;
    lib.save();
    final again = Library(fs, '/user')..load();
    expect(again.entries.single.installedOn.toUtc(), at.toUtc());
    expect(at.toUtc(), DateTime.utc(2026, 11, 25, 18, 16, 38, 454, 384));
  });
}
