import 'dart:convert';

import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'error_log.dart' show redactAll;

/// Crash reports of uncaught errors: written scrubbed into `logs/` of the data folder and handed to the crash
/// notice, never sent over the network.
class CrashReports {
  CrashReports({
    required this.fs,
    required this.dataDir,
    required this.version,
    required this.os,
    this.ownNames = const <String>[],
    DateTime Function()? now,
    this.onReport,
  }) : now = now ?? DateTime.now;

  final plat.Fs fs;
  final String dataDir;
  final String version, os;

  /// Windows user and computer name: replaced by `[user]` (B81).
  final List<String> ownNames;
  final DateTime Function() now;

  /// The crash notice: the report file and its text.
  void Function(String file, String text)? onReport;

  static const int maxPerRun = 5, keep = 20;
  final Set<String> _signatures = <String>{};
  int _written = 0;

  String get folder => plat.joinPath(dataDir, 'logs');

  /// One report of [error]; null when this run wrote its 5 or this signature already, or the folder takes no file.
  /// Never throws (it runs inside the error hook).
  String? write(Object error, StackTrace? stack) {
    try {
      return _write(error, stack);
    } on Object {
      return null;
    }
  }

  String? _write(Object error, StackTrace? stack) {
    if (_written >= maxPerRun) {
      return null;
    }
    final t = now();
    String two(int n) => n.toString().padLeft(2, '0');
    final raw = <String>[
      'reHLSW $version ($os)',
      'Time ${t.toUtc().toIso8601String()}',
      '',
      'Exception',
      '',
      '${error.runtimeType}: $error',
      '$stack',
    ].join('\n');
    final text = scrubReport(raw, ownNames: ownNames);
    final sig = plat.CrashUpload.signature(text);
    final key = '${error.runtimeType}|${'$stack'.split('\n').take(3).join('|')}|$sig';
    if (_signatures.contains(key)) {
      return null;
    }
    final base = 'reHLSW_crash_${t.year}${two(t.month)}${two(t.day)}-${two(t.hour)}${two(t.minute)}${two(t.second)}';
    // two reports in one second: the second gets _2, never written over the first
    var path = plat.joinPath(folder, '$base.txt');
    for (var i = 2; fs.exists(path) && i < 100; i++) {
      path = plat.joinPath(folder, '${base}_$i.txt');
    }
    try {
      fs.mkdirs(folder);
      fs.writeAtomic(path, utf8.encode(text));
      _trim();
    } on Object {
      return null;
    }
    _signatures.add(key);
    _written++;
    onReport?.call(path, text);
    return path;
  }

  void _trim() {
    final all = [for (final n in fs.list(folder)) if (n.startsWith('reHLSW_crash_') && n.endsWith('.txt')) n]..sort();
    for (final n in all.take(all.length > keep ? all.length - keep : 0)) {
      try {
        fs.delete(plat.joinPath(folder, n));
      } on Object {
        // kept
      }
    }
  }
}

/// What an uncaught error does: every one writes its report, and an error that ends the start
/// brings the old program back while a new version is on trial.
class CrashHooks {
  CrashHooks({required this.reports, required this.rollBack});
  final CrashReports reports;

  /// The trial guard of U28: true when the old program came back.
  final Future<bool> Function() rollBack;

  /// An error the program lives through (a stray async error): the report only, a good update stays.
  void uncaught(Object error, StackTrace? stack) => reports.write(error, stack);

  /// The start itself failed: the report, then the trial guard.
  Future<bool> startFailed(Object error, StackTrace? stack) async {
    reports.write(error, stack);
    try {
      return await rollBack();
    } on Object {
      return false;
    }
  }
}

// a key that names a secret: the password family with any prefix (g_password, JoinPassword, serverpassword, gsa_pw),
// else exact words; never inside a longer word (Keyboard, SavedPasswords, PasswordDialog stay)
const String _keys =
    r'(?:[A-Za-z_]*?(?:password|passwd|pwd|psw|_pw)|rcon\s+login|pass|pw|token|secret|api_?key|apikey|steam_?key|access_?key|auth_?token|key)';
final RegExp _secretValue = RegExp(
  '((?:^|[\\s"\'{,;&?(/])[-+]?$_keys(?![A-Za-z0-9_])["\']?(?:\\s*[=:]\\s*|\\s+))("[^"]*"|\'[^\']*\'|[^\\s"\',;&)}]+)',
  caseSensitive: false,
  multiLine: true,
);
final RegExp _bearer = RegExp(r'(Bearer\s+)[A-Za-z0-9._~+/=-]+', caseSensitive: false);
final RegExp _urlUser = RegExp(r'([A-Za-z][A-Za-z0-9+.-]*://)[^/\s:@]+:[^/\s@]+@');
final RegExp _jwt = RegExp(r'\beyJ[A-Za-z0-9_-]{4,}\.[A-Za-z0-9_-]{4,}\.[A-Za-z0-9_-]*');
final RegExp _hex32 = RegExp(r'\b[0-9A-Fa-f]{32}\b');
final RegExp _base64 = RegExp(r'[A-Za-z0-9+/]{40,}={0,2}');
final RegExp _identify = RegExp(r'(\bidentify\b)[ \t]+[^\r\n]*', caseSensitive: false);
final RegExp _mail = RegExp(r'[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}');
final RegExp _winProfile = RegExp(
  r'((?:[A-Za-z]:|\\\\[^\\/\s]+[\\/]+[^\\/\s]+)[\\/]+(?:Users|Documents and Settings|DOCUME~\d)[\\/]+)[^\\/\s"'']+',
  caseSensitive: false,
);
final RegExp _unixProfile = RegExp(r'(/(?:home|Users)/)[^/\s"'']+');

/// A run of base64 characters that is a blob (mixed case and digits, few slashes), not a path.
bool _blob(String s) =>
    RegExp('[A-Z]').hasMatch(s) && RegExp('[a-z]').hasMatch(s) && RegExp('[0-9]').hasMatch(s) && '/'.allMatches(s).length * 12 < s.length;

/// The report text as it is written: the secrets of every log, secret values, tokens,
/// mail addresses, profile user names, then scrubbed for host and user names.
String scrubReport(String text, {List<String> ownNames = const <String>[]}) {
  var t = redactAll(text);
  t = t.replaceAllMapped(_urlUser, (m) => '${m[1]}****@');
  t = t.replaceAllMapped(_identify, (m) => '${m[1]} ****');
  t = t.replaceAllMapped(_secretValue, (m) => '${m[1]}****');
  t = t.replaceAllMapped(_bearer, (m) => '${m[1]}****');
  t = t.replaceAll(_jwt, '****');
  t = t.replaceAll(_hex32, '****');
  t = t.replaceAllMapped(_base64, (m) => _blob(m[0]!) ? '****' : m[0]!);
  t = t.replaceAll(_mail, '[mail]');
  // Scrub ownNames before profile-path regexes so usernames with spaces do not leak later words.
  if (ownNames.isNotEmpty) {
    final names = <String>[];
    final seen = <String>{};
    for (final n in ownNames) {
      if (n.length >= 3 && seen.add(n.toLowerCase())) {
        names.add(n);
      }
    }
    names.sort((a, b) => b.length.compareTo(a.length));
    for (final n in names) {
      t = t.replaceAll(RegExp(RegExp.escape(n), caseSensitive: false), '[user]');
    }
  }
  t = t.replaceAllMapped(_winProfile, (m) => '${m[1]}[user]');
  t = t.replaceAllMapped(_unixProfile, (m) => '${m[1]}[user]');
  return plat.CrashUpload.scrub(t, ownNames: const <String>[]);
}
