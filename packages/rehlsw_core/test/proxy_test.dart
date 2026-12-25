import 'dart:convert';
import 'dart:io';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

// 16 X98: HTTP goes through the user's proxy (WinINet setting or environment), bounded, direct as fallback.
void main() {
  test('WinINet strings', () {
    final one = ProxyRules.fromWinInet('proxy.corp:3128', '<local>;*.lan;10.*');
    expect(one.find(Uri.parse('https://api.steampowered.com/x')), 'PROXY proxy.corp:3128; DIRECT');
    expect(one.find(Uri.parse('http://fileserver/x')), 'DIRECT');
    expect(one.find(Uri.parse('http://box.lan/x')), 'DIRECT');
    expect(one.find(Uri.parse('http://10.0.0.5/x')), 'DIRECT');
    expect(one.find(Uri.parse('http://127.0.0.1:8080/x')), 'DIRECT');
    final split = ProxyRules.fromWinInet('http=p1:8080;https=p2:8443;socks=s:1080', null);
    expect(split.find(Uri.parse('http://a.b/')), 'PROXY p1:8080; DIRECT');
    expect(split.find(Uri.parse('https://a.b/')), 'PROXY p2:8443; DIRECT');
    expect(ProxyRules.fromWinInet('', null).isNone, isTrue);
    expect(ProxyRules.fromWinInet('bad host;;', null).find(Uri.parse('http://a.b/')), 'DIRECT');
    expect(ProxyRules.fromWinInet('x' * 5000, null).isNone, isTrue);
  });

  test('environment', () {
    final e = ProxyRules.fromEnv({'HTTPS_PROXY': 'http://user:secret@gate:8080/', 'NO_PROXY': 'master.example,.lan'})!;
    expect(e.find(Uri.parse('https://a.b/')), 'PROXY gate:8080; DIRECT');
    expect(e.find(Uri.parse('https://master.example/')), 'DIRECT');
    expect(e.find(Uri.parse('http://x.lan/')), 'DIRECT');
    expect(ProxyRules.fromEnv({}), isNull);
  });

  test('a master list over HTTP goes through the proxy', () async {
    final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final asked = <String>[];
    proxy.listen((r) {
      asked.add('${r.method} ${r.uri}');
      r.response
        ..statusCode = 200
        ..write('via proxy');
      r.response.close();
    });
    systemProxyForTest = ProxyRules.fromWinInet('127.0.0.1:${proxy.port}', null);
    addTearDown(() async {
      systemProxyForTest = null;
      await proxy.close(force: true);
    });
    final a = await IoNetwork(SystemClock()).getUrl('http://master.invalid/list', maxBytes: 1000, timeoutMs: 3000);
    expect(asked, ['GET http://master.invalid/list']);
    expect(utf8.decode(a!.body), 'via proxy');
  });
}
