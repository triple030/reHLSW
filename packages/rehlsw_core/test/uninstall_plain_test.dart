/// Uninstall (08 G3, GD9a): a failure outside the delete of one file is a plain sentence; the full text goes to errors.log (16 X101).
library;

import 'dart:convert';
import 'dart:io' show FileSystemException, OSError;

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

/// A folder whose listing the system refuses.
class _ListRefused extends MemLibFs {
  @override
  List<String> files(String dir) {
    if (dir.endsWith('/maps')) {
      throw FileSystemException('Cannot open directory', dir, const OSError('Access is denied.', 5));
    }
    return super.files(dir);
  }
}

void main() {
  test('16 X101 08 G3 an Uninstall that fails outside a file delete says the plain reason, never the exception text', () async {
    final fs = _ListRefused()
      ..put('/games/QuakeWorld/$gameMarker', utf8.encode('quakeworld'))
      ..put('/games/QuakeWorld/maps/m1.bsp', [1]);
    final lib = Library(fs, '/user')..entries.add(LibraryEntry(id: 'a')..path = '/games/QuakeWorld');
    final logged = <String>[];
    final before = BoundLog.sink;
    BoundLog.sink = logged.add;
    addTearDown(() => BoundLog.sink = before);
    final err = await Uninstaller(lib).uninstall('a');
    expect(err, 'Could not read /games/QuakeWorld/maps: Access is denied.');
    expect(err, isNot(contains('FileSystemException')));
    expect(logged.single, startsWith('Uninstall: FileSystemException: Cannot open directory'));
    expect((fs.exists('/games/QuakeWorld/maps/m1.bsp'), lib.byId('a') != null), (true, true));
  });
}
