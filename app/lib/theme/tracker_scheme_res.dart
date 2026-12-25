part of 'tracker_scheme.dart';

/// Registry of the 20 built-in [TrackerScheme] themes plus user `.yml`/`.yaml`/`.res` schemes from `data/user/themes/`.
abstract final class TrackerSchemeRegistry {
  static const List<TrackerScheme> builtIn = _builtInTrackerSchemes;

  static final Map<String, TrackerScheme> _user = <String, TrackerScheme>{};
  static final Map<String, String> _userFiles = <String, String>{};

  static List<String> get userSchemeNames => _user.keys.toList(growable: false);
  static List<TrackerScheme> get userSchemes => _user.values.toList(growable: false);
  static bool hasUserScheme(String? name) => name != null && _user.containsKey(name);
  static String? userSchemeFile(String? name) => name == null ? null : _userFiles[name];

  /// Looks up a scheme by exact name, migrated legacy preset name, or user scheme name.
  static TrackerScheme? byName(String? name) {
    if (name == null || name.isEmpty) {
      return null;
    }
    final moved = plat.Skins.movedTheme(name);
    for (final s in builtIn) {
      if (s.name == name || s.name == moved) {
        return s;
      }
    }
    return _user[name] ?? _user[moved];
  }

  /// Clears user schemes (tests).
  @visibleForTesting
  static void clearUserSchemes() {
    _user.clear();
    _userFiles.clear();
  }

  /// Registers a parsed user scheme in memory (tests).
  @visibleForTesting
  static void registerUserScheme(TrackerScheme scheme, {String? fileName}) {
    _user[scheme.name] = scheme;
    if (fileName != null) {
      _userFiles[scheme.name] = fileName;
    }
  }

  static const int _maxYamlBytes = 2 * 1024 * 1024;
  static const int _maxResBytes = 256 * 1024;

  static bool _isYamlFile(String name) {
    final lower = name.toLowerCase();
    return lower.endsWith('.yml') || lower.endsWith('.yaml');
  }

  static bool _isResFile(String name) => name.toLowerCase().endsWith('.res');

  static String _stripThemeExt(String file) {
    final lower = file.toLowerCase();
    if (lower.endsWith('.yaml')) {
      return file.substring(0, file.length - 5);
    }
    if (lower.endsWith('.yml') || lower.endsWith('.res')) {
      return file.substring(0, file.length - 4);
    }
    return file;
  }

  /// Loads every valid `*.yml`, `*.yaml`, and `*.res` file from `<userDir>/themes/`. Malformed files are skipped safely.
  static int loadUserDir(plat.Fs fs, String userDir) {
    _user.clear();
    _userFiles.clear();
    if (userDir.isEmpty) {
      return 0;
    }
    final dir = plat.joinPath(userDir, 'themes');
    if (!fs.dirExists(dir)) {
      return 0;
    }
    final files = fs.list(dir).where((f) => _isYamlFile(f) || _isResFile(f)).toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    var loaded = 0;
    for (final file in files.take(200)) {
      final bytes = fs.read(plat.joinPath(dir, file), max: _isResFile(file) ? _maxResBytes : _maxYamlBytes);
      if (bytes == null) {
        continue;
      }
      final baseName = _cleanThemeName(_stripThemeExt(file));
      final text = utf8.decode(bytes, allowMalformed: true);
      try {
        final parsed = _isYamlFile(file)
            ? TrackerScheme.parseYaml(text, fallbackName: baseName)
            : TrackerScheme.parseRes(text, fallbackName: baseName);
        final uniqueName = _uniqueUserName(parsed.name);
        final scheme = uniqueName == parsed.name ? parsed : parsed.copyWith(name: uniqueName);
        _user[scheme.name] = scheme;
        _userFiles[scheme.name] = file;
        loaded++;
      } on FormatException {
        continue;
      }
    }
    return loaded;
  }

