part of 'server_list.dart';

/// Server name with its red colour runs (^1); one line clipped, or wrapped ([wrap], details band).
class ServerName extends StatelessWidget {
  const ServerName(
    this.raw, {
    super.key,
    required this.style,
    required this.color,
    required this.red,
    this.white,
    this.wrap = false,
    this.tidy = false,
    this.ellipsis = false,
    this.caretCodes = true,
    this.wholeWidth = true,
  });

  /// One line ending in "..." when long (the band title, 06 S0).
  final bool ellipsis;

  /// List form: padding trimmed, blank runs collapsed (the details keep the full name).
  final bool tidy;

  /// Parse Quake-style caret color codes (`^1`..`^7`, `^xRGB`); false preserves literal `^` characters.
  final bool caretCodes;

  /// Rounds width up to whole pixels for sibling alignment; false in fixed-width row cells.
  final bool wholeWidth;

  final String raw;
  final TextStyle style;
  final Color color;
  final Color red;

  /// Colour of text after the code 7 (classic looks: white as the old app drew it); null: [color].
  final Color? white;
  final bool wrap;

  static final Map<(String, bool, bool, bool), List<(String, String?)>> _runCache = <(String, bool, bool, bool), List<(String, String?)>>{};
  static const int _runCacheMax = 4096;

  static bool _isCleanPlain(String s) {
    final len = s.length;
    if (len == 0) {
      return true;
    }
    var prevBlank = true;
    for (var i = 0; i < len; i++) {
      final ch = s.codeUnitAt(i);
      if (ch == 0x09 || ch == 0xA0) {
        return false;
      }
      final blank = ch == 0x20;
      if (blank && prevBlank) {
        return false;
      }
      prevBlank = blank;
    }
    return !prevBlank;
  }

  static List<(String, String?)> _cachedRuns(String raw, {required bool keepWhite, required bool tidy, required bool caretCodes}) {
    final key = (raw, keepWhite, tidy, caretCodes);
    final hit = _runCache[key];
    if (hit != null) {
      return hit;
    }
    final safe = TextSafe.stripControls(raw);
    final List<(String, String?)> res;
    if (!caretCodes || !safe.contains('^')) {
      if (safe.isEmpty) {
        res = const <(String, String?)>[];
      } else if (!tidy || _isCleanPlain(safe)) {
        res = <(String, String?)>[(safe, null)];
      } else {
        res = tidyRuns(<(String, String?)>[(safe, null)]);
      }
    } else {
      final all = nameRuns(safe, keepWhite: keepWhite);
      res = tidy ? tidyRuns(all) : all;
    }
    if (_runCache.length >= _runCacheMax) {
      _runCache.remove(_runCache.keys.first);
    }
    return _runCache[key] = res;
  }

  @override
  Widget build(BuildContext context) {
    final runs = _cachedRuns(raw, keepWhite: white != null, tidy: tidy, caretCodes: caretCodes);
    final pixel = PixelFont.isPixel(style);
    final st = pixel ? PixelFont.resolve(style) : style;
    final overflow = ellipsis ? TextOverflow.ellipsis : TextOverflow.clip;
    final Widget text;
    if (runs.isEmpty) {
      text = Text(
        '',
        maxLines: wrap ? 4 : 1,
        softWrap: wrap,
        overflow: overflow,
        style: st.copyWith(color: color),
      );
    } else if (runs.length == 1) {
      final r = runs[0];
      final runColor = r.$2 == '1' ? red : (r.$2 == '7' && white != null ? white! : color);
      text = Text(
        r.$1,
        maxLines: wrap ? 4 : 1,
        softWrap: wrap,
        overflow: overflow,
        style: st.copyWith(color: runColor),
      );
    } else {
      text = Text.rich(
        TextSpan(
          children: <InlineSpan>[
            for (final r in runs)
              TextSpan(
                text: r.$1,
                style: r.$2 == '1'
                    ? TextStyle(color: red)
                    : (r.$2 == '7' && white != null ? TextStyle(color: white) : null),
              ),
          ],
        ),
        maxLines: wrap ? 4 : 1,
        softWrap: wrap,
        overflow: overflow,
        style: st.copyWith(color: color),
      );
    }
    // 13 S95c: a whole number of pixels wide, as a Label
    return pixel ? PixelSnap(down: PixelFont.halfLead(st), child: text) : (wholeWidth ? WholeWidth(child: text) : text);
  }
}

/// The list form of a name: leading and trailing blanks gone, runs of blanks as one (colours kept).
List<(String, String?)> tidyRuns(List<(String, String?)> runs) {
  final out = <(String, String?)>[];
  var lastBlank = true;
  for (final (text, code) in runs) {
    final sb = StringBuffer();
    for (final ch in text.runes) {
      final blank = ch == 0x20 || ch == 0x09 || ch == 0xA0;
      if (blank && lastBlank) {
        continue;
      }
      sb.writeCharCode(blank ? 0x20 : ch);
      lastBlank = blank;
    }
    if (sb.isNotEmpty) {
      out.add((sb.toString(), code));
    }
  }
  while (out.isNotEmpty && out.last.$1.endsWith(' ')) {
    final (t, c) = out.removeLast();
    final cut = t.trimRight();
    if (cut.isNotEmpty) {
      out.add((cut, c));
      break;
    }
  }
  return out;
}

