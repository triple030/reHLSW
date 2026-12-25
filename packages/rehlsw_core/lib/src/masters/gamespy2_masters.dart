/// GameSpy server browsing 2 lists (03-masters rule 27h): the list request over TCP, the answer encrypted with enctypeX.
/// The enctypeX decoder is a port of "GS enctypeX servers list decoder" 0.1.3b by Luigi Auriemma (GPL 2 or later).
library;

import 'dart:math';
import 'dart:typed_data';

import '../common/bytes.dart';
import '../query/family.dart';
import '../query/record.dart';
import 'lists.dart' show v4Bytes;
import 'udp_master.dart';

const int gs2MaxBytes = 2 << 20, gs2MaxServers = 20000, gs2Ms = 15000;

int _func5(Uint8List k, int cnt, List<int> id, List<int> n) {
  if (cnt == 0) return 0;
  var mask = 1;
  if (cnt > 1) {
    do {
      mask = (mask << 1) + 1;
    } while (mask < cnt);
  }
  var i = 0, tmp = 0;
  do {
    n[0] = k[n[0] & 0xFF] + id[n[1]];
    n[1]++;
    if (n[1] >= id.length) {
      n[1] = 0;
      n[0] += id.length;
    }
    tmp = n[0] & mask;
    if (++i > 11) tmp %= cnt;
  } while (tmp > cnt);
  return tmp;
}

void _func4(Uint8List k, List<int> id) {
  if (id.isEmpty) return;
  final n = [0, 0];
  for (var i = 0; i < 256; i++) {
    k[i] = i;
  }
  for (var i = 255; i >= 0; i--) {
    final t1 = _func5(k, i, id, n) & 0xFF;
    final t2 = k[i];
    k[i] = k[t1];
    k[t1] = t2;
  }
  k[256] = k[1];
  k[257] = k[3];
  k[258] = k[5];
  k[259] = k[7];
  k[260] = k[n[0] & 0xFF];
}

int _func7(Uint8List k, int d) {
  var a = k[256], b = k[257], c = k[a];
  k[256] = (a + 1) & 0xFF;
  k[257] = (b + c) & 0xFF;
  a = k[260];
  b = k[257];
  b = k[b];
  c = k[a];
  k[a] = b;
  a = k[259];
  b = k[257];
  a = k[a];
  k[b] = a;
  a = k[256];
  b = k[259];
  a = k[a];
  k[b] = a;
  a = k[256];
  k[a] = c;
  b = k[258];
  a = k[c];
  c = k[259];
  b = (b + a) & 0xFF;
  k[258] = b;
  a = b;
  c = k[c];
  b = k[257];
  b = k[b];
  a = k[a];
  c = (c + b) & 0xFF;
  b = k[260];
  b = k[b];
  c = (c + b) & 0xFF;
  b = k[c];
  c = k[256];
  c = k[c];
  a = (a + c) & 0xFF;
  c = k[b];
  b = k[a];
  k[260] = d;
  c = (c ^ b ^ d) & 0xFF;
  k[259] = c;
  return c;
}

/// enctypeX over a stream (03 rule 27h): [add] decrypts each new chunk once; nothing until the header is in.
class EnctypeX {
  EnctypeX(this.key, List<int> validate) : _v = List<int>.of(validate);
  final String key;
  final List<int> _v;
  final Uint8List _k = Uint8List(261);
  final BytesBuilder _head = BytesBuilder();
  bool _ready = false;

  /// True once the header and its key data are in.
  bool get ready => _ready;

  /// The decrypted bytes of [chunk] (empty while the header is not complete).
  Uint8List add(List<int> chunk) {
    var data = chunk;
    if (!_ready) {
      if (key.isEmpty || _v.length != 8 || chunk.isEmpty) return Uint8List(0);
      // the header is at most 257 + 255 bytes: it is complete before the buffer grows past one chunk more
      _head.add(chunk);
      final h = _head.toBytes();
      final a = (h[0] ^ 0xEC) + 2;
      if (h.length < a) return Uint8List(0);
      final b = h[a - 1] ^ 0xEA;
      if (h.length < a + b) return Uint8List(0);
      final kb = latin1Bytes(key);
      for (var i = 0; i < b; i++) {
        final j = (kb[i % kb.length] * i) & 7;
        _v[j] = (_v[j] ^ _v[i & 7] ^ h[a + i]) & 0xFF;
      }
      _func4(_k, _v);
      _ready = true;
      _head.clear();
      data = Uint8List.sublistView(h, a + b);
    }
    final out = Uint8List(data.length);
    for (var i = 0; i < out.length; i++) {
      out[i] = _func7(_k, data[i]);
    }
    return out;
  }
}

/// The decrypted list of a whole answer [data] to a request with [validate] (8 characters) for the game [key];
/// null when the header does not fit.
Uint8List? enctypexDecode(String key, List<int> validate, Uint8List data) {
  final x = EnctypeX(key, validate);
  final out = x.add(data);
  return x.ready ? out : null;
}