  /// Writes [scheme] as a clean YAML file into `<userDir>/themes/<slug>.yml` and registers it immediately.
  static TrackerScheme saveYamlFile(plat.Fs fs, String userDir, TrackerScheme scheme) {
    final uniqueName = _uniqueUserName(scheme.name, allowOverwriteExistingUser: true);
    final saved = uniqueName == scheme.name ? scheme : scheme.copyWith(name: uniqueName);
    final dir = plat.joinPath(userDir, 'themes');
    fs.mkdirs(dir);
    final prevFile = _userFiles[saved.name];
    final fileName = '${_safeFileSlug(saved.name)}.yml';
    final dest = plat.joinPath(dir, fileName);
    fs.writeAtomic(dest, utf8.encode(saved.toYaml()));
    if (prevFile != null && prevFile != fileName) {
      fs.delete(plat.joinPath(dir, prevFile));
    }
    _user[saved.name] = saved;
    _userFiles[saved.name] = fileName;
    return saved;
  }

  /// Imports a `.yml`, `.yaml`, or `.res` theme file into `<userDir>/themes/` and registers it immediately.
  static TrackerScheme importThemeFile(plat.Fs fs, String userDir, String sourcePath, {String? rawContent}) {
    final fileName = plat.baseName(sourcePath);
    final isYaml = _isYamlFile(fileName);
    final isRes = _isResFile(fileName);
    final String text;
    if (rawContent != null) {
      text = rawContent;
    } else {
      final bytes = fs.read(sourcePath, max: isRes ? _maxResBytes : _maxYamlBytes);
      if (bytes == null) {
        throw const FormatException('Could not read theme file');
      }
      text = utf8.decode(bytes, allowMalformed: true);
    }
    final clean = _cleanThemeName(_stripThemeExt(fileName));

    late final TrackerScheme parsed;
    late final bool writeAsYaml;
    if (isYaml) {
      parsed = TrackerScheme.parseYaml(text, fallbackName: clean);
      writeAsYaml = true;
    } else if (isRes) {
      parsed = TrackerScheme.parseRes(text, fallbackName: clean);
      writeAsYaml = false;
    } else {
      try {
        parsed = TrackerScheme.parseYaml(text, fallbackName: clean);
        writeAsYaml = true;
      } on FormatException {
        parsed = TrackerScheme.parseRes(text, fallbackName: clean);
        writeAsYaml = false;
      }
    }

    final uniqueName = _uniqueUserName(parsed.name, allowOverwriteExistingUser: true);
    final scheme = uniqueName == parsed.name ? parsed : parsed.copyWith(name: uniqueName);
    final dir = plat.joinPath(userDir, 'themes');
    fs.mkdirs(dir);
    final prevFile = _userFiles[scheme.name];
    final destName = writeAsYaml ? '${_safeFileSlug(scheme.name)}.yml' : '${_safeFileStem(scheme.name)}.res';
    final dest = plat.joinPath(dir, destName);
    fs.writeAtomic(dest, utf8.encode(writeAsYaml ? scheme.toYaml() : text));
    if (prevFile != null && prevFile != destName) {
      fs.delete(plat.joinPath(dir, prevFile));
    }
    _user[scheme.name] = scheme;
    _userFiles[scheme.name] = destName;
    return scheme;
  }

  /// Parses a Valve `.res` scheme file, copies it into `<userDir>/themes/`, and registers it immediately.
  static TrackerScheme importResFile(plat.Fs fs, String userDir, String sourcePath, {String? rawContent}) {
    final String text;
    if (rawContent != null) {
      text = rawContent;
    } else {
      final bytes = fs.read(sourcePath, max: _maxResBytes);
      if (bytes == null) {
        throw const FormatException('Could not read .res file');
      }
      text = utf8.decode(bytes, allowMalformed: true);
    }
    final clean = _cleanThemeName(_stripThemeExt(plat.baseName(sourcePath)));
    final parsed = TrackerScheme.parseRes(text, fallbackName: clean);
    final uniqueName = _uniqueUserName(parsed.name, allowOverwriteExistingUser: true);
    final scheme = uniqueName == parsed.name ? parsed : parsed.copyWith(name: uniqueName);
    final dir = plat.joinPath(userDir, 'themes');
    fs.mkdirs(dir);
    final destName = '${_safeFileStem(scheme.name)}.res';
    final dest = plat.joinPath(dir, destName);
    fs.writeAtomic(dest, utf8.encode(text));
    _user[scheme.name] = scheme;
    _userFiles[scheme.name] = destName;
    return scheme;
  }

