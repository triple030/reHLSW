import 'dart:convert';

import '../common/fs.dart';
import '../common/timers.dart';
import '../common/text.dart';
import 'keys.dart';
import 'settings_io_defaults_stub.dart' if (dart.library.io) 'settings_io_defaults_io.dart';
import 'text_size.dart';

int _clampInt(Object? v, int lo, int hi, int def) => v is int ? v.clamp(lo, hi) : def;

/// The settings of the program (13): the fixed fields `Font`, `HideTrayNotice`, `ZoomStep`, `InstallRoot`, `Language`
/// and `Ini`. Legacy top-level fields from older settings files are ignored on load and not written back (S17a).
class Settings {
  Settings();

  // fixed fields
  String font = ChatFonts.defaultName;
  bool hideTrayNotice = false;
  int zoomStep = 0;
  String language = 'English';
  String installRoot = '';
  Map<String, String> ini = {};

  static const int maxIni = 5000;
  static const int schemaVersion = 1;

  // Ini values (S9)
  String get(String key, [String def = '']) => ini[key] ?? def;
  void set(String key, String value) => ini[key] = value;
  void setBool(String key, bool v) => ini[key] = v ? '1' : '0';

  /// Only "1" is true; a missing key is the default.
  bool getBool(String key, bool def) {
    final v = ini[key];
    return v == null ? def : v == '1';
  }

  /// Invariant 32 bit number; a bad number is the default.
  int getInt(String key, int def) {
    final v = ini[key];
    if (v == null) return def;
    return TextSafe.strictInt(v.trim()) ?? def;
  }

  /// A key of the table read with its default and range.
  int intOf(String key) {
    final d = keyDef(key)!;
    final def = int.parse(d.def);
    final v = getInt(key, def);
    return v.clamp(d.min ?? v, d.max ?? v);
  }

  bool boolOf(String key) {
    if (onUnlessZero.contains(key)) return get(key) != '0';
    return getBool(key, keyDef(key)?.def == '1');
  }

  String choiceOf(String key) {
    final d = keyDef(key)!;
    final v = get(key, d.def);
    return d.values.contains(v) ? v : d.def;
  }

  /// A switch that is on unless the value is "0" (update.auto).
  bool onUnless0(String key) => get(key) != '0';

  ChatFont get chatFont => ChatFonts.byName(font);

  /// Reads with the bounds of S15; unknown Ini keys are kept (S10).
  static Settings fromJson(Map<String, Object?> j) {
    final s = Settings();
    final f = j['Font'];
    s.font = f is String && ChatFonts.names.contains(f) ? f : ChatFonts.defaultName; // S16
    s.hideTrayNotice = j['HideTrayNotice'] == true;
    final r = s.chatFont.range; // S35: the range of the font, not -2..7
    s.zoomStep = _clampInt(j['ZoomStep'], r.min, r.max, 0);
    final lang = j['Language'];
    s.language = lang is String && lang.isNotEmpty && lang.length <= 64 ? lang : 'English';
    final ir = j['InstallRoot'];
    s.installRoot = ir is String && ir.length <= 1024 ? ir : '';
    final ini = j['Ini'];
    if (ini is Map) {
      for (final e in ini.entries) {
        if (s.ini.length >= maxIni) break;
        final k = e.key, v = e.value;
        if (k is String && v is String && k.isNotEmpty && k.length <= 200 && v.length <= 65536 && !isDroppedKey(k)) s.ini[k] = v;
      }
    }
    return s;
  }

  Map<String, Object?> toJson() => {
        'schemaVersion': schemaVersion,
        'Font': font, 'HideTrayNotice': hideTrayNotice, 'ZoomStep': zoomStep, 'InstallRoot': installRoot, 'Language': language,
        'Ini': {for (final e in ini.entries) if (!isDroppedKey(e.key)) e.key: e.value},
      };
}

/// settings.json in the data folder (13 data rules): bounded read, broken file kept as `.bad`, writes batched 700 ms.
/// The file can have a second writer (another tab of the web version): a save writes only the keys changed here over what
/// stands in the file now.
class SettingsStore {
  SettingsStore({
    required this.fs,
    required this.dir,
    this.fileName = 'settings.json',
    void Function(String)? errorLine,
    Timers? timers,
    void Function(Duration)? pause,
  }) : _error = errorLine ?? defaultErrorLine,
       timers = timers ?? RealTimers(),
       _pause = pause ?? defaultPause;

