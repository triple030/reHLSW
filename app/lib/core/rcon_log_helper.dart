import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:rehlsw_core/io.dart' show FirewallDiagnosis, IoLibFs;
import 'package:rehlsw_core/rehlsw_core.dart';

final RegExp _winReservedNameRx = RegExp(
  r'^(?:CON|PRN|AUX|NUL|CONIN\$|CONOUT\$|COM[0-9]|LPT[0-9])(?:\.|$)',
  caseSensitive: false,
);

String _fnv1a32Hex(String s) {
  var h = 0x811c9dc5;
  for (final b in utf8.encode(s)) {
    h ^= b;
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }
  return h.toRadixString(16).padLeft(8, '0');
}

/// Safe folder name derived from a server address (`host_port`).
/// Preserves readable `host_port` names up to 64 chars and appends a stable digest when truncated so long hostnames with different ports never collide.
String rconSafeServerFolder(String serverKey) {
  final sb = StringBuffer();
  for (final c in serverKey.codeUnits) {
    if ((c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 45 || c == 46 || c == 95) {
      sb.writeCharCode(c);
    } else {
      sb.write('_');
    }
  }
  var s = sb.toString();
  if (s.length > 64) {
    final hash = _fnv1a32Hex(serverKey);
    final portMatch = RegExp(r':(\d{1,5})$').firstMatch(serverKey.trim());
    final portSuffix = portMatch != null ? '_${portMatch.group(1)}' : '';
    final tail = '_$hash$portSuffix';
    final prefixLen = (64 - tail.length).clamp(1, 64);
    s = '${s.substring(0, prefixLen)}$tail';
  }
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

final RegExp _passwordGetterCvarRx = RegExp(
  r'(?:password|passwd|secret|token|apikey|api_key|sv_setsteamaccount)',
  caseSensitive: false,
);

final RegExp _secretAnyCmdRx = RegExp(
  r'(?:^|[\s;/"=.])(?:\w*password\w*|passwd|secret|token|apikey|api_key|sv_setsteamaccount|sv_rcon_\w*|logaddress_(?:add|del)_http|authenticate)(?:$|[\s;/"=:.])',
  caseSensitive: false,
);

final RegExp _rconPrefixCmdRx = RegExp(r'(?:^|;\s*|\\n\s*)rcon\s+\S+', caseSensitive: false);
final RegExp _loginPrefixCmdRx = RegExp(r'(?:^|;\s*|\\n\s*)login(?:\.(?:plainText|hashed))?\s+\S+', caseSensitive: false);

final RegExp _hlLogRconQuotedRx = RegExp(r'(Rcon:\s*"rcon\s+\d+\s+)"[^"]*"', caseSensitive: false);
final RegExp _hlLogRconBareRx = RegExp(r'(Rcon:\s*"rcon\s+\d+\s+)(?!")(\S+)', caseSensitive: false);
final RegExp _inlineRconChalQuotedRx = RegExp(r'(\brcon\s+\d+\s+)"[^"]*"', caseSensitive: false);
final RegExp _inlineRconSimpleRx = RegExp(
  r'(^|;\s*|\\n\s*)(rcon\s+)(?!port:|protocol\b|is\b|not\b|does\b|for\b|on\b|to\b|the\b)(?:"[^"]*"|\S+)(\s+\S+)',
);
final RegExp _quotedCvarIsRx = RegExp(
  r'("[A-Za-z0-9_.\-]*(?:password|passwd|secret|token|apikey|api_key|sv_setsteamaccount)[A-Za-z0-9_.\-]*"\s*(?:is\s*:?|=)\s*)"([^"]*)"',
  caseSensitive: false,
);
final RegExp _secretAssignRx = RegExp(
  r'(^|;\s*|\\n\s*|Rcon:\s*"rcon\s+\d+\s+(?:"[^"]*"|\S+)\s+|command\s+")((?:(?:set|seta|sets|sm_cvar|amx_cvar)\s+)?(?!ChangeAuthPassword\b)"?(?:[A-Za-z0-9_.\-]*(?:password|passwd|secret|token|apikey|api_key)[A-Za-z0-9_.\-]*|sv_setsteamaccount)"?(?:\s*=\s*|\s+))(?!is(?:\s|:))(?:(?:"([^"]*)")|([^\s;"]+))',
  caseSensitive: false,
);
final RegExp _authMultiArgCmdRx = RegExp(
  r'(^|;\s*|\\n\s*|Rcon:\s*"rcon\s+\d+\s+(?:"[^"]*"|\S+)\s+|command\s+")((?:ChangeAuthPassword|Authenticate)\s+(?:"[^"]*"|\S+)\s+)(?:"([^"]*)"|([^\s;"]+))',
  caseSensitive: false,
);
final RegExp _loginCmdRx = RegExp(
  r'(^|;\s*|\\n\s*|Rcon:\s*"rcon\s+\d+\s+(?:"[^"]*"|\S+)\s+|command\s+")((?:login(?:\.(?:plainText|hashed))?)\s+)(?:"([^"]*)"|([^\s;"]+))',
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

final RegExp _secretReplyRejectRx = RegExp(
  r'(?:^fault\s+-?\d+|unknown\s*command|unknown\s*method|bad\s*rcon|write\s*protected|read\s*only|can.?t\s*set|invalid\s*argument|invalid\s*password|commandisreadonly|invalidarguments|unknowncommand|passwordnotset|not\s*authorized|access\s*denied|permission\s*denied)',
  caseSensitive: false,
);

const Set<String> _trivialNonSecrets = <String>{'ok', 'true', 'false', 'none', 'null', '****'};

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

/// True when [value] is safe and meaningful to retain as an ephemeral literal session redaction secret
/// (rejects short <4-char strings, trivial tokens like `OK`/`none`/`true`, and server error replies).
bool isStorableSessionSecret(String value) {
  final s = value.trim();
  if (s.length < 4) {
    return false;
  }
  if (_trivialNonSecrets.contains(s.toLowerCase())) {
    return false;
  }
  if (_secretReplyRejectRx.hasMatch(s)) {
    return false;
  }
  return true;
}

/// Extracts quoted secret values from GoldSrc/Source/Q3 cvar replies (`"sv_password" is "abcd"`, `"rconPassword" is:"abcd"`).
List<String> extractQuotedSecretReplyValues(String reply) {
  final out = <String>[];
  for (final m in _quotedCvarIsRx.allMatches(reply)) {
    final v = (m.group(2) ?? '').trim();
    if (v.isNotEmpty) {
      out.add(v);
    }
  }
  return out;
}

/// Splits console input into individual subcommands matching [RconClient.exec] (`\n` on non-GBX) plus `;` clauses.
List<String> splitRconConsoleClauses(String cmd, {String protocol = ''}) {
  final rawLines = protocol.toUpperCase() == 'GBX' ? <String>[cmd] : cmd.split(r'\n');
  final out = <String>[];
  for (final line in rawLines) {
    final clean = String.fromCharCodes(line.codeUnits.where((c) => c >= 32 || c == 9)).trim();
    if (clean.isEmpty) continue;
    for (final part in clean.split(';')) {
      final p = part.trim();
      if (p.isNotEmpty) out.add(p);
    }
  }
  return out;
}

/// Returns true when [cmd] (or any subcommand in a multi-command batch) queries a password getter or secret cvar
/// (e.g. `GetServerPassword`, `vars.gamePassword`, `sv_password`, `admin.listPlayers all\nvars.gamePassword`).
/// Excludes non-secret numeric `sv_rcon_*` tuning cvars such as `sv_rcon_maxfailures`.
bool isPasswordQueryCommand(String cmd, {String protocol = ''}) {
  for (final clause in splitRconConsoleClauses(cmd, protocol: protocol)) {
    if (clause.contains(' ') || clause.contains('\t') || clause.contains('=')) {
      continue;
    }
    if (_passwordGetterCvarRx.hasMatch(clause)) {
      return true;
    }
  }
  return false;
}

/// Extracts plaintext secret argument values from a console command (including multi-command batches)
/// so subsequent live-log echoes can be scrubbed.
List<String> extractSecretCommandValues(String cmd, {String protocol = ''}) {
  final out = <String>[];
  void collect(RegExp rx, String text) {
    for (final m in rx.allMatches(text)) {
      final v = (m.group(3) ?? m.group(4) ?? '').trim();
      if (v.isNotEmpty && v != '****') {
        out.add(v);
      }
    }
  }

  for (final clause in splitRconConsoleClauses(cmd, protocol: protocol)) {
    collect(_authMultiArgCmdRx, clause);
    collect(_loginCmdRx, clause);
    collect(_secretAssignRx, clause);
  }
  return out;
}

/// Returns true when [cmd] (or any subcommand in a multi-command batch) contains or sets a password,
/// secret CVAR, HTTP log token, or the active RCON password.
bool isSecretCommandLine(String cmd, {String password = '', String connPassword = '', String protocol = ''}) {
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
  if (isSecretRconCommand(t) ||
      _secretAnyCmdRx.hasMatch(t) ||
      _rconPrefixCmdRx.hasMatch(t) ||
      _loginPrefixCmdRx.hasMatch(t)) {
    return true;
  }
  for (final clause in splitRconConsoleClauses(t, protocol: protocol)) {
    if (isSecretRconCommand(clause) ||
        _secretAnyCmdRx.hasMatch(clause) ||
        _rconPrefixCmdRx.hasMatch(clause) ||
        _loginPrefixCmdRx.hasMatch(clause)) {
      return true;
    }
  }
  return false;
}

/// Redacts active RCON passwords, ephemeral session secrets, HLDS/SRCDS live-log RCON echoes, secret CVAR values, and CS2 HTTP log tokens.
/// Applies structural redaction BEFORE literal secret replacement (longest-first) so a short secret like `pass`
/// can never mangle a cvar name such as `sv_password` before its new value is structurally scrubbed.
String redactRconSecrets(
  String line, {
  String password = '',
  String connPassword = '',
  Iterable<String> extraSecrets = const <String>[],
}) {
  var s = line;
  s = s.replaceAllMapped(_hlLogRconQuotedRx, (m) => '${m.group(1)}"****"');
  s = s.replaceAllMapped(_hlLogRconBareRx, (m) => '${m.group(1)}****');
  s = s.replaceAllMapped(_inlineRconChalQuotedRx, (m) => '${m.group(1)}"****"');
  s = s.replaceAllMapped(_inlineRconSimpleRx, (m) => '${m.group(1)}${m.group(2)}****${m.group(3)}');
  s = s.replaceAllMapped(_quotedCvarIsRx, (m) => '${m.group(1)}"****"');
  s = s.replaceAllMapped(_authMultiArgCmdRx, (m) => '${m.group(1)}${m.group(2)}${m.group(3) != null ? '"****"' : '****'}');
  s = s.replaceAllMapped(_loginCmdRx, (m) => '${m.group(1)}${m.group(2)}${m.group(3) != null ? '"****"' : '****'}');
  s = s.replaceAllMapped(_secretAssignRx, (m) => '${m.group(1)}${m.group(2)}${m.group(3) != null ? '"****"' : '****'}');
  s = s.replaceAllMapped(_httpLogUrlTokenRx, (m) => '${m.group(1)}****${m.group(2)}');

  final literals = <String>{
    if (password.isNotEmpty && password != '****') password,
    if (connPassword.isNotEmpty && connPassword != '****') connPassword,
    for (final sec in extraSecrets)
      if (sec.isNotEmpty && sec != '****') sec,
  }.toList()
    ..sort((a, b) => b.length.compareTo(a.length));
  for (final sec in literals) {
    s = s.replaceAll(sec, '****');
  }
  return s;
}

String _normalizePathKey(String raw) {
  var p = File(raw).absolute.path;
  while (p.length > 1 && (p.endsWith('/') || p.endsWith(r'\')) && !(Platform.isWindows && p.length == 3 && p[1] == ':')) {
    p = p.substring(0, p.length - 1);
  }
  return Platform.isWindows ? p.toLowerCase() : p;
}

/// Walks from [targetPath] up to [stopAt] (exclusive, or filesystem root when omitted) and returns true
/// if any checked component is a symlink/junction.
bool rconHasSymlinkAncestor(String targetPath, {String? stopAt}) {
  var cur = File(targetPath).absolute.path;
  final stopKey = (stopAt == null || stopAt.isEmpty) ? null : _normalizePathKey(stopAt);
  while (true) {
    if (stopKey != null && _normalizePathKey(cur) == stopKey) {
      break;
    }
    final type = FileSystemEntity.typeSync(cur, followLinks: false);
    if (type == FileSystemEntityType.link) {
      return true;
    }
    final parent = Directory(cur).parent.path;
    if (parent == cur) {
      break;
    }
    cur = parent;
  }
  return false;
}

bool _isRegularFileOrMissing(String filePath) {
  final type = FileSystemEntity.typeSync(filePath, followLinks: false);
  return type == FileSystemEntityType.notFound || type == FileSystemEntityType.file;
}

bool _fileEndsWithMarker(File f, String marker) {
  try {
    final len = f.lengthSync();
    if (len < marker.length) {
      return false;
    }
    final tailLen = len < 256 ? len : 256;
    final raf = f.openSync();
    try {
      raf.setPositionSync(len - tailLen);
      final bytes = raf.readSync(tailLen);
      return utf8.decode(bytes, allowMalformed: true).trimRight().endsWith(marker);
    } finally {
      raf.closeSync();
    }
  } on FileSystemException {
    return false;
  }
}

/// Appends raw live-log and chat lines to `<dataDir>/logs/<safeServer>/<YYYY-MM-DD>.log` and `.chat.log`
/// with daily per-file caps, global archive quota & retention, bounded pending+in-flight RAM queue, and symlink protection.
class RconDiskArchiver {
  RconDiskArchiver({
    this.dataDir = '',
    this.fs,
    DateTime Function()? now,
    this.maxDailyLogBytes = defaultMaxDailyLogBytes,
    this.maxDailyChatBytes = defaultMaxDailyChatBytes,
    this.maxArchiveBytes = defaultMaxArchiveBytes,
    this.maxArchiveDays = defaultMaxArchiveDays,
    this.maxPendingBytes = defaultMaxPendingBytes,
    void Function(String warning)? onWarning,
  }) : _now = now ?? DateTime.now {
    if (onWarning != null) {
      _warningListeners.add(onWarning);
    }
  }

  static const int defaultMaxDailyLogBytes = 20 * 1024 * 1024;
  static const int defaultMaxDailyChatBytes = 5 * 1024 * 1024;
  static const int defaultMaxArchiveBytes = 250 * 1024 * 1024;
  static const int defaultMaxArchiveDays = 30;
  static const int defaultMaxPendingBytes = 1024 * 1024;
  static const String dailyLimitMarker = '[Daily log limit reached]';
  static const String archiveMarkerFile = '.rehlsw-rcon-logs';

  static final RegExp archiveFilePattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})(\.chat)?\.log$');
  static final Map<String, RconDiskArchiver> _shared = <String, RconDiskArchiver>{};

  /// Returns one shared [RconDiskArchiver] per [dataDir] for real filesystem paths.
  static RconDiskArchiver sharedFor(String dataDir, {LibFs? fs}) {
    if (dataDir.isEmpty || (fs != null && fs is! IoLibFs)) {
      return RconDiskArchiver(dataDir: dataDir, fs: fs);
    }
    final key = _normalizePathKey(dataDir);
    return _shared.putIfAbsent(key, () => RconDiskArchiver(dataDir: dataDir, fs: fs));
  }

  final String dataDir;
  final LibFs? fs;
  final DateTime Function() _now;
  final int maxDailyLogBytes;
  final int maxDailyChatBytes;
  final int maxArchiveBytes;
  final int maxArchiveDays;
  final int maxPendingBytes;

  final Map<String, List<String>> _pending = <String, List<String>>{};
  final Set<String> _cappedPaths = <String>{};
  final Set<void Function(String)> _warningListeners = <void Function(String)>{};
  int _pendingBytes = 0;
  int _inFlightBytes = 0;
  int _bytesSincePrune = 0;
  String _lastPruneDay = '';
  String _globalQuotaBlockedDay = '';
  bool _warnedQueueFull = false;
  bool _warnedWriteFail = false;
  Timer? _flushTimer;
  Future<void> _chain = Future<void>.value();

  bool get available => dataDir.isNotEmpty;
  bool get _useMemFs => fs != null && fs is! IoLibFs;

  void addWarningListener(void Function(String) listener) => _warningListeners.add(listener);
  void removeWarningListener(void Function(String) listener) => _warningListeners.remove(listener);

  void _emitWarning(String msg) {
    for (final cb in List<void Function(String)>.of(_warningListeners)) {
      try {
        cb(msg);
      } on Object {
        // listener errors never break archiving
      }
    }
  }

  String serverLogsDir(String serverKey) {
    if (dataDir.isEmpty) {
      return '';
    }
    return pjoin(pjoin(dataDir, 'logs'), rconSafeServerFolder(serverKey));
  }

  String logPath(String serverKey, {bool chat = false}) {
    final safe = rconSafeServerFolder(serverKey);
    final stamp = rconDateStamp(_now());
    final ext = chat ? '.chat.log' : '.log';
    return pjoin(pjoin(pjoin(dataDir, 'logs'), safe), '$stamp$ext');
  }

  int _dailyCapFor(String path) => path.endsWith('.chat.log') ? maxDailyChatBytes : maxDailyLogBytes;

  void appendLog(String serverKey, String line) => _append(logPath(serverKey), line);

  void appendChat(String serverKey, RconChatMessage msg) => _append(logPath(serverKey, chat: true), msg.format());

  void _append(String path, String line) {
    if (dataDir.isEmpty || line.isEmpty || _cappedPaths.contains(path)) {
      return;
    }
    if (_globalQuotaBlockedDay.isNotEmpty && _globalQuotaBlockedDay == rconDateStamp(_now())) {
      return;
    }
    final clean = TextSafe.clean(line, 4096);
    if (clean.isEmpty) {
      return;
    }
    if (_useMemFs) {
      _appendMemFs(path, clean);
      return;
    }
    final lineBytes = utf8.encode(clean).length + 1;
    if (_pendingBytes + _inFlightBytes + lineBytes > maxPendingBytes) {
      if (!_warnedQueueFull) {
        _warnedQueueFull = true;
        _emitWarning('Live log disk archive queue full. Some lines were skipped.');
      }
      return;
    }
    (_pending[path] ??= <String>[]).add(clean);
    _pendingBytes += lineBytes;
    _flushTimer ??= Timer(const Duration(milliseconds: 250), () {
      _flushTimer = null;
      unawaited(flush());
    });
  }

  void _appendMemFs(String path, String clean) {
    final libFs = fs!;
    try {
      final cap = _dailyCapFor(path);
      final dir = rconParentDir(path);
      if (dir.isNotEmpty) {
        libFs.mkdirs(dir);
      }
      final existing = libFs.read(path, max: cap + 1024);
      final prevBytes = existing?.length ?? 0;
      final addBytes = utf8.encode('$clean\n');
      if (prevBytes >= cap || prevBytes + addBytes.length > cap) {
        final prev = existing == null ? '' : utf8.decode(existing, allowMalformed: true);
        if (!prev.trimRight().endsWith(dailyLimitMarker)) {
          libFs.writeAtomic(path, utf8.encode('$prev$dailyLimitMarker\n'));
        }
        _cappedPaths.add(path);
        return;
      }
      final prev = existing == null ? '' : utf8.decode(existing, allowMalformed: true);
      libFs.writeAtomic(path, utf8.encode('$prev$clean\n'));
    } on Object {
      if (!_warnedWriteFail) {
        _warnedWriteFail = true;
        _emitWarning('Could not write live log to disk.');
      }
    }
  }

  void _ensureArchiveMarker(Directory serverDir) {
    final markerPath = pjoin(serverDir.path, archiveMarkerFile);
    if (rconHasSymlinkAncestor(markerPath, stopAt: dataDir)) {
      return;
    }
    final type = FileSystemEntity.typeSync(markerPath, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      File(markerPath).writeAsStringSync('rehlsw-rcon-logs\n');
    }
  }

  /// Flushes any buffered lines asynchronously to disk and runs retention/quota pruning when due.
  Future<void> flush() {
    _flushTimer?.cancel();
    _flushTimer = null;
    if (_pending.isEmpty) {
      return _chain;
    }
    final batch = <String, List<String>>{
      for (final e in _pending.entries) e.key: List<String>.of(e.value),
    };
    final batchBytes = _pendingBytes;
    _pending.clear();
    _pendingBytes = 0;
    _inFlightBytes += batchBytes;
    _chain = _chain.then((_) async {
      var writtenTotal = 0;
      try {
        final today = rconDateStamp(_now());
        if (_globalQuotaBlockedDay == today) {
          return;
        }
        for (final e in batch.entries) {
          if (_cappedPaths.contains(e.key)) {
            continue;
          }
          try {
            final f = File(e.key);
            if (rconHasSymlinkAncestor(f.path, stopAt: dataDir) || !_isRegularFileOrMissing(f.path)) {
              if (!_warnedWriteFail) {
                _warnedWriteFail = true;
                _emitWarning('Could not write live log to disk.');
              }
              continue;
            }
            await f.parent.create(recursive: true);
            if (rconHasSymlinkAncestor(f.path, stopAt: dataDir) || !_isRegularFileOrMissing(f.path)) {
              if (!_warnedWriteFail) {
                _warnedWriteFail = true;
                _emitWarning('Could not write live log to disk.');
              }
              continue;
            }
            _ensureArchiveMarker(f.parent);
            final cap = _dailyCapFor(e.key);
            var curSize = f.existsSync() ? f.lengthSync() : 0;
            if (curSize >= cap || (curSize > 0 && _fileEndsWithMarker(f, dailyLimitMarker))) {
              _cappedPaths.add(e.key);
              continue;
            }
            final buf = StringBuffer();
            var hitCap = false;
            for (final ln in e.value) {
              final lnBytes = utf8.encode(ln).length + 1;
              if (curSize + lnBytes > cap) {
                hitCap = true;
                break;
              }
              buf.write(ln);
              buf.write('\n');
              curSize += lnBytes;
            }
            if (hitCap) {
              buf.write('$dailyLimitMarker\n');
            }
            final out = buf.toString();
            if (out.isNotEmpty) {
              await f.writeAsString(out, mode: FileMode.append);
              writtenTotal += utf8.encode(out).length;
            }
            if (hitCap) {
              _cappedPaths.add(e.key);
            }
          } on Object {
            if (!_warnedWriteFail) {
              _warnedWriteFail = true;
              _emitWarning('Could not write live log to disk.');
            }
          }
        }
        _bytesSincePrune += writtenTotal;
        if (_lastPruneDay != today || _bytesSincePrune >= 1024 * 1024) {
          final ok = await _pruneArchiveChecked();
          if (ok) {
            _lastPruneDay = today;
            _bytesSincePrune = 0;
          }
        }
      } finally {
        _inFlightBytes = (_inFlightBytes - batchBytes).clamp(0, 1 << 30);
      }
    });
    return _chain;
  }

  /// Prunes closed daily logs inside app-owned non-link direct subdirectories of `<dataDir>/logs/` older than
  /// [maxArchiveDays] or exceeding [maxArchiveBytes]. Never touches files directly in `<dataDir>/logs/`
  /// (such as crash reports `reHLSW_crash_*.txt`) or arbitrary user subdirectories without an archive marker.
  Future<void> pruneArchive() async {
    await _pruneArchiveChecked();
  }

  Future<bool> _pruneArchiveChecked() async {
    if (dataDir.isEmpty || _useMemFs) {
      return true;
    }
    final logsRootPath = pjoin(dataDir, 'logs');
    try {
      if (rconHasSymlinkAncestor(logsRootPath, stopAt: dataDir)) {
        return false;
      }
      final logsRoot = Directory(logsRootPath);
      if (FileSystemEntity.typeSync(logsRoot.path, followLinks: false) != FileSystemEntityType.directory) {
        return true;
      }
      final now = _now();
      final today = DateTime(now.year, now.month, now.day);
      final cutoff = DateTime(now.year, now.month, now.day - maxArchiveDays);
      final todayStamp = rconDateStamp(now);

      final entries = <({File file, DateTime date, int size, bool isToday})>[];
      final List<FileSystemEntity> rootChildren;
      try {
        rootChildren = logsRoot.listSync(followLinks: false);
      } on FileSystemException {
        return false;
      }
      for (final child in rootChildren) {
        // Strictly direct non-link subdirectories owned by RconDiskArchiver; never touch root files or user folders.
        if (FileSystemEntity.typeSync(child.path, followLinks: false) != FileSystemEntityType.directory) {
          continue;
        }
        final markerPath = pjoin(child.path, archiveMarkerFile);
        if (FileSystemEntity.typeSync(markerPath, followLinks: false) != FileSystemEntityType.file) {
          continue;
        }
        final List<FileSystemEntity> subItems;
        try {
          subItems = Directory(child.path).listSync(followLinks: false);
        } on FileSystemException {
          continue;
        }
        for (final item in subItems) {
          if (FileSystemEntity.typeSync(item.path, followLinks: false) != FileSystemEntityType.file) {
            continue;
          }
          final sep = item.path.lastIndexOf(RegExp(r'[/\\]'));
          final name = sep < 0 ? item.path : item.path.substring(sep + 1);
          final m = archiveFilePattern.firstMatch(name);
          if (m == null) {
            continue;
          }
          final y = int.parse(m.group(1)!);
          final mo = int.parse(m.group(2)!);
          final d = int.parse(m.group(3)!);
          final fileDate = DateTime(y, mo, d);
          if (fileDate.year != y || fileDate.month != mo || fileDate.day != d) {
            continue;
          }
          final file = File(item.path);
          if (fileDate.isBefore(cutoff)) {
            try {
              file.deleteSync();
            } on FileSystemException {
              // skip locked file
            }
            continue;
          }
          final int sz;
          try {
            sz = file.lengthSync();
          } on FileSystemException {
            continue;
          }
          entries.add((file: file, date: fileDate, size: sz, isToday: fileDate == today));
        }
      }

      var total = 0;
      for (final e in entries) {
        total += e.size;
      }
      if (total > maxArchiveBytes) {
        // Prune oldest closed (non-today) archive files until within global quota.
        final closed = entries.where((e) => !e.isToday).toList()
          ..sort((a, b) {
            final cmp = a.date.compareTo(b.date);
            return cmp != 0 ? cmp : a.file.path.compareTo(b.file.path);
          });
        for (final e in closed) {
          if (total <= maxArchiveBytes) {
            break;
          }
          try {
            if (FileSystemEntity.typeSync(e.file.path, followLinks: false) == FileSystemEntityType.file) {
              e.file.deleteSync();
              total -= e.size;
            }
          } on FileSystemException {
            // skip locked file
          }
        }
      }
      _globalQuotaBlockedDay = total >= maxArchiveBytes ? todayStamp : '';
      return true;
    } on Object {
      return false;
    }
  }
}

/// Persists secret-filtered RCON command history in `<dataDir>/rcon-history.json` (max 256 KB, atomic writes).
class RconHistoryStore {
  RconHistoryStore({
    this.dataDir = '',
    this.fs,
    int maxEntries = rconMaxPersistentHistory,
    this.maxBytes = defaultMaxBytes,
  }) : history = RconCommandHistory(maxEntries: maxEntries);

  static const int defaultMaxBytes = 256 * 1024;

  final String dataDir;
  final LibFs? fs;
  final int maxBytes;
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

  /// Clears all persisted history entries and writes the cleared store atomically.
  void clear() {
    history.clear();
    save();
  }

  void save() {
    final p = _path;
    if (p.isEmpty) {
      return;
    }
    var payload = utf8.encode(history.toJsonString());
    while (payload.length > maxBytes && history.removeOldest()) {
      payload = utf8.encode(history.toJsonString());
    }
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
      if (rconHasSymlinkAncestor(f.path, stopAt: dataDir) || !_isRegularFileOrMissing(f.path)) {
        return;
      }
      f.parent.createSync(recursive: true);
      if (rconHasSymlinkAncestor(f.path, stopAt: dataDir) || !_isRegularFileOrMissing(f.path)) {
        return;
      }
      final tmp = File('$p.tmp.$pid');
      if (rconHasSymlinkAncestor(tmp.path, stopAt: dataDir) || !_isRegularFileOrMissing(tmp.path)) {
        return;
      }
      try {
        tmp.writeAsBytesSync(payload, flush: true);
        tmp.renameSync(p);
      } finally {
        if (tmp.existsSync()) {
          try {
            tmp.deleteSync();
          } on FileSystemException {
            // ignore cleanup failure
          }
        }
      }
    } on Object {
      // non-fatal
    }
  }

  String? _readText(String p) {
    final libFs = fs;
    if (libFs != null) {
      final b = libFs.read(p, max: maxBytes);
      return b == null ? null : utf8.decode(b, allowMalformed: true);
    }
    final f = File(p);
    if (!f.existsSync() || rconHasSymlinkAncestor(f.path, stopAt: dataDir)) {
      return null;
    }
    final len = f.lengthSync();
    if (len > maxBytes) {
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
  if (listeningWhere.startsWith('127.') ||
      listeningWhere.startsWith('http://127.') ||
      listeningWhere.startsWith('https://127.')) {
    lines.add(
      '[Diagnosis] Loopback: 127.0.0.1 is isolated from Docker, WSL, and VMs. Set the log address to your host LAN IP instead.',
    );
  }
  if (diagnosis.allowCommand.isNotEmpty) {
    lines.add('[Diagnosis] Allow command: ${diagnosis.allowCommand}');
  }
  if (diagnosis.alternativeCommand.isNotEmpty) {
    lines.add('[Diagnosis] Alternative: ${diagnosis.alternativeCommand}');
  }
  return lines;
}

final RegExp _logTsPrefixRx = RegExp(r'^(?:L\s+)?\d{2}/\d{2}/\d{4}\s+-\s+\d{2}:\d{2}:\d{2}:\s*');
final RegExp _mapStartRx = RegExp(r'^Started map "([^"]+)"');

/// Extracts the map name from a live-log `Started map` engine event (anchored after timestamp so chat cannot spoof it).
String? parseLogStartedMap(String line) {
  final body = line.replaceFirst(_logTsPrefixRx, '').trimLeft();
  return _mapStartRx.firstMatch(body)?.group(1);
}

/// Valid CVAR identifier characters (letters, digits, underscore, dot, hyphen, no spaces or semicolons).
final RegExp rconValidCvarName = RegExp(r'^[A-Za-z_][A-Za-z0-9_.\-]{0,63}$');
