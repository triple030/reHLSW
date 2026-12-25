/// The master of a query template (03-masters rule 38): JSON over http(s), a dotted path to the list.
library;

import 'dart:convert';

import '../catalog/game_def.dart';
import '../common/json_bounded.dart';
import '../query/family.dart';
import '../query/record.dart';
import 'lists.dart';

Future<List<Endpoint>> templateMaster(QueryEnv env, QueryTemplateDef t) async {
  final res = <Endpoint>[];
  if (t.masterUrl.isEmpty) return res;
  final a = await env.net.getUrl(t.masterUrl, maxBytes: 4000000, timeoutMs: 12000);
  if (a == null || a.status < 200 || a.status > 299) return res;
  Object? el = boundedJson(utf8.decode(a.body, allowMalformed: true), maxChars: 4000000, maxDepth: 16);
  for (final seg in t.masterPath.split('.').where((x) => x.isNotEmpty)) {
    if (el is! Map || !el.containsKey(seg)) return res;
    el = el[seg];
  }
  if (el is! List) return res;
  for (final x in el.take(3000)) {
    var addr = '';
    var port = 0;
    if (x is String) {
      addr = x;
    } else if (x is Map) {
      for (final n in const ['address', 'addr', 'ip', 'host']) {
        if (x[n] is String) {
          addr = x[n] as String;
          break;
        }
      }
      final pv = x['port'];
      port = pv is int ? pv : (pv is String ? int.tryParse(pv) ?? 0 : 0);
    }
    final c = addr.lastIndexOf(':');
    if (c > 0 && port == 0) {
      final p2 = int.tryParse(addr.substring(c + 1));
      if (p2 != null) {
        port = p2;
        addr = addr.substring(0, c);
      }
    }
    final q = port + t.portOffset;
    if (v4Bytes(addr) != null && port > 0 && port < 65536 && q > 0 && q < 65536) res.add(Endpoint(addr, q));
  }
  return res;
}