  /// S13a: short backoff retries if another process briefly holds the file (15, 25, 40 ms; 80 ms worst-case stall).
  static const List<Duration> heldWaits = <Duration>[
    Duration(milliseconds: 15),
    Duration(milliseconds: 25),
    Duration(milliseconds: 40),
  ];
  final void Function(Duration) _pause;

  final Fs fs;
  final String dir;
  final String fileName;
  final void Function(String) _error;
  final Timers timers;

  static const int maxBytes = 4 << 20;
  static const Duration batch = Duration(milliseconds: 700);

  Settings current = Settings();

  /// The file as this store last read or wrote it: a key of [current] that differs from it was changed here.
  Settings _base = Settings();

  /// Called when values another writer saved came into [current].
  void Function()? onTakenOver;
  bool _broken = false;
  bool _held = false;
  TimerHandle? _timer;

  /// The file was there but held by another program at load (S13a): nothing is written this run.
  bool get held => _held;

  /// The last write was taken by the folder (S6b); true before the first one.
  bool get lastWriteOk => _lastOk;
  bool _lastOk = true;

  /// S6b: told after every write: taken (true) or refused by the folder (full disk, read only). The program says a
  /// refusal once; the error line alone reaches nobody.
  void Function(bool ok)? onSaved;

  String get path => joinPath(dir, fileName);
  bool get exists => fs.exists(path);

  /// Missing file: defaults. Broken or over 4 MB: ignored (the values in memory stay), one error line, the file is kept as `.bad` at the next save (S14).
  Settings load() {
    final size = fs.size(path);
    if (size == null) return current;
    _base = Settings();
    var bytes = size > maxBytes ? null : fs.read(path, max: maxBytes);
    for (final wait in heldWaits) {
      if (size > maxBytes || bytes != null) break;
      _pause(wait);
      bytes = fs.read(path, max: maxBytes);
    }
    // S13a: there and not too big, yet not read: another program holds it; it is not broken, this run never writes over it
    _held = size <= maxBytes && bytes == null;
    if (_held) {
      _error('Settings: $fileName is in use by another program, changes of this run are not kept');
      return current;
    }
    final j = bytes == null ? null : _parse(bytes);
    if (j == null) {
      _broken = true;
      _error('Settings: $fileName is not readable, the values in memory stay');
      return current;
    }
    _broken = false;
    _base = Settings.fromJson(j);
    return current = Settings.fromJson(j);
  }

  /// The JSON object in [bytes]; null when there is none.
  static Map<String, Object?>? _parse(List<int> bytes) {
    try {
      // S15a: "\ud800" escapes give lone surrogates, which no text can draw: each becomes U+FFFD (keys too)
      final j = jsonDecode(utf8.decode(bytes, allowMalformed: true), reviver: (_, v) => switch (v) {
        String() => wellFormed(v),
        Map() => <String, Object?>{for (final e in v.entries) wellFormed('${e.key}'): e.value},
        _ => v,
      });
      return j is Map<String, Object?> ? j : null;
    } on FormatException {
      return null;
    }
  }

  /// Resets in-memory settings to defaults without writing to storage, canceling any pending save.
  void reset() {
    _timer?.cancel();
    _timer = null;
    _broken = false;
    _held = false;
    _lastOk = true;
    _base = Settings();
    current
      ..font = ChatFonts.defaultName
      ..hideTrayNotice = false
      ..zoomStep = 0
      ..language = 'English'
      ..installRoot = ''
      ..ini.clear();
  }

  static bool _differsFromDefault(Settings s) =>
      s.font != ChatFonts.defaultName ||
      s.hideTrayNotice ||
      s.zoomStep != 0 ||
      s.installRoot.isNotEmpty ||
      s.language != 'English' ||
      s.ini.isNotEmpty;

