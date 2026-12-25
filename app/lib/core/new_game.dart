import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/pure.dart' as plat;

/// GD3: the game into games_user.yml of [dataDir] (01 rule 45); null = done, else the reason shown.
String? addUserGame(plat.Fs fs, String dataDir, GameDef g) {
  final path = plat.joinPath(dataDir, 'games_user.yml');
  try {
    final size = fs.size(path) ?? 0;
    if (size > 4 * 1024 * 1024) {
      return 'games_user.yml is larger than 4 MB.';
    }
    final b = size == 0 ? null : fs.read(path, max: 4 * 1024 * 1024);
    if (size > 0 && b == null) {
      return 'games_user.yml could not be read.'; // never replaced by the new game alone
    }
    final old = b == null ? '' : utf8.decode(b, allowMalformed: true);
    final r = upsertGameText(old, g);
    if (r.error != null) {
      return r.error;
    }
    // temporary file, then a move: a full disk or a crash never leaves half a file (16 X54)
    fs.writeAtomic(path, utf8.encode(r.text!));
    return null;
  } on Object catch (e) {
    logFailure('games_user.yml write', e);
    return 'games_user.yml could not be written: ${plainFailure(e)}';
  }
}

/// The protocols a new game may use (08 GD3, 01 rule 45): label, family, what its master servers use.
const List<(String, String, String)> newGameFamilies = <(String, String, String)>[
  ('GoldSrc / Source (A2S, details)', 'goldsrc', 'UDP'),
  ('Quake 3 family (getstatus)', 'q3', 'UDP (dpmaster)'),
  ('Quake 2 (status)', 'q2', 'UDP'),
  ('QuakeWorld (status)', 'qw', 'UDP'),
  ('Doom 3 / id Tech 4 (getInfo)', 'd3', 'UDP'),
  // 08 GD3a
  (r'GameSpy v1 (\info\)', 'gs1', 'TCP 28900'),
  ('GameSpy v3 / QR2', 'gs3', 'TCP 28900'),
  ('Other game (own query template)', 'tpl', 'an HTTP JSON list (optional)'),
];

/// The master server types of a family.
List<String> masterTypes(String family) => switch (family) {
  'goldsrc' => const ['WON master servers (old Half-Life)', 'Steam master server by AppID', 'Steam master server by game folder'],
  'q3' => const ['dpmaster (host/port/protocol)'],
  'gs1' || 'gs3' => const ['GameSpy master servers (host)'],
  'tpl' => const [],
  _ => const ['Master server (host/port)'],
};

/// The dim note under Master servers.
String mastersNote(String family) => switch (family) {
  'goldsrc' => 'Hosts, comma separated (empty = default WON master servers).',
  'q3' => 'Entries: host/port/protocol, e.g. master.example.org/27950/68',
  _ => 'Entries: host/port, e.g. master.example.org/27900',
};

/// The label of the field under the masters: the game folder or the Steam AppID.
String extraLabel(String family, int type) => family == 'gs1' || family == 'gs3'
    ? 'GameSpy game name:'
    : family != 'goldsrc'
    ? ''
    : type == 1
    ? 'Steam AppID:'
    : type == 2
    ? 'Game folder:'
    : 'Game folder (optional):';

/// A readable key of the name (letters and digits, at most 12), not used by another game.
String newGameKey(String name, bool Function(String key) taken) {
  var k = name.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
  if (k.isEmpty) {
    k = 'game';
  }
  if (k.length > 12) {
    k = k.substring(0, 12);
  }
  var key = k;
  for (var i = 2; taken(key) && i < 1000; i++) {
    final s = '$i';
    key = '${k.length + s.length > 16 ? k.substring(0, 16 - s.length) : k}$s';
  }
  return key;
}