/// The servers of a decrypted list: your address and the usual port, the field and value tables, then per server a flag
/// byte, IPv4, (port when flag 0x10), the extra bytes the flags name and (flag 0x40) the field values; ends at flag 0 with
/// FF FF FF FF. Public IPv4 only.
/// Null when the master answered with an error (port FF FF).
List<Endpoint>? parseGs2List(Uint8List d) {
  if (d.length < 6) return const [];
  if (d[4] == 0xFF && d[5] == 0xFF) return null;
  final common = (d[4] << 8) | d[5];
  final out = <Endpoint>[];
  var p = 6;
  int skipStr() {
    while (p < d.length && d[p] != 0) {
      p++;
    }
    return ++p;
  }

  final parTypes = <int>[];
  if (p < d.length) {
    final pars = d[p++];
    for (var i = 0; i < pars && p < d.length; i++) {
      parTypes.add(d[p++]);
      skipStr();
    }
  }
  if (p < d.length) {
    final vals = d[p++];
    for (var i = 0; i < vals && p < d.length; i++) {
      skipStr();
    }
  }
  while (p < d.length && out.length < gs2MaxServers) {
    final t = d[p++];
    if (t == 0 && p + 4 <= d.length && d[p] == 0xFF && d[p + 1] == 0xFF && d[p + 2] == 0xFF && d[p + 3] == 0xFF) break;
    var len = 5;
    if (t & 0x02 != 0) len = 9;
    if (t & 0x08 != 0) len += 4;
    if (t & 0x10 != 0) len += 2;
    if (t & 0x20 != 0) len += 2;
    if (p + len - 1 > d.length || p + 4 > d.length) break;
    final ip = '${d[p]}.${d[p + 1]}.${d[p + 2]}.${d[p + 3]}';
    final port = t & 0x10 != 0 && len >= 6 ? (d[p + 4] << 8) | d[p + 5] : common;
    if (v4Bytes(ip) != null && publicV4(ip) && port > 0) out.add(Endpoint(ip, port));
    p += len - 1;
    // flag 0x40: a value per field (string fields: FF and an inline string, else an index; number fields: one byte)
    if (t & 0x40 != 0) {
      for (var i = 0; i < parTypes.length && p < d.length; i++) {
        final v = d[p++];
        if (parTypes[i] == 0 && v == 0xFF) skipStr();
      }
    }
    // flag 0x80: inline full rules (key\0val\0... ending with empty key)
    if (t & 0x80 != 0) {
      while (p < d.length) {
        if (d[p] == 0) {
          p++;
          break;
        }
        skipStr();
        if (p < d.length) skipStr();
      }
    }
  }
  return out;
}

/// The SB2 list request: length, version 1, encoding 3, game version 0, the game twice, the 8 validate characters,
/// an empty filter and field list, no options.
Uint8List gs2Request(String game, List<int> validate) {
  final b = <int>[0, 0, 0, 1, 3, 0, 0, 0, 0, ...latin1Bytes(game), 0, ...latin1Bytes(game), 0, ...validate, 0, 0, 0, 0, 0, 0];
  b[1] = b.length;
  return Uint8List.fromList(b);
}

/// 8 printable characters for one request.
List<int> gs2Validate(Random r) => [for (var i = 0; i < 8; i++) 0x21 + r.nextInt(0x7F - 0x21)];

/// The list of [game] from the SB2 master [host]:[port]: 2 MB, 15 s; answered: the master sent a list that decoded.
/// [validate]: the 8 characters to send (tests), else random ones.
Future<({List<Endpoint> servers, bool answered})> gamespy2Query(QueryEnv env, String host, int port, String game, String key,
    {List<int>? validate}) async {
  const none = (servers: <Endpoint>[], answered: false);
  if (!RegExp(r'^[A-Za-z0-9]{1,32}$').hasMatch(game) || !RegExp(r'^[A-Za-z0-9]{6}$').hasMatch(key)) return none;
  final v = validate ?? gs2Validate(Random());
  if (v.length != 8) return none;
  final ip = await env.masters.open(env.net, host, port);
  if (ip == null) return none;
  final t = await env.net.tcp(ip, port, gs2Ms);
  if (t == null) return none;
  final until = env.clock.nowMs() + gs2Ms;
  final x = EnctypeX(key, v);
  final dec = BytesBuilder(copy: false);
  var got = 0;
  var tail = <int>[];
  var ended = false;
  try {
    await t.write(gs2Request(game, v));
    while (got < gs2MaxBytes) {
      final left = until - env.clock.nowMs();
      if (left <= 0) break;
      final n = await t.read(65536, left);
      if (n == null || n.isEmpty) break;
      got += n.length;
      // each chunk decrypted once (a dripped answer costs no more than a whole one)
      final d = x.add(n);
      dec.add(d);
      tail = [...tail, ...(d.length > 5 ? d.sublist(d.length - 5) : d)];
      if (tail.length > 5) tail = tail.sublist(tail.length - 5);
      if (_ended(tail)) {
        ended = true;
        break;
      }
    }
  } finally {
    t.close();
  }
  if (!x.ready) return none;
  final l = parseGs2List(dec.takeBytes());
  // answered: a list that ends with its end mark (rule 73a, S-35: junk decodes to bytes too, and they read as a list)
  return (servers: l ?? <Endpoint>[], answered: l != null && ended);
}

bool _ended(List<int> d) {
  final n = d.length;
  return n >= 5 && d[n - 5] == 0 && d[n - 4] == 0xFF && d[n - 3] == 0xFF && d[n - 2] == 0xFF && d[n - 1] == 0xFF;
}