  /// Takes the values another writer saved since the last read into [current], which stays the same object. A key changed
  /// here and not saved yet keeps its value. When the file was deleted and [resetIfMissing] is true, cancels any pending
  /// save and resets [current] to defaults so stale values are not written back. True when a value of [current] changed.
  bool takeOver({bool resetIfMissing = false}) {
    if (!fs.exists(path)) {
      if (resetIfMissing) {
        final changed = _differsFromDefault(current);
        reset();
        if (changed) onTakenOver?.call();
        return changed;
      }
      if (_held || _broken) return false;
      return _mergeFrom(Settings());
    }
    if (_held || _broken) return false;
    final bytes = fs.read(path, max: maxBytes);
    final j = bytes == null ? null : _parse(bytes);
    if (j == null) return false;
    return _mergeFrom(Settings.fromJson(j));
  }

  bool _mergeFrom(Settings file) {
    final base = _base, mine = current;
    var changed = false;
    T pick<T>(T own, T before, T now) {
      if (own != before || own == now) return own;
      changed = true;
      return now;
    }

    mine
      ..font = pick(mine.font, base.font, file.font)
      ..hideTrayNotice = pick(mine.hideTrayNotice, base.hideTrayNotice, file.hideTrayNotice)
      ..zoomStep = pick(mine.zoomStep, base.zoomStep, file.zoomStep)
      ..installRoot = pick(mine.installRoot, base.installRoot, file.installRoot)
      ..language = pick(mine.language, base.language, file.language);
    for (final k in <String>{...base.ini.keys, ...file.ini.keys}) {
      final v = pick(mine.ini[k], base.ini[k], file.ini[k]);
      if (v == null) {
        mine.ini.remove(k);
      } else {
        mine.ini[k] = v;
      }
    }
    _base = file;
    if (changed) onTakenOver?.call();
    return changed;
  }

  /// Writes at once (a secret, Apply in Settings).
  void saveNow() {
    _timer?.cancel();
    _timer = null;
    if (_held) {
      return;
    }
    try {
      fs.mkdirs(dir);
      // Re-check the file on disk before writing so post-load corruption or locks are never silently overwritten.
      var merged = false;
      if (!_broken && fs.exists(path)) {
        final diskSize = fs.size(path);
        if (diskSize != null && diskSize > maxBytes) {
          _broken = true;
        } else {
          final diskBytes = fs.read(path, max: maxBytes);
          if (diskBytes == null) {
            _error('Settings: $fileName is in use by another program, changes were not written');
            _lastOk = false;
            onSaved?.call(false);
            return;
          }
          final diskJson = _parse(diskBytes);
          if (diskJson == null) {
            _broken = true;
          } else {
            _mergeFrom(Settings.fromJson(diskJson));
            merged = true;
          }
        }
      }
      if (_broken && fs.exists(path)) {
        fs.move(path, '$path.bad', overwrite: true);
        _broken = false;
      } else if (!merged) {
        takeOver();
      }
      final json = current.toJson();
      fs.writeAtomic(path, utf8.encode(const JsonEncoder.withIndent('  ').convert(json)), mode: 0x180);
      // as a reader has it: a value over the bounds is not in there
      _base = Settings.fromJson(json);
    } on Object catch (e) {
      _error('Settings: $e');
      _lastOk = false;
      onSaved?.call(false);
      return;
    }
    _lastOk = true;
    onSaved?.call(true);
  }

  /// Batched write 700 ms after the last change (S11).
  void saveSoon() {
    _timer?.cancel();
    _timer = timers.after(batch, saveNow);
  }

  /// A batched write waits (flush it with [saveNow] when the program ends).
  bool get pending => _timer?.active ?? false;
}

/// [s] with every lone surrogate replaced by U+FFFD (13 S15a); a whole pair stays.
String wellFormed(String s) {
  StringBuffer? out;
  for (var i = 0; i < s.length; i++) {
    final c = s.codeUnitAt(i);
    final next = i + 1 < s.length ? s.codeUnitAt(i + 1) : 0;
    if (c >= 0xD800 && c <= 0xDBFF && next >= 0xDC00 && next <= 0xDFFF) {
      out?.write(s.substring(i, i + 2));
      i++;
    } else if (c >= 0xD800 && c <= 0xDFFF) {
      out ??= StringBuffer(s.substring(0, i));
      out.writeCharCode(0xFFFD);
    } else {
      out?.writeCharCode(c);
    }
  }
  return out?.toString() ?? s;
}
