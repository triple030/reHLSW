import 'package:rehlsw_core/common.dart' show TextSafe;

export 'package:rehlsw_core/common.dart' show TextSafe;

/// Control, format, separator, private use, unassigned code unit or surrogate (emoji too): dropped from plain text.
/// The core's one cleaner decides the categories; U+0001, ZWJ and every surrogate (it keeps them for display) go too.
bool hiddenUnit(int c) =>
    c == 0x0001 || c == 0x200D || (c >= 0xD800 && c <= 0xDFFF) || TextSafe.clean(String.fromCharCode(c), 1).isEmpty;

/// Plain text of release notes (14 U35): CR LF and CR to LF, tab to space, hidden characters dropped,
/// at most [max] characters and [maxLines] lines, trimmed.
String plainText(String? s, int max, {int maxLines = 40}) {
  final t = (s ?? '').replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final sb = StringBuffer();
  var lines = 1, n = 0;
  for (var i = 0; i < t.length; i++) {
    if (n >= max) break;
    final c = t.codeUnitAt(i);
    if (c == 0x0A) {
      if (++lines > maxLines) break;
      sb.writeCharCode(c);
      n++;
    } else if (c == 0x09) {
      sb.write(' ');
      n++;
    } else if (!hiddenUnit(c)) {
      sb.writeCharCode(c);
      n++;
    }
  }
  return sb.toString().trim();
}

bool _bidi(int c) => c == 0x200E || c == 0x200F || (c >= 0x202A && c <= 0x202E) || (c >= 0x2066 && c <= 0x2069);

/// Sanitizes announcement text: control characters, U+2028, U+2029 and every direction control dropped,
/// line breaks kept only with [lines], at most [max] characters, trimmed.
String newsText(String? s, int max, {required bool lines}) {
  final t = s ?? '';
  final sb = StringBuffer();
  var n = 0;
  for (var i = 0; i < t.length; i++) {
    if (n >= max) break;
    final c = t.codeUnitAt(i);
    if (c == 0x0A && lines) {
      sb.writeCharCode(c);
      n++;
    } else if (!(c < 0x20 || (c >= 0x7F && c <= 0x9F)) && c != 0x2028 && c != 0x2029 && !_bidi(c)) {
      sb.writeCharCode(c);
      n++;
    }
  }
  return sb.toString().trim();
}

/// Display text from a foreign source (16 X10): the one cleaner of the core.
String cleanText(String? s, [int max = 500]) => TextSafe.clean(s, max);

/// A number from foreign text that never throws (16 X11).
int textInt(String? s) => TextSafe.toInt(s);