final RegExp _listVersionProtoRx = RegExp(r'\s*\(P\d{1,9}\)$');
final RegExp _listVersionRehldsWonRx = RegExp(r'\s*\(reHLDSWON(?:\s+[^)]+)?\)', caseSensitive: false);

/// The Version column: the version without its protocol ("1.36 (P71)" -> "1.36", any length: L25a); the details show it in full.
String listVersion(String v) {
  if (v.isEmpty || v.codeUnitAt(v.length - 1) != 0x29) {
    return v;
  }
  final s = v.replaceFirst(_listVersionProtoRx, '');
  return s.isEmpty ? v : s;
}

/// Consistent Version cell text for a server record.
/// Always shows the announced server version (never `reHLDSWON ...`),
/// stripping GoldSrc `/Stdio`, cleaning recognized Quake 2 compiler banners,
/// and appending `(WON/Steam)` only when crossplay is active.
String listVersionFor(ServerRecord f) {
  final v = effectiveRecordVersion(f);
  final String rawClean;
  if (!v.contains('(')) {
    rawClean = v.trim();
  } else {
    final stripped = listVersion(v).replaceAll(_listVersionRehldsWonRx, '').trim();
    rawClean = listVersion(stripped);
  }
  var clean = stripStdioVersion(rawClean);
  if (f.game == 'Quake 2' || f.gameKey == 'quake2') {
    clean = cleanQ2Version(clean);
  }
  final display = (clean == 'P0' || clean == '(P0)') ? '' : clean;
  final rw = f.rehldsWon;
  if (rw != null && rw.isCrossplay) {
    return display.isNotEmpty ? '$display (WON/Steam)' : 'WON/Steam';
  }
  return display;
}

/// Mode cell text: suppresses redundant `sv_won_gamedesc` strings that only repeat `sv_won_baseversion`.
String listModeFor(ServerRecord f) {
  final m = f.mode.trim();
  if (m.isEmpty) {
    return '';
  }
  final rw = f.rehldsWon;
  if (rw != null && rw.baseVersion.isNotEmpty) {
    final low = m.toLowerCase();
    if (low == rw.baseVersion.trim().toLowerCase() ||
        low == rw.baseVersionNormalized.toLowerCase() ||
        low == formatWonBaseVersion(rw.baseVersion).toLowerCase()) {
      return '';
    }
  }
  return f.mode;
}

/// Splits a Q3 name into colour runs (`^N` starts a run, `^^` is not a code): text and colour digit (null = default).
List<(String, String?)> nameRuns(String name, {bool keepWhite = false}) {
  // a doubled code (^^77) is cleaned once first, as the Quake 3 browser draws it (02 rule 37a)
  final raw = Q3Text.shown(TextSafe.stripControls(name));
  final runs = <(String, String?)>[];
  final buf = StringBuffer();
  String? code;
  var i = 0;
  while (i < raw.length) {
    final ch = raw[i];
    // 02 rule 37: "^" and a printable character other than "^" is a code.
    final n = Q3Text.codeLength(raw, i);
    if (n > 0) {
      if (buf.isNotEmpty) {
        runs.add((buf.toString(), code));
        buf.clear();
      }
      final c = raw[i + 1];
      // [keepWhite]: code 7 stays a run of its own (classic looks draw it white, the old app did); ^xRGB the default
      code = (n > 2 || c == '0' || (c == '7' && !keepWhite)) ? null : c;
      i += n;
      continue;
    }
    if (i == raw.length - 1 && raw.length > 1 && raw.codeUnitAt(i) == 0x5E && raw.codeUnitAt(i - 1) != 0x5E) {
      i++;
      continue;
    }
    buf.write(ch);
    i++;
  }
  if (buf.isNotEmpty) {
    runs.add((buf.toString(), code));
  }
  return runs;
}

/// A text with one to three dots after it, moving while a search runs. The room of three dots is kept, so the text
/// stands still. Tests draw three dots (no timer).
class BusyText extends StatefulWidget {
  const BusyText(this.text, {super.key, required this.style});

  final String text;
  final TextStyle style;

  @override
  State<BusyText> createState() => _BusyTextState();
}

class _BusyTextState extends State<BusyText> {
  static const bool _test = bool.fromEnvironment('FLUTTER_TEST');
  Timer? _timer;
  int _n = _test ? 3 : 1;

  @override
  void initState() {
    super.initState();
    if (!_test) {
      _timer = Timer.periodic(const Duration(milliseconds: 450), (_) => setState(() => _n = _n % 3 + 1));
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = tr(widget.text).replaceFirst(RegExp(r'[ .]+$'), '');
    return PText.rich(
      TextSpan(
        text: t,
        children: <InlineSpan>[
          TextSpan(text: '.' * _n),
          TextSpan(text: '.' * (3 - _n), style: const TextStyle(color: Color(0x00000000))),
        ],
      ),
      textAlign: TextAlign.center,
      style: widget.style,
    );
  }
}
