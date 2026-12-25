import 'dart:convert';
import 'dart:io';

import 'clock.dart';
import 'env_var.dart';
import 'fs.dart';
import 'fs_io.dart';

/// Log lines: secrets hidden first (16 X40), every line to [also] (the crash report memory), with debug mode also to debug/debug.log.
/// Detail lines go only to the file, never into a crash report (X43).
class Log {
  Log({this.fs = const IoFs(), this.dir, Clock? clock, bool? debug})
      : _clock = clock ?? SystemClock(),
        on = debug ?? envVar(Platform.environment, 'DEBUG') == '1';

  final Fs fs;

  /// The data folder's debug folder; null = no file.
  final String? dir;
  final Clock _clock;
  final bool on;

  /// Every line also goes here (crash report memory).
  void Function(String line)? also;

  /// Generous bound of hidden forms (X41: every secret of the session stays hidden); over it a warning is logged once.
  static const int maxForms = 1000;
  static const int maxFileBytes = 20 << 20;
  /// Hidden forms, the oldest first (what the bound drops).
  final Set<String> _byAge = {};

  /// The same forms, longest first (the order they are replaced in, so no shorter form cuts into a longer one).
  List<String> _hidden = [];
  bool _warned = false;
  int get hiddenForms => _hidden.length;

  /// A secret (join password, also inside launcher URLs) that never shows in a log line: raw, URI escaped, form encoded, double escaped.
  void hide(String? secret) {
    if (secret == null || secret.isEmpty) return;
    final forms = {secret, uriEscape(secret), formEncode(secret), uriEscape(uriEscape(secret))};
    _byAge
      ..removeAll(forms)
      ..addAll(forms);
    if (_byAge.length > maxForms) {
      _byAge.removeAll(_byAge.take(_byAge.length - maxForms).toList());
      if (!_warned) {
        _warned = true;
        _emit('Log: more than $maxForms hidden forms, the oldest go');
      }
    }
    _hidden = _byAge.toList()..sort((a, b) => b.length.compareTo(a.length));
  }

  String redact(String text) {
    var t = text;
    for (final s in _hidden) {
      t = t.replaceAll(s, '****');
    }
    return t;
  }

  void line(String text) => _emit(redact(text));

  void _emit(String t) {
    also?.call(t);
    _write(t);
  }

  /// Debug mode only, file only.
  void detail(String text) {
    if (on) _write(redact(text));
  }

  void _write(String text) {
    final d = dir;
    if (!on || d == null) return;
    try {
      fs.mkdirs(d);
      final f = joinPath(d, 'debug.log');
      if ((fs.size(f) ?? 0) > maxFileBytes) fs.move(f, '$f.1', overwrite: true);
      final now = _clock.now().toLocal();
      String two(int n) => n.toString().padLeft(2, '0');
      final stamp = '${two(now.hour)}:${two(now.minute)}:${two(now.second)}.${now.millisecond.toString().padLeft(3, '0')}';
      fs.append(f, utf8.encode('$stamp $text\n'));
    } on Object {
      // a log line never stops the program
    }
  }
}

const String _unreserved = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~';

/// RFC 3986 escape of every byte but the unreserved ones (as Uri.EscapeDataString).
String uriEscape(String s) {
  final sb = StringBuffer();
  for (final b in utf8.encode(s)) {
    if (b < 128 && _unreserved.contains(String.fromCharCode(b))) {
      sb.writeCharCode(b);
    } else {
      sb.write('%${b.toRadixString(16).toUpperCase().padLeft(2, '0')}');
    }
  }
  return sb.toString();
}

/// Form encoding (as WebUtility.UrlEncode): space to +, letters, digits and -_.!*() kept, the rest %XX.
String formEncode(String s) {
  const keep = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!*()';
  final sb = StringBuffer();
  for (final b in utf8.encode(s)) {
    if (b == 0x20) {
      sb.write('+');
    } else if (b < 128 && keep.contains(String.fromCharCode(b))) {
      sb.writeCharCode(b);
    } else {
      sb.write('%${b.toRadixString(16).toUpperCase().padLeft(2, '0')}');
    }
  }
  return sb.toString();
}
