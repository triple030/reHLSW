// X80a when the folder is there and may be listed, but takes no new file (the other
// branch of X80a: the lock file cannot be opened, the folder probe says so).
import 'dart:io';

import 'package:rehlsw_platform/rehlsw_platform.dart';
import 'package:test/test.dart';

class _NoDirs extends MemFs {
  @override
  void mkdirs(String path) => throw FsError('access denied');
}

void main() {
  test('REHLSW_DATA that cannot be made: the start goes on with that folder (13 S6a)', () {
    final d = DataFolders.resolve(dataOverride: 'Z:/gone/data', program: 'C:/x/rehlsw.exe', profile: 'C:/p', fs: _NoDirs(), pid: 1);
    expect(d.data, 'Z:/gone/data');
  });

  test('a folder that takes no new file: the start runs without the lock, no hand over to nobody (X80a)', () async {
    final tmp = Directory.systemTemp.createTempSync('qa_ipc');
    final who = Platform.environment['USERNAME'] ?? '';
    // deny "create files" only: the folder itself can still be "made" (it exists), so only the lock file fails
    Process.runSync('icacls', [tmp.path, '/deny', '$who:(WD)']);
    addTearDown(() {
      Process.runSync('icacls', [tmp.path, '/remove:d', who]);
      tmp.deleteSync(recursive: true);
    });
    expect(() => File('${tmp.path}/probe').writeAsStringSync('x'), throwsA(isA<FileSystemException>()), reason: 'the deny took no effect');
    final a = Instance(tmp.path);
    expect(await a.acquire(), isTrue);
    expect(a.locked, isFalse);
    expect(await Instance(tmp.path).acquire(), isTrue);
    a.release();
  }, testOn: 'windows');
}