  /// Deletes a user-saved `.yml`/`.yaml`/`.res` theme from `<userDir>/themes/` and unregisters it.
  static bool deleteUserScheme(plat.Fs fs, String userDir, String name) {
    if (!_user.containsKey(name)) {
      return false;
    }
    final dir = plat.joinPath(userDir, 'themes');
    final file = _userFiles.remove(name);
    _user.remove(name);
    if (file != null && userDir.isNotEmpty) {
      fs.delete(plat.joinPath(dir, file));
    }
    return true;
  }

  static final Set<String> _reservedNames = <String>{
    'reHLSW Bright',
    'reHLSW Dark',
    'Retro Bright',
    'Retro Dark',
    '2003 Original',
    'Custom',
    for (final s in _builtInTrackerSchemes) s.name,
  };

  static String _uniqueUserName(String raw, {bool allowOverwriteExistingUser = false}) {
    var name = _cleanThemeName(raw);
    if (_reservedNames.contains(name)) {
      name = '$name (User)';
    }
    if (!allowOverwriteExistingUser && _user.containsKey(name)) {
      var n = 2;
      while (_user.containsKey('$name ($n)')) {
        n++;
      }
      name = '$name ($n)';
    }
    return name;
  }

  static String _cleanThemeName(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[^A-Za-z0-9 _().-]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (cleaned.isEmpty) {
      return 'Imported Scheme';
    }
    return cleaned.length > 48 ? cleaned.substring(0, 48).trim() : cleaned;
  }

  static final RegExp _winReservedStem = RegExp(r'^(?:con|prn|aux|nul|com[0-9]|lpt[0-9])$', caseSensitive: false);

  static String _safeFileStem(String name) {
    var safe = name.replaceAll(RegExp(r'[^A-Za-z0-9 _-]+'), '_').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (safe.isEmpty) {
      return 'imported_scheme';
    }
    if (_winReservedStem.hasMatch(safe)) {
      safe = 'theme_$safe';
    }
    return safe;
  }

  static String _safeFileSlug(String name) {
    var slug = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');
    if (slug.isEmpty) {
      return 'custom_theme';
    }
    if (_winReservedStem.hasMatch(slug)) {
      slug = 'theme_$slug';
    }
    return slug;
  }
}

// ---------------------------------------------------------------------------
// Valve KeyValues (.res) parser
// ---------------------------------------------------------------------------

const int _maxResParseBytes = 256 * 1024;
const int _maxKvDepth = 16;
const int _maxKvTokens = 32768;
const int _maxKvEntries = 4096;

