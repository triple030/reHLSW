/// Small families as one table row each (02-queries native): requests, how to tell each answer, the reader.
library;

import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/text.dart';
import 'ase.dart';
import 'family.dart';
import 'list_filter.dart';
import 'moh.dart';
import 'nwn.dart';
import 'odamex.dart';
import 'record.dart';
import 'savage.dart';
import 'transport.dart';
import 'tribes.dart';
import 'tribes2.dart';

class NativeAnswer {
  NativeAnswer(this.info, this.players, this.rules);
  final ServerRecord? info;
  final List<PlayerInfo> players;
  final List<(String, String)> rules;
}

typedef NativeBuild = NativeAnswer? Function(GameDef d, List<Uint8List?> r, Endpoint from, int ping);

class NativeFam {
  const NativeFam(this.family, this.portOffset, this.requests, this.isAnswer, this.build, {this.listAll = false});
  final String family;
  final int portOffset;
  final List<Uint8List> requests;
  final bool Function(int i, Uint8List b) isAnswer;
  final NativeBuild build;

  /// The list probe asks every request (02 rule 57a): the first answer has no players or map.
  final bool listAll;
}

/// A record of a native answer: texts cleaned and cut.
ServerRecord nativeRecord(GameDef d, String name, int pl, int mx, String map, int ping, Endpoint from, bool pw,
        String mode, String ver, [Map<String, String>? raw]) =>
    ServerRecord(
      name: TextSafe.clean(name, 120),
      game: d.name,
      players: pl,
      max: mx,
      map: TextSafe.clean(map, 64),
      pingMs: ping,
      host: from.host,
      port: from.port,
      password: pw,
      mode: TextSafe.clean(mode, 64),
      queryPort: from.port,
      version: TextSafe.clean(ver, 40),
      raw: raw,
    );

NativeAnswer? _safe(NativeBuild b, GameDef d, List<Uint8List?> r, Endpoint from, int ping) {
  try {
    return b(d, r, from, ping);
  } on PacketError {
    return null;
  }
}

final Map<String, NativeFam> nativeFamilies = {
  'odamex': NativeFam('odamex', 0, [odamexRequest],
      (_, b) => startsWithBytes(b, const [0xD4, 0xD6, 0x54, 0x00]) && b.length > 12, buildOdamex),
  'ase': NativeFam('ase', 123, [aseRequest], (_, b) => startsWithBytes(b, const [0x45, 0x59, 0x45, 0x31]), buildAse),
  'tribes': NativeFam(
      'tribes', 0, [tribesRequest], (_, b) => startsWithBytes(b, const [0x63, 0x00, 0x00, 0x62]), buildTribes),
  'tribes2': NativeFam('tribes2', 0, tribes2Requests,
      (i, b) => startsWithBytes(b, [i == 0 ? 0x10 : 0x14, 0x02, 0x01, 0x02, 0x03, 0x04]), buildTribes2, listAll: true),
  'nwn': NativeFam('nwn', 0, nwnRequests,
      (i, b) => startsWithBytes(b, [0x42, 0x4E, i == 0 ? 0x58 : (i == 1 ? 0x45 : 0x44), 0x52]), buildNwn),
  'moh': NativeFam('moh', 0, [mohRequest], isMohAnswer, buildMoh),
  'savage': NativeFam('savage', 0, [savageRequest], isSavageAnswer, buildSavage),
};

/// Which native family a first answer belongs to (null = none).
NativeFam? recognizeNative(Uint8List b) {
  for (final f in nativeFamilies.values) {
    if (f.isAnswer(0, b)) return f;
  }
  return null;
}

/// One answer packet of the first request as a record (list probe).
ServerRecord? nativeParse(NativeFam f, GameDef d, Uint8List r, Endpoint from, int ping) {
  if (!f.isAnswer(0, r)) return null;
  return _safe(f.build, d, [r, null], from, ping)?.info;
}

/// Builds an answer from packets (one per request, null when missing); packet errors give null.
NativeAnswer? nativeBuild(NativeFam f, GameDef d, List<Uint8List?> r, Endpoint from, int ping) =>
    _safe(f.build, d, r, from, ping);

/// The full query of a known server: the requests one after the other, 0.7 s each, 120 ms apart; no first answer = null.
Future<NativeAnswer?> nativeQuery(QueryEnv env, NativeFam f, GameDef d, Endpoint ep,
    {Uint8List? first, int firstMs = 0}) async {
  final udp = await env.net.udp(ep.host, ep.port);
  if (udp == null) return null;
  try {
    final got = List<Uint8List?>.filled(f.requests.length, null);
    var ping = firstMs;
    final sw = Watch(env.clock);
    for (var i = 0; i < f.requests.length; i++) {
      if (i == 0 && first != null) {
        got[0] = first;
        continue;
      }
      sw.restart();
      await udp.send(f.requests[i]);
      final until = env.clock.nowMs() + 700;
      var reads = 0;
      while (reads++ < 12) {
        final left = until - env.clock.nowMs();
        if (left <= 0) break;
        final r = await udp.receive(left);
        if (r == null) break;
        if (f.isAnswer(i, r)) {
          got[i] = r;
          if (i == 0 && ping == 0) ping = sw.ms < 1 ? 1 : sw.ms;
          break;
        }
      }
      if (got[i] == null && i == 0) return null;
      await env.clock.delay(120);
    }
    return _safe(f.build, d, got, ep, ping);
  } finally {
    udp.close();
  }
}

class NativeFamily extends QueryFamily {
  NativeFamily(this.row);
  final NativeFam row;
  @override
  String get name => row.family;
  @override
  bool get usesUdp => false;
  @override
  List<Uint8List> probes(GameDef d) => [row.requests[0]];
  @override
  ServerRecord? parse(GameDef d, Uint8List r, Endpoint from, int pingMs) => nativeParse(row, d, r, from, pingMs);
  @override
  int queryPort(GameDef d, int gamePort) => gamePort + row.portOffset;

  /// Rule 57a: after the first answer a [NativeFam.listAll] family asks the rest, the row gets players and map.
  @override
  Future<ServerRecord?> probe(QueryEnv env, GameDef d, Endpoint ep) async {
    final f = await defaultProbe(this, env, d, ep);
    if (f == null || !row.listAll) return f;
    final all = (await nativeQuery(env, row, d, ep))?.info;
    if (all == null) return f;
    final g = all.copyWith(queryPort: ep.port, pingMs: f.pingMs);
    return listKeeps(env.catalog, d, g) ? g : f;
  }

  @override
  Future<void> live(LiveContext c) async {
    final a = await nativeQuery(c.env, row, c.d, Endpoint(c.ip, c.qport));
    if (a == null) return;
    c.res.info = a.info;
    c.res.players = a.players;
    c.res.rules = a.rules;
  }
}
