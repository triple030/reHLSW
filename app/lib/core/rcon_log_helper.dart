import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:rehlsw_core/io.dart' show FirewallDiagnosis;
import 'package:rehlsw_core/rehlsw_core.dart';

final RegExp _winReservedNameRx = RegExp(
  r'^(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)',
  caseSensitive: false,
);

/// Safe folder name derived from a server address (`host_port`).
String rconSafeServerFolder(String serverKey) {
  final sb = StringBuffer();
  for (final c in serverKey.codeUnits) {
    if (sb.length >= 64) {
      break;
    }
    if ((c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 45 || c == 46 || c == 95) {
      sb.writeCharCode(c);
    } else {
      sb.write('_');
    }
  }
  var s = sb.toString();
  while (s.startsWith('.')) {
    s = s.substring(1);
  }
  while (s.endsWith('.')) {
    s = s.substring(0, s.length - 1);
  }
  if (s.isEmpty || s == '.' || s == '..') {
    return 'server';
  }
  if (_winReservedNameRx.hasMatch(s)) {
    s = 'srv_$s';
    if (s.length > 64) {
      s = s.substring(0, 64);
      while (s.endsWith('.')) {
        s = s.substring(0, s.length - 1);
      }
    }
  }
  return s.isEmpty ? 'server' : s;
}

/// Formats `YYYY-MM-DD` for daily log archiving.
String rconDateStamp(DateTime dt) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${dt.year.toString().padLeft(4, '0')}-${two(dt.month)}-${two(dt.day)}';
}

/// Parent directory of a path (works on Windows and POSIX).
String rconParentDir(String path) {
  final i = path.lastIndexOf(RegExp(r'[/\\]'));
  return i <= 0 ? '' : path.substring(0, i);
}

final RegExp _secretCvarNameRx = RegExp(
  r'(?:password|passwd|secret|token|apikey|api_key|sv_setsteamaccount|sv_rcon_)',
  caseSensitive: false,
);

final RegExp _secretAnyCmdRx = RegExp(
  r'(?:^|[\s;/"=.])(?:\w*password\w*|passwd|secret|token|apikey|api_key|sv_setsteamaccount|sv_rcon_\w*|logaddress_(?:add|del)_http)(?:$|[\s;/"=:.])',
  caseSensitive: false,
);

final RegExp _rconPrefixCmdRx = RegExp(r'(?:^|;\s*)rcon\s+\S+', caseSensitive: false);

final RegExp _hlLogRconQuotedRx = RegExp(r'(Rcon:\s*"rcon\s+\d+\s+)"[^"]*"', caseSensitive: false);
final RegExp _hlLogRconBareRx = RegExp(r'(Rcon:\s*"rcon\s+\d+\s+)(?!")(\S+)', caseSensitive: false);
final RegExp _inlineRconChalQuotedRx = RegExp(r'(\brcon\s+\d+\s+)"[^"]*"', caseSensitive: false);
final RegExp _inlineRconSimpleRx = RegExp(
  r'(^|;\s*)(rcon\s+)(?!port:|protocol\b|is\b|not\b|does\b|for\b|on\b|to\b|the\b)(?:"[^"]*"|\S+)(\s+\S+)',
);
final RegExp _quotedCvarIsRx = RegExp(
  r'("[A-Za-z0-9_.\-]*(?:password|passwd|secret|token|apikey|api_key|sv_setsteamaccount)[A-Za-z0-9_.\-]*"\s*(?:is\s*:|=)\s*)"[^"]*"',
  caseSensitive: false,
);
final RegExp _secretAssignRx = RegExp(
  r'(^|;\s*)((?:(?:set|seta|sets)\s+)?(?:[A-Za-z0-9_.\-]*(?:password|passwd|secret|token|apikey|api_key)[A-Za-z0-9_.\-]*|sv_setsteamaccount)(?:\s*=\s*|\s+))(?:"([^"]*)"|([^\s;.]+))',
  caseSensitive: false,
);
final RegExp _httpLogUrlTokenRx = RegExp(
  r'(https?://[^/\s"]+/log/)[^/\s"]+(/[^"\s/?#]*)',
  caseSensitive: false,
);
final RegExp _httpLogUrlTokenExtractRx = RegExp(
  r'https?://[^/\s"]+/log/([^/\s"]+)(?:/[^"\s/?#]*)?',
  caseSensitive: false,
);

/// Extracts the bearer token segment from an HTTP live-log URL, or null.
String? extractHttpLogToken(String url) {
  final token = _httpLogUrlTokenExtractRx.firstMatch(url)?.group(1);
  if (token == null || token.isEmpty || token == '****') {
    return null;
  }
  return token;
}

