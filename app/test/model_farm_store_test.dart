// 16 X90c: the farm store never writes a file its reader refuses (the bound counts bytes, not characters).
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/ban_store.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

void main() {
  test('16 X90c a text of multi byte characters over 64 KiB is not written', () {
    final fs = plat.MemFs();
    final s = SteamFarmStore(fs, '/user');
    final text = 'ä' * (SteamFarmStore.maxFileBytes ~/ 2 + 10);
    expect(text.length, lessThan(SteamFarmStore.maxFileBytes));
    s.save('appid\\1', text);
    expect(s.load('appid\\1'), isNull);
    expect(fs.list('/user/steam-farms'), isEmpty);
    s.save('appid\\1', 'ok');
    expect(s.load('appid\\1'), 'ok');
  });
}
