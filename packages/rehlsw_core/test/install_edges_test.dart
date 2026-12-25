// Install target and archive path edges the goldens left open (mutation checks: these mutations survived).
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  test('08 G31: a folder that holds only other folders (no marker) is refused as well', () {
    final fs = MemLibFs()..mkdirs(r'C:\G\Busy\sub');
    expect(checkInstallTarget(fs, r'C:\G', 'Busy'), contains('already has other files'));
    fs.put(r'C:\G\Ours\.rehlsw-game', Uint8List.fromList([0x71]));
    fs.mkdirs(r'C:\G\Ours\baseq3');
    expect(checkInstallTarget(fs, r'C:\G', 'Ours'), isNull, reason: 'our own folder (marker) may be used again');
    expect(checkInstallTarget(fs, r'C:\G', 'New'), isNull);
  });

  test('08 G32, 16 X53: an archive path never holds a drive or stream colon, .. or an empty part', () {
    for (final bad in const ['C:evil.dll', 'a/C:/x', 'game/file.txt:stream', '../x', 'a/../../x', '/abs', 'a//b', '']) {
      expect(safeRelative(bad), isFalse, reason: bad);
    }
    for (final ok in const ['baseq3/pak0.pk3', 'a/b/c.txt', 'readme.txt']) {
      expect(safeRelative(ok), isTrue, reason: ok);
    }
  });

  test('08 G32: an extra never writes our own marker file', () {
    expect(extraNameOk('.rehlsw-game'), isFalse);
    expect(extraNameOk('maps/.REHLSW-game'), isFalse);
    expect(extraNameOk('maps/q3dm17.bsp'), isTrue);
  });

  test('08 G31: pdir and checkInstallTarget handle root children and allowExisting', () {
    final fs = MemLibFs()..put('/Existing/data.pk3', Uint8List.fromList([1]));
    expect(pdir('/Xonotic'), '/');
    expect(pdir(r'C:\Xonotic'), r'C:\');
    expect(pdir('C:/Xonotic'), 'C:/');
    expect(pdir('relative'), '');
    expect(pdir('/home/user/Games/Xonotic'), '/home/user/Games');
    expect(checkInstallTarget(fs, pdir('/Xonotic'), pname('/Xonotic')), isNull);
    expect(checkInstallTarget(fs, pdir(r'C:\Xonotic'), pname(r'C:\Xonotic')), isNull);
    expect(checkInstallTarget(fs, pdir('/'), pname('/')), 'Choose a folder.');
    expect(checkInstallTarget(fs, pdir(r'C:\'), pname(r'C:\')), 'Choose a folder.');
    expect(checkInstallTarget(fs, pdir('/Existing'), pname('/Existing')), contains('already has other files'));
    expect(checkInstallTarget(fs, pdir('/Existing'), pname('/Existing'), allowExisting: true), isNull);
    expect(checkInstallTarget(fs, '', '', allowExisting: true), 'Choose a folder.');
    expect(checkInstallTarget(fs, 'relative', 'Game', allowExisting: true), 'Give the full path of a folder.');
  });
}