/// Returns true when [name] is a sensitive CVAR whose value must never be echoed in plaintext.
bool isSecretCvarName(String name) => _secretCvarNameRx.hasMatch(name.trim());

/// Returns true when [cmd] contains or sets a password, secret CVAR, HTTP log token, or the active RCON password.
bool isSecretCommandLine(String cmd, {String password = '', String connPassword = ''}) {
  final t = cmd.trim();
  if (t.isEmpty) {
    return false;
  }
  if (password.isNotEmpty && t.contains(password)) {
    return true;
  }
  if (connPassword.isNotEmpty && t.contains(connPassword)) {
    return true;
  }
  if (isSecretRconCommand(t) || _secretAnyCmdRx.hasMatch(t) || _rconPrefixCmdRx.hasMatch(t)) {
    return true;
  }
  return false;
}

/// Redacts active RCON passwords, HLDS/SRCDS live-log RCON echoes, secret CVAR values, and CS2 HTTP log tokens.
String redactRconSecrets(String line, {String password = '', String connPassword = ''}) {
  var s = line;
  if (password.isNotEmpty) {
    s = s.replaceAll(password, '****');
  }
  if (connPassword.isNotEmpty && connPassword != password) {
    s = s.replaceAll(connPassword, '****');
  }
  s = s.replaceAllMapped(_hlLogRconQuotedRx, (m) => '${m.group(1)}"****"');
  s = s.replaceAllMapped(_hlLogRconBareRx, (m) => '${m.group(1)}****');
  s = s.replaceAllMapped(_inlineRconChalQuotedRx, (m) => '${m.group(1)}"****"');
  s = s.replaceAllMapped(_inlineRconSimpleRx, (m) => '${m.group(1)}${m.group(2)}****${m.group(3)}');
  s = s.replaceAllMapped(_quotedCvarIsRx, (m) => '${m.group(1)}"****"');
  s = s.replaceAllMapped(_secretAssignRx, (m) => '${m.group(1)}${m.group(2)}${m.group(3) != null ? '"****"' : '****'}');
  s = s.replaceAllMapped(_httpLogUrlTokenRx, (m) => '${m.group(1)}****${m.group(2)}');
  return s;
}

/// Appends raw live-log and chat lines to `<dataDir>/logs/<safeServer>/<YYYY-MM-DD>.log` and `.chat.log`.
class RconDiskArchiver {
  RconDiskArchiver({this.dataDir = '', this.fs, DateTime Function()? now}) : _now = now ?? DateTime.now;

  final String dataDir;
  final LibFs? fs;
  final DateTime Function() _now;
  final Map<String, List<String>> _pending = <String, List<String>>{};
  Timer? _flushTimer;
  Future<void> _chain = Future<void>.value();

  bool get available => dataDir.isNotEmpty;

  String logPath(String serverKey, {bool chat = false}) {
    final safe = rconSafeServerFolder(serverKey);
    final stamp = rconDateStamp(_now());
    final ext = chat ? '.chat.log' : '.log';
    return pjoin(pjoin(pjoin(dataDir, 'logs'), safe), '$stamp$ext');
  }

  void appendLog(String serverKey, String line) => _append(logPath(serverKey), line);

  void appendChat(String serverKey, RconChatMessage msg) => _append(logPath(serverKey, chat: true), msg.format());

  void _append(String path, String line) {
    if (dataDir.isEmpty || line.isEmpty) {
      return;
    }
    final clean = TextSafe.clean(line, 4096);
    if (clean.isEmpty) {
      return;
    }
    final libFs = fs;
    if (libFs != null && libFs.runtimeType.toString() != 'IoLibFs') {
      try {
        final dir = rconParentDir(path);
        if (dir.isNotEmpty) {
          libFs.mkdirs(dir);
        }
        final existing = libFs.read(path, max: 16 * 1024 * 1024);
        final prev = existing == null ? '' : utf8.decode(existing, allowMalformed: true);
        libFs.writeAtomic(path, utf8.encode('$prev$clean\n'));
      } on Object {
        // archiving failure never stops RCON
      }
      return;
    }
    (_pending[path] ??= <String>[]).add(clean);
    _flushTimer ??= Timer(const Duration(milliseconds: 250), () {
      _flushTimer = null;
      unawaited(flush());
    });
  }

