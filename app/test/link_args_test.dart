// 16 X74: a start with a rehlsw: link takes the link only; a launcher that hands the link over without quoting adds no switch.
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/env.dart' show startArgs;

void main() {
  test('a link start ignores every other argument (X74)', () {
    // what Windows makes of `"rehlsw.exe" "%1"` with %1 = rehlsw://join/1.2.3.4:27015" --shot=C:\x --bright --restart "
    final injected = <String>['rehlsw://join/1.2.3.4:27015', '--shot=C:\\x', '--bright', '--restart', '--density=large', '--window=games'];
    expect(startArgs(injected), <String>['rehlsw://join/1.2.3.4:27015']);
    expect(startArgs(<String>['--dark', 'REHLSW:server/a.b:1', '--shot=y']), <String>['REHLSW:server/a.b:1']);
    // without a link every argument stays (check runs, the updater's --restart)
    final plain = <String>['--shot=out/x', '--show=settings', '--restart'];
    expect(startArgs(plain), plain);
    expect(startArgs(const <String>[]), isEmpty);
  });
}
