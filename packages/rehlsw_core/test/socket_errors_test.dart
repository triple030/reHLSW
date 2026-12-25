// 16 X: an ICMP error of a UDP socket (Windows: "network unreachable", errno 1232) comes as an error event
// on the socket's stream. Seen live in a Rust list scan: no onError means an unhandled exception (the tool died, the
// app logged it). Every listen on a datagram socket of the packages takes its errors.
import 'dart:io';

import 'package:test/test.dart';

void main() {
  test('every datagram socket listen has an onError', () {
    final bad = <String>[];
    for (final dir in ['lib']) {
      for (final f in Directory(dir).listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
        final src = f.readAsStringSync();
        if (!src.contains('RawSocketEvent')) continue;
        for (final m in RegExp(r'\.listen\(\((?:ev|e)\) \{').allMatches(src)) {
          // the listen call up to its closing ");" at the same depth
          var depth = 0, i = m.start + 7;
          for (; i < src.length; i++) {
            final c = src[i];
            if (c == '(' || c == '{') depth++;
            if (c == ')' || c == '}') depth--;
            if (depth == 0) break;
          }
          if (!src.substring(m.start, i).contains('onError')) bad.add('${f.path}:${src.substring(0, m.start).split('\n').length}');
        }
      }
    }
    expect(bad, isEmpty);
  });
}
