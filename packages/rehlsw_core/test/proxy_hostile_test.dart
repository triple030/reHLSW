import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

// 16 X98: a hostile proxy value from the environment or the registry is refused, never half used.
void main() {
  final u = Uri.parse('https://a.b/');

  test('only a plain host or an http:// proxy is taken', () {
    for (final bad in [
      'file://gate/etc/passwd',
      'file:///etc/passwd',
      'socks5://gate:1080',
      'socks://gate:1080',
      'https://gate:8443',
      'ftp://gate:21',
      'gate:8080\r\nX-Evil: 1',
      'gate\n:8080',
      'gate:99999',
      'gate:0',
      '[::1]:99999',
      'a' * 301,
      '${'a' * 250}.b:8080${' ' * 60}x',
      '',
      '  ',
    ]) {
      expect(ProxyRules.fromEnv({'HTTPS_PROXY': bad}), isNull, reason: 'env ${bad.length > 40 ? bad.substring(0, 40) : bad}');
      expect(ProxyRules.fromWinInet(bad, null).find(u), 'DIRECT', reason: 'WinINet $bad');
    }
    expect(ProxyRules.fromEnv({'HTTPS_PROXY': 'http://gate:8080'})!.find(u), 'PROXY gate:8080; DIRECT');
    expect(ProxyRules.fromEnv({'HTTPS_PROXY': 'HTTP://gate:8080'})!.find(u), 'PROXY gate:8080; DIRECT');
    expect(ProxyRules.fromEnv({'HTTPS_PROXY': 'gate'})!.find(u), 'PROXY gate:80; DIRECT');
    expect(ProxyRules.fromEnv({'HTTPS_PROXY': '[::1]:3128'})!.find(u), 'PROXY [::1]:3128; DIRECT');
  });

  test('credentials never reach the proxy line', () {
    final e = ProxyRules.fromEnv({'HTTPS_PROXY': 'http://us%40er:p@ss:w@rd@gate:8080'})!;
    expect(e.find(u), 'PROXY gate:8080; DIRECT');
    expect(e.find(u), isNot(contains('rd')));
  });

  test('a bypass list with many stars stays fast', () {
    final pattern = List.filled(40, 'a').join('*');
    final rules = ProxyRules.fromWinInet('gate:8080', '*$pattern*c');
    final host = '${'a' * 200}.com';
    final sw = Stopwatch()..start();
    expect(rules.find(Uri.parse('https://$host/')), 'PROXY gate:8080; DIRECT');
    expect(sw.elapsedMilliseconds, lessThan(500));
    expect(ProxyRules.fromWinInet('gate:8080', '*.example.*;a*b*c').find(Uri.parse('http://x.example.org/')), 'DIRECT');
    expect(ProxyRules.fromWinInet('gate:8080', 'a*b*c').find(Uri.parse('http://axxbyyc/')), 'DIRECT');
    expect(ProxyRules.fromWinInet('gate:8080', 'a*b*c').find(Uri.parse('http://axxbyy/')), 'PROXY gate:8080; DIRECT');
  });
}