TrackerScheme _parseResImpl(String content, {String? fallbackName}) {
  if (content.length > _maxResParseBytes || utf8.encode(content).length > _maxResParseBytes) {
    throw const FormatException('Theme .res file exceeds 256 KB limit');
  }
  final root = _parseKv(content);
  final schemeNode = _findBlock(root, 'Scheme') ?? root;
  final colorsBlock = _findBlock(schemeNode, 'Colors');
  final baseBlock = _findBlock(schemeNode, 'BaseSettings');
  final bordersBlock = _findBlock(schemeNode, 'Borders');

  final colors = <String, Color>{};
  if (colorsBlock != null) {
    for (final e in colorsBlock.entries) {
      if (e.value is String) {
        final parsed = TrackerScheme.parseRgba(e.value as String);
        if (parsed != null) {
          colors[e.key] = parsed;
        }
      }
    }
  }

  final settings = <String, String>{};
  if (baseBlock != null) {
    for (final e in baseBlock.entries) {
      if (e.value is String) {
        settings[e.key] = (e.value as String).trim();
      }
    }
  }

  if (colors.isEmpty && settings.isEmpty) {
    throw const FormatException('No Scheme Colors or BaseSettings found in .res file');
  }

  Color? pick(List<String> keys) {
    for (final k in keys) {
      var cur = k;
      for (var depth = 0; depth < 4; depth++) {
        final direct = _getIgnoreCase(colors, cur);
        if (direct != null) {
          return direct;
        }
        final ref = _getIgnoreCase(settings, cur);
        if (ref == null) {
          break;
        }
        final inline = TrackerScheme.parseRgba(ref);
        if (inline != null) {
          return inline;
        }
        cur = ref.trim();
      }
    }
    return null;
  }

  // Bind standard TrackerScheme roles from Valve BaseSettings and Colors.
  final resolved = <String, Color>{...colors};
  void bind(String role, List<String> candidates) {
    if (_getIgnoreCase(resolved, role) != null) {
      return;
    }
    final hit = pick(candidates);
    if (hit != null) {
      resolved[role] = hit;
    }
  }

  bind('ControlBG', const <String>['ControlBG', 'Frame.BgColor', 'Button.BgColor', 'PropertySheet.BgColor']);
  bind('WindowBG', const <String>['WindowBG', 'Frame.BgColor', 'Frame.OutOfFocusBgColor', 'ControlBG']);
  bind('ControlDarkBG', const <String>['ControlDarkBG', 'TextEntry.BgColor', 'ListPanel.BgColor', 'ControlBG']);
  bind('ListBG', const <String>['ListBG', 'ListPanel.BgColor', 'ControlDarkBG', 'TextEntry.BgColor']);
  bind('SidebarBG', const <String>['SidebarBG', 'PropertySheet.BgColor', 'ControlBG', 'WindowBG']);
  bind('ContentBG', const <String>['ContentBG', 'PropertySheet.BgColor', 'ControlBG', 'WindowBG']);
  bind('BorderBright', const <String>['Border.Bright', 'BorderBright']);
  bind('BorderDark', const <String>['Border.Dark', 'BorderDark']);
  bind('BorderSelection', const <String>['Border.Selection', 'BorderSelection', 'ListPanel.SelectedBgColor', 'BorderBright']);
  bind('BaseText', const <String>['BaseText', 'Label.TextColor', 'ListPanel.TextColor', 'TextEntry.TextColor', 'FgColor']);
  bind('BrightBaseText', const <String>['BrightBaseText', 'Label.TextBrightColor', 'FrameTitleButton.FgColor', 'TitleText', 'White', 'BaseText']);
  bind('DimBaseText', const <String>['DimBaseText', 'Label.TextDullColor', 'BaseText']);
  bind('DimListText', const <String>['DimListText', 'ListPanel.EmptyListInfoTextColor', 'DimBaseText']);
  bind('DisabledText1', const <String>['DisabledText1', 'Label.DisabledFgColor1', 'Button.DisabledTextColor', 'DimBaseText']);
  bind('DisabledText2', const <String>['DisabledText2', 'Label.DisabledFgColor2', 'Button.DisabledTextColor2']);
  bind('BrightControlText', const <String>['BrightControlText', 'Button.TextColor', 'BrightBaseText']);
  bind('SelectionBG', const <String>['SelectionBG', 'ListPanel.SelectedBgColor', 'TextEntry.SelectedBgColor', 'Button.ArmedBgColor', 'Selection']);
  bind('SelectedText', const <String>['SelectedText', 'ListPanel.SelectedTextColor', 'TextEntry.SelectedTextColor', 'BrightBaseText']);
  bind('ButtonArmedBgColor', const <String>['Button.ArmedBgColor', 'ButtonArmedBgColor', 'Button.DepressedBgColor', 'SelectionBG']);
  bind('AccentColor', const <String>['AccentColor', 'Button.ArmedBgColor', 'Button.ArmedTextColor', 'Border.Selection', 'SelectionBG']);
  bind('LinkColor', const <String>['LinkColor', 'Button.ArmedTextColor', 'Label.TextBrightColor', 'Border.Selection', 'AccentColor']);

  if (resolved.length < 2) {
    throw const FormatException('Not enough valid RGBA colors in .res file');
  }

  // Detect dark vs light from opaque-blended ControlBG and ListBG.
  final ctrlProbe = _getIgnoreCase(resolved, 'ControlBG') ?? _getIgnoreCase(resolved, 'WindowBG') ?? resolved.values.first;
  final listProbe = _getIgnoreCase(resolved, 'ListBG') ?? _getIgnoreCase(resolved, 'ControlDarkBG') ?? ctrlProbe;
  const darkBack = Color(0xFF0A0B0E);
  final avgLum = (Color.alphaBlend(ctrlProbe, darkBack).computeLuminance() + Color.alphaBlend(listProbe, darkBack).computeLuminance()) * 0.5;
  final isDark = avgLum < 0.35;

  // Detect border style from BorderBright vs BorderDark and Borders block.
  final bBright = _getIgnoreCase(resolved, 'BorderBright');
  final bDark = _getIgnoreCase(resolved, 'BorderDark');
  var borderStyle = TrackerBorderStyle.bevel3d;
  if (bBright != null && bDark != null && _sameRgb(bBright, bDark)) {
    borderStyle = TrackerBorderStyle.wireframe1px;
  } else if (bordersBlock != null && _bordersAreWireframe(bordersBlock, resolved, settings)) {
    borderStyle = TrackerBorderStyle.wireframe1px;
  }

  final schemeName = (fallbackName ?? _stringField(schemeNode, 'Name') ?? 'Imported Scheme').trim();
  return TrackerScheme(
    name: schemeName.isEmpty ? 'Imported Scheme' : schemeName,
    isDark: isDark,
    colors: Map<String, Color>.unmodifiable(resolved),
    settings: Map<String, String>.unmodifiable(settings),
    borderStyle: borderStyle,
  );
}