/// The game of the New game dialog (GD3), checked: (game, null) or (null, reason).
(GameDef?, String?) newGameDef(
  Catalog catalog, {
  required String name,
  required int family,
  required int masterType,
  required String masters,
  required String extra,
  required String ports,
  required String join,
  String extra2 = '',
  QueryTemplateDef? template,
}) {
  final n = name.trim();
  if (n.length < 2 || n.length > 60 || n.codeUnits.any((c) => c < 0x20)) {
    return (null, 'Please enter a name.');
  }
  if (catalog.byName(n) != null) {
    return (null, 'A game with this name already exists.');
  }
  final f = newGameFamilies[family.clamp(0, newGameFamilies.length - 1)].$2;
  final pl = [for (final x in ports.split(RegExp('[, ]+')).where((x) => x.isNotEmpty)) int.tryParse(x) ?? -1];
  if (pl.isEmpty || pl.length > 4 || pl.any((p) => p < 1 || p > 65535)) {
    return (null, 'Ports: up to 4 numbers between 1 and 65535.');
  }
  final ja = join.split(' ').where((x) => x.isNotEmpty).toList();
  if (ja.isEmpty || ja.length > 12 || ja.any((a) => a.length > 60 || a.codeUnits.any((c) => c < 0x20)) || !ja.any((a) => a.contains('<ADDRPORT>') || a.contains('<IP>'))) {
    return (null, 'Join arguments must contain <ADDRPORT> (or <IP>).');
  }
  final (src, folder, why) = newGameSource(f, n, masterType: masterType, masters: masters, extra: extra, extra2: extra2, template: template);
  if (why != null) {
    return (null, why);
  }
  // 01 rule 31: never an old key (it would be read as the game it names today)
  final key = newGameKey(n, (k) => catalog.byKey(k) != null || !GameKeys.validNew(k));
  return (
    GameDef(key: key, name: n, family: f, lanPorts: pl, joinArgs: ja, onlineSource: src, folders: folder.isEmpty ? null : [folder], query: f == 'tpl' ? template : null),
    null,
  );
}

/// 08 GD3a: the example written into a new template file.
const String queryTemplateExample = r'''# Query template. One 'key = value' per line.
transport = udp          # udp | tcp | http
request = \xFF\xFF\xFF\xFFgetstatus\n   # bytes sent (http: path like /status)
port-offset = 0          # query port = game port + offset
header = \xFF\xFF\xFF\xFFstatusResponse\n   # answer must start with this (optional)
format = kv              # kv (key/value list) | json
delimiter = \            # for kv: \  nul  newline  ;  ,  |
name = sv_hostname
map = mapname
players = clients
max = sv_maxclients
password = g_needpass
mode = gametype
version = version
master-url =             # optional: http(s) address that returns a JSON list of ip:port
master-path =            # optional: dotted path of the list inside the JSON, e.g. data.servers
''';

/// The template file of the data folder ([dataDir]/templates/query-template.txt).
String queryTemplateFile(String dataDir) => plat.joinPath(plat.joinPath(dataDir, 'templates'), 'query-template.txt');

/// Open template file: the example once (a file there is kept); the folder to open.
String writeQueryTemplateOnce(plat.Fs fs, String dataDir) {
  final dir = plat.joinPath(dataDir, 'templates');
  fs.mkdirs(dir);
  final f = queryTemplateFile(dataDir);
  if (fs.size(f) == null) {
    fs.write(f, utf8.encode(queryTemplateExample));
  }
  return dir;
}

/// The template of the file (at most 20,000 bytes): (template, null) or (null, the reason).
(QueryTemplateDef?, String?) readQueryTemplate(plat.Fs fs, String dataDir) {
  final f = queryTemplateFile(dataDir);
  final size = fs.size(f);
  if (size == null) {
    return (null, "Press 'Open template file' first.");
  }
  if (size > 20000) {
    return (null, 'Template file too large.');
  }
  final b = fs.read(f, max: 20000);
  if (b == null) {
    return (null, 'The template file could not be read.');
  }
  return tplFromText(utf8.decode(b, allowMalformed: true));
}