  /// Flushes any buffered lines asynchronously to disk.
  Future<void> flush() {
    _flushTimer?.cancel();
    _flushTimer = null;
    if (_pending.isEmpty) {
      return _chain;
    }
    final batch = <String, String>{
      for (final e in _pending.entries) e.key: '${e.value.join('\n')}\n',
    };
    _pending.clear();
    _chain = _chain.then((_) async {
      for (final e in batch.entries) {
        try {
          final f = File(e.key);
          if (FileSystemEntity.isLinkSync(f.path) ||
              FileSystemEntity.isLinkSync(f.parent.path) ||
              FileSystemEntity.isLinkSync(f.parent.parent.path)) {
            continue;
          }
          await f.parent.create(recursive: true);
          if (FileSystemEntity.isLinkSync(f.path) || FileSystemEntity.isLinkSync(f.parent.path)) {
            continue;
          }
          await f.writeAsString(e.value, mode: FileMode.append);
        } on Object {
          // archiving failure never stops RCON
        }
      }
    });
    return _chain;
  }
}

/// Persists secret-filtered RCON command history in `<dataDir>/rcon-history.json`.
class RconHistoryStore {
  RconHistoryStore({this.dataDir = '', this.fs, int maxEntries = rconMaxPersistentHistory})
    : history = RconCommandHistory(maxEntries: maxEntries);

  final String dataDir;
  final LibFs? fs;
  RconCommandHistory history;

  String get _path => dataDir.isEmpty ? '' : pjoin(dataDir, 'rcon-history.json');

  void load() {
    final p = _path;
    if (p.isEmpty) {
      return;
    }
    try {
      final raw = _readText(p);
      if (raw != null && raw.trim().isNotEmpty) {
        history = RconCommandHistory.fromJsonString(raw, maxEntries: history.maxEntries);
      }
    } on Object {
      // keep empty history on broken file
    }
  }

  bool record(String command) {
    if (isSecretCommandLine(command)) {
      return false;
    }
    final stored = history.record(command);
    if (stored) {
      save();
    }
    return stored;
  }

  void save() {
    final p = _path;
    if (p.isEmpty) {
      return;
    }
    final payload = utf8.encode(history.toJsonString());
    final libFs = fs;
    if (libFs != null) {
      try {
        libFs.mkdirs(dataDir);
        libFs.writeAtomic(p, payload);
      } on Object {
        // non-fatal
      }
      return;
    }
    try {
      final f = File(p);
      f.parent.createSync(recursive: true);
      f.writeAsBytesSync(payload, flush: true);
    } on Object {
      // non-fatal
    }
  }

  String? _readText(String p) {
    final libFs = fs;
    if (libFs != null) {
      final b = libFs.read(p, max: 256 * 1024);
      return b == null ? null : utf8.decode(b, allowMalformed: true);
    }
    final f = File(p);
    if (!f.existsSync()) {
      return null;
    }
    return f.readAsStringSync();
  }
}

/// Formats the 15-second no-log firewall/NAT diagnostic notice for the Log tab.
List<String> formatNoLogDiagnosis({
  required FirewallDiagnosis diagnosis,
  required String listeningWhere,
  required bool isHttp,
  required RconLogAddressMode mode,
}) {
  final proto = diagnosis.protocol.toUpperCase();
  final port = diagnosis.port;
  final lines = <String>[
    '[Diagnosis] No live log lines received after 15 seconds (${isHttp ? 'HTTP' : 'UDP'} on $listeningWhere).',
    '[Diagnosis] Firewall ($proto port $port, ${diagnosis.backend}): ${diagnosis.summary}',
    if (mode == RconLogAddressMode.internet)
      '[Diagnosis] Router/NAT: forward inbound $proto port $port to this machine or enable UPnP port forwarding.'
    else
      '[Diagnosis] LAN/NAT: if the server is outside your LAN, switch to Internet mode with your public IP and forward $proto port $port.',
  ];
  if (diagnosis.allowCommand.isNotEmpty) {
    lines.add('[Diagnosis] Allow command: ${diagnosis.allowCommand}');
  }
  if (diagnosis.alternativeCommand.isNotEmpty) {
    lines.add('[Diagnosis] Alternative: ${diagnosis.alternativeCommand}');
  }
  return lines;
}

final RegExp _mapStartRx = RegExp(r'(?:Started|Loading) map "([^"]+)"');

/// Extracts the map name from a live-log map-start line, or null if not a map change line.
String? parseLogStartedMap(String line) => _mapStartRx.firstMatch(line)?.group(1);

/// Valid CVAR identifier characters (letters, digits, underscore, dot, hyphen, no spaces or semicolons).
final RegExp rconValidCvarName = RegExp(r'^[A-Za-z_][A-Za-z0-9_.\-]{0,63}$');