Map<String, Object> _parseKv(String src) {
  final tokens = _tokenizeKv(src);
  var i = 0;
  var totalEntries = 0;

  Map<String, Object> readBlock(int depth) {
    if (depth > _maxKvDepth) {
      throw const FormatException('Maximum nesting depth exceeded in .res file');
    }
    final out = <String, Object>{};
    while (i < tokens.length) {
      final tok = tokens[i++];
      if (tok == '}') {
        break;
      }
      if (tok == '{') {
        continue;
      }
      if (i >= tokens.length) {
        break;
      }
      if (tokens[i] == '{') {
        i++;
        final child = readBlock(depth + 1);
        final existing = out[tok];
        if (existing is Map<String, Object>) {
          existing.addAll(child);
        } else {
          if (++totalEntries > _maxKvEntries) {
            throw const FormatException('Too many entries in .res file');
          }
          out[tok] = child;
        }
      } else if (tokens[i] == '}') {
        break;
      } else {
        final val = tokens[i++];
        // Skip optional Valve platform conditionals like [$WIN32] or [!$OSX].
        if (i < tokens.length && tokens[i].startsWith('[') && tokens[i].endsWith(']')) {
          i++;
        }
        if (!out.containsKey(tok) && ++totalEntries > _maxKvEntries) {
          throw const FormatException('Too many entries in .res file');
        }
        out[tok] = val;
      }
    }
    return out;
  }

  return readBlock(0);
}

