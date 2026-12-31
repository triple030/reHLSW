// The page around the web version: web/_headers allows scripts and fonts of the site only, and index.html holds no
// inline script or style.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final page = File('web/index.html').readAsStringSync();

  test('no inline style, script or handler stands in the page', () {
    expect(page, isNot(contains('<style')));
    expect(RegExp(r'\sstyle=|\son[a-z]+=|javascript:').hasMatch(page), isFalse);
    for (final m in RegExp(r'<script([^>]*)>([\s\S]*?)</script>').allMatches(page)) {
      expect(m[1], contains(' src='));
      expect(m[2]!.trim(), isEmpty);
    }
  });

  test('every file the page names is there, below the folder it is served from', () {
    expect(page, isNot(contains('master.rehlsw.workers.dev')));
    expect(page, contains('<base href="./">'));
    expect(page, contains('<link rel="license" href="https://www.gnu.org/licenses/agpl-3.0.html">'));
    expect(page, contains('<noscript>'));
    expect(page, contains('https://github.com/triple030/reHLSW'));
    expect(page, contains('web_assets/licenses/LICENSE.txt'));
    final named = <String>[for (final m in RegExp(r'(?:src|href)="([^"]+)"').allMatches(page)) m[1]!]..remove('./');
    expect(named, containsAll(<String>['styles.css', 'web_keys.js', 'flutter_bootstrap.js']));
    final hasWebAssets = Directory('web/web_assets').existsSync();
    for (final n in named.where((n) => !n.startsWith('https://'))) {
      if (n.startsWith('web_assets/') && !hasWebAssets) {
        continue;
      }
      expect(File('web/$n').existsSync(), isTrue, reason: n);
    }
  });

  test('the policy allows no inline script and no font of another site', () {
    final lines = File('web/_headers').readAsLinesSync();
    final policy = lines.singleWhere((l) => l.contains('Content-Security-Policy:'));
    expect(lines.first, '/*');
    // the engine sets styles on its own elements, so styles may be inline; scripts never
    expect(
      policy,
      allOf(
        contains("script-src 'self' 'wasm-unsafe-eval';"),
        contains("style-src 'self' 'unsafe-inline';"),
        contains("font-src 'self';"),
        contains("frame-ancestors 'none'"),
      ),
    );
    final parts = <String, String>{
      for (final d in policy.substring(policy.indexOf(':') + 1).split(';').map((d) => d.trim()).where((d) => d.isNotEmpty))
        d.split(' ').first: d,
    };
    expect(parts['script-src'], "script-src 'self' 'wasm-unsafe-eval'");
    expect(parts['script-src'], isNot(contains('unsafe-inline')));
    expect(parts['default-src'], "default-src 'self'");
    // Roboto is bundled (app/fonts): no font file comes from another host
    expect(parts['font-src'], "font-src 'self'");
    expect(parts['upgrade-insecure-requests'], 'upgrade-insecure-requests');
    expect(policy, isNot(contains('fonts.gstatic.com')));
    expect(policy, isNot(contains('fonts.googleapis.com')));
    expect(lines.any((l) => l.trim() == 'Permissions-Policy: camera=(), microphone=(), geolocation=(), payment=(), usb=()'), isTrue);
    expect(lines.any((l) => l.trim() == 'Cross-Origin-Opener-Policy: same-origin'), isTrue);
    expect(lines.any((l) => l.trim() == 'Cross-Origin-Resource-Policy: same-origin'), isTrue);
  });
}