/// "ip:port" of the Test field; null when it is not one (an IPv4 address and the game port).
(String, int)? parseTestAddress(String text) {
  final a = text.trim();
  final c = a.lastIndexOf(':');
  if (c <= 0 || !RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(a.substring(0, c))) {
    return null;
  }
  final p = int.tryParse(a.substring(c + 1)) ?? 0;
  return p < 1 || p > 65535 ? null : (a.substring(0, c), p);
}

/// The result lines of Test: [answer] of [addr] in [ms], null when none came.
List<String> templateTestLines(QueryTemplateDef t, List<int>? answer, int ms, String addr) {
  if (answer == null) {
    return const ['[NONE] no answer (check transport, request and port-offset).'];
  }
  final a = parseTestAddress(addr);
  final b = Uint8List.fromList(answer);
  final hex = [for (final x in b.take(12)) x.toRadixString(16).padLeft(2, '0').toUpperCase()].join();
  final def = GameDef(key: 'test', name: 'Test', family: 'tpl', query: t);
  final f = a == null ? null : tplParse(def, b, Endpoint(a.$1, a.$2 + t.portOffset), ms);
  return <String>[
    'Answer: ${b.length} bytes in $ms ms. First bytes: $hex',
    f == null
        ? '[NO MATCH] the answer does not fit the template (header/format/fields).'
        : '[OK] name: ${f.name} | map: ${f.map} | players: ${f.players}/${f.max} | password: ${f.password}${f.mode.isNotEmpty ? ' | mode: ${f.mode}' : ''}',
  ];
}

/// GD3, 08 G55: the master source of a new game of [family] (and its game folder): (source, folder, null) or the reason.
(String, String, String?) newGameSource(
  String f,
  String n, {
  required int masterType,
  required String masters,
  required String extra,
  String extra2 = '',
  QueryTemplateDef? template,
}) {
  final entries = [for (final e in masters.split(RegExp(r'[,\s]+'))) if (e.isNotEmpty && RegExp(r'^[A-Za-z0-9.\-]{1,80}(/\d{1,5}){0,2}$').hasMatch(e)) e].take(8).toList();
  final dir = RegExp(r'^[A-Za-z0-9_\-]{1,40}$');
  var folder = '';
  String src;
  final v = extra.trim();
  if (f == 'goldsrc') {
    if (masterType == 1) {
      if (!RegExp(r'^\d{1,8}$').hasMatch(v)) {
        return ('', '', 'Steam AppID: digits only.');
      }
      src = 'valve:appid=$v';
    } else if (masterType == 2) {
      if (!dir.hasMatch(v)) {
        return ('', '', 'Game folder: letters, digits, _ and - only.');
      }
      folder = v;
      src = 'valve:gamedir=$v';
    } else {
      if (v.isNotEmpty && !dir.hasMatch(v)) {
        return ('', '', 'Game folder: letters, digits, _ and - only.');
      }
      folder = v;
      src = 'won2';
    }
  } else if (f == 'gs1' || f == 'gs3') {
    // 08 GD3a: game name and key of the GameSpy list; the shared GameSpy masters are asked
    if (!RegExp(r'^[a-z0-9]{1,24}$').hasMatch(v)) {
      return ('', '', 'GameSpy game name: lower case letters and digits, at most 24.');
    }
    if (!RegExp(r'^[A-Za-z0-9]{6}$').hasMatch(extra2.trim())) {
      return ('', '', 'The GameSpy game key has 6 letters or digits.');
    }
    src = 'gs1:$v:${extra2.trim()}';
  } else if (f == 'tpl') {
    if (template == null) {
      return ('', '', "Press 'Open template file' first.");
    }
    final why = tplValidate(template);
    if (why != null) {
      return ('', '', why);
    }
    src = template.masterUrl.isNotEmpty ? 'tpl:' : '';
  } else {
    final probe = GameDef(key: 'x', name: n, family: f);
    src = effectiveSource(probe, entries);
    if (src.isEmpty) {
      return ('', '', f == 'q3' ? 'Enter at least one master server as host/port/protocol.' : 'Enter at least one master server as host/port.');
    }
  }
  return (src, folder, null);
}