List<String> _tokenizeKv(String src) {
  final out = <String>[];
  void emit(String tok) {
    if (out.length >= _maxKvTokens) {
      throw const FormatException('Too many tokens in .res file');
    }
    out.add(tok);
  }

  final n = src.length;
  var i = 0;
  // Strip UTF-8 BOM if present.
  if (n > 0 && src.codeUnitAt(0) == 0xFEFF) {
    i = 1;
  }
  while (i < n) {
    final ch = src.codeUnitAt(i);
    if (ch <= 0x20) {
      i++;
      continue;
    }
    // Line comment //
    if (ch == 0x2F && i + 1 < n && src.codeUnitAt(i + 1) == 0x2F) {
      i += 2;
      while (i < n && src.codeUnitAt(i) != 0x0A) {
        i++;
      }
      continue;
    }
    // Block comment /* ... */
    if (ch == 0x2F && i + 1 < n && src.codeUnitAt(i + 1) == 0x2A) {
      i += 2;
      while (i + 1 < n && !(src.codeUnitAt(i) == 0x2A && src.codeUnitAt(i + 1) == 0x2F)) {
        i++;
      }
      i = math.min(n, i + 2);
      continue;
    }
    if (ch == 0x7B || ch == 0x7D) {
      emit(String.fromCharCode(ch));
      i++;
      continue;
    }
    if (ch == 0x22) {
      i++;
      final sb = StringBuffer();
      while (i < n && src.codeUnitAt(i) != 0x22) {
        if (src.codeUnitAt(i) == 0x5C && i + 1 < n) {
          i++;
        }
        sb.writeCharCode(src.codeUnitAt(i));
        i++;
      }
      if (i < n && src.codeUnitAt(i) == 0x22) {
        i++;
      }
      emit(sb.toString());
      continue;
    }
    final start = i;
    while (i < n) {
      final c = src.codeUnitAt(i);
      if (c <= 0x20 || c == 0x7B || c == 0x7D || c == 0x22) {
        break;
      }
      if (c == 0x2F && i + 1 < n && (src.codeUnitAt(i + 1) == 0x2F || src.codeUnitAt(i + 1) == 0x2A)) {
        break;
      }
      i++;
    }
    emit(src.substring(start, i));
  }
  return out;
}

Map<String, Object>? _findBlock(Map<String, Object> node, String name) {
  final lower = name.toLowerCase();
  for (final e in node.entries) {
    if (e.key.toLowerCase() == lower && e.value is Map<String, Object>) {
      return e.value as Map<String, Object>;
    }
  }
  return null;
}

String? _stringField(Map<String, Object> node, String name) {
  final lower = name.toLowerCase();
  for (final e in node.entries) {
    if (e.key.toLowerCase() == lower && e.value is String) {
      return e.value as String;
    }
  }
  return null;
}

bool _bordersAreWireframe(Map<String, Object> borders, Map<String, Color> colors, Map<String, String> settings) {
  final base = _findBlock(borders, 'BaseBorder') ?? _findBlock(borders, 'ButtonBorder') ?? _findBlock(borders, 'FrameBorder');
  if (base == null) {
    return false;
  }
  String? sideColor(String side) {
    final s = _findBlock(base, side);
    if (s == null) {
      return null;
    }
    final one = _findBlock(s, '1');
    return one == null ? null : _stringField(one, 'color');
  }

  final left = sideColor('Left');
  final right = sideColor('Right');
  if (left == null || right == null) {
    return false;
  }
  if (left.toLowerCase() == right.toLowerCase()) {
    return true;
  }
  Color? resolveRef(String k) {
    final direct = _getIgnoreCase(colors, k);
    if (direct != null) {
      return direct;
    }
    final ref = _getIgnoreCase(settings, k);
    return ref == null ? null : (TrackerScheme.parseRgba(ref) ?? _getIgnoreCase(colors, ref));
  }

  final lc = resolveRef(left);
  final rc = resolveRef(right);
  return lc != null && rc != null && _sameRgb(lc, rc);
}
