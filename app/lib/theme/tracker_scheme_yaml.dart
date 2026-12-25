part of 'tracker_scheme.dart';

/// Hex `#RRGGBBAA` formatting and bounded YAML serialization/parsing for [TrackerScheme].
String _formatHexRgbaImpl(Color c) {
  final argb = c.toARGB32();
  final r = (argb >>> 16) & 0xFF;
  final g = (argb >>> 8) & 0xFF;
  final b = argb & 0xFF;
  final a = (argb >>> 24) & 0xFF;
  String h(int v) => v.toRadixString(16).toUpperCase().padLeft(2, '0');
  return '#${h(r)}${h(g)}${h(b)}${h(a)}';
}

String _formatHexRgbImpl(Color c) {
  final argb = c.toARGB32();
  final r = (argb >>> 16) & 0xFF;
  final g = (argb >>> 8) & 0xFF;
  final b = argb & 0xFF;
  String h(int v) => v.toRadixString(16).toUpperCase().padLeft(2, '0');
  return '#${h(r)}${h(g)}${h(b)}';
}

/// Parses `#RRGGBB` or `#RRGGBBAA` (CSS/YAML order: red, green, blue, alpha).
Color? _parseHexRgbaImpl(String raw) {
  var s = raw.trim();
  if (s.startsWith('#')) {
    s = s.substring(1);
  }
  if (s.length == 6) {
    final rgb = int.tryParse(s, radix: 16);
    if (rgb == null) {
      return null;
    }
    return Color(0xFF000000 | rgb);
  }
  if (s.length == 8) {
    final r = int.tryParse(s.substring(0, 2), radix: 16);
    final g = int.tryParse(s.substring(2, 4), radix: 16);
    final b = int.tryParse(s.substring(4, 6), radix: 16);
    final a = int.tryParse(s.substring(6, 8), radix: 16);
    if (r == null || g == null || b == null || a == null) {
      return null;
    }
    return Color.fromARGB(a, r, g, b);
  }
  return null;
}

Color? _parseYamlColor(String raw) {
  final s = raw.trim();
  if (s.isEmpty) {
    return null;
  }
  if (s.startsWith('#')) {
    return _parseHexRgbaImpl(s);
  }
  return TrackerScheme.parseRgba(s);
}

String _yamlScalar(String raw) {
  final clean = raw.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
  if (clean.isEmpty) {
    return '""';
  }
  final needsQuote = clean.startsWith('#') ||
      clean.startsWith('-') ||
      clean.startsWith('"') ||
      clean.startsWith("'") ||
      clean.contains(':') ||
      clean.contains('#');
  if (!needsQuote) {
    return clean;
  }
  return '"${clean.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';
}

String _unquoteYaml(String raw) {
  var s = raw.trim();
  if (s.length >= 2 && s.startsWith('"') && s.endsWith('"')) {
    s = s.substring(1, s.length - 1);
    return s.replaceAll(r'\"', '"').replaceAll(r'\\', r'\');
  }
  if (s.length >= 2 && s.startsWith("'") && s.endsWith("'")) {
    return s.substring(1, s.length - 1).replaceAll("''", "'");
  }
  final comment = s.indexOf(' #');
  if (comment >= 0) {
    s = s.substring(0, comment).trim();
  }
  return s;
}

String _borderStyleName(TrackerBorderStyle style) => switch (style) {
  TrackerBorderStyle.bevel3d => 'bevel3d',
  TrackerBorderStyle.wireframe1px => 'wireframe1px',
  TrackerBorderStyle.subtle => 'subtle',
};

TrackerBorderStyle? _parseBorderStyle(String raw) => switch (raw.trim().toLowerCase()) {
  'bevel3d' || 'bevel' || '3d' => TrackerBorderStyle.bevel3d,
  'wireframe1px' || 'wireframe' || '1px' => TrackerBorderStyle.wireframe1px,
  'subtle' || 'hairline' => TrackerBorderStyle.subtle,
  _ => null,
};

String _toYamlImpl(TrackerScheme scheme) {
  final sb = StringBuffer()
    ..writeln('name: ${_yamlScalar(scheme.name)}')
    ..writeln('dark: ${scheme.isDark ? 'true' : 'false'}')
    ..writeln('border_style: ${_borderStyleName(scheme.borderStyle)}');
  if (scheme.backingColor != null) {
    sb.writeln('backing_color: "${_formatHexRgbaImpl(scheme.backingColor!)}"');
  }
  sb.writeln('colors:');
  for (final e in scheme.colors.entries) {
    sb.writeln('  ${e.key}: "${_formatHexRgbaImpl(e.value)}"');
  }
  return sb.toString();
}

TrackerScheme _parseYamlImpl(String content, {String? fallbackName}) {
  var src = content;
  if (src.isNotEmpty && src.codeUnitAt(0) == 0xFEFF) {
    src = src.substring(1);
  }
  final lines = src.split(RegExp(r'\r?\n'));
  if (lines.length > 512) {
    throw const FormatException('Theme YAML file has too many lines');
  }

  String? parsedName;
  bool? parsedDark;
  TrackerBorderStyle? parsedBorder;
  Color? parsedBacking;
  final colors = <String, Color>{};
  var inColors = false;

  for (final rawLine in lines) {
    final trimmed = rawLine.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#')) {
      continue;
    }
    final indent = rawLine.length - rawLine.trimLeft().length;
    if (indent == 0) {
      inColors = false;
    }
    final colon = trimmed.indexOf(':');
    if (colon <= 0) {
      continue;
    }
    final key = trimmed.substring(0, colon).trim();
    final valRaw = trimmed.substring(colon + 1).trim();

    if (!inColors) {
      switch (key.toLowerCase()) {
        case 'name':
          final v = _unquoteYaml(valRaw);
          if (v.isNotEmpty) {
            parsedName = v;
          }
        case 'dark':
          final v = _unquoteYaml(valRaw).toLowerCase();
          if (v == 'true' || v == 'yes' || v == '1') {
            parsedDark = true;
          } else if (v == 'false' || v == 'no' || v == '0') {
            parsedDark = false;
          }
        case 'border_style':
        case 'borderstyle':
          parsedBorder = _parseBorderStyle(_unquoteYaml(valRaw));
        case 'backing_color':
        case 'backingcolor':
          parsedBacking = _parseYamlColor(_unquoteYaml(valRaw));
        case 'colors':
          inColors = true;
      }
    } else if (indent > 0) {
      final col = _parseYamlColor(_unquoteYaml(valRaw));
      if (col != null && key.isNotEmpty && key.length <= 64) {
        colors[key] = col;
      }
    }
  }

  if (colors.length < 2) {
    throw const FormatException('Not enough valid colors in theme YAML');
  }

  final ctrl = _getIgnoreCase(colors, 'ControlBG') ?? _getIgnoreCase(colors, 'WindowBG') ?? colors.values.first;
  final list = _getIgnoreCase(colors, 'ListBG') ?? _getIgnoreCase(colors, 'ControlDarkBG') ?? ctrl;
  final avgLum = (ctrl.withValues(alpha: 1.0).computeLuminance() + list.withValues(alpha: 1.0).computeLuminance()) * 0.5;
  final isDark = parsedDark ?? (avgLum < 0.35);

  final bBright = _getIgnoreCase(colors, 'BorderBright');
  final bDark = _getIgnoreCase(colors, 'BorderDark');
  final borderStyle = parsedBorder ??
      ((bBright != null && bDark != null && _sameRgb(bBright, bDark))
          ? TrackerBorderStyle.wireframe1px
          : TrackerBorderStyle.bevel3d);

  final resolvedName = (parsedName ?? fallbackName ?? 'Custom Theme').trim();
  return TrackerScheme(
    name: resolvedName.isEmpty ? 'Custom Theme' : resolvedName,
    isDark: isDark,
    colors: Map<String, Color>.unmodifiable(colors),
    borderStyle: borderStyle,
    backingColor: parsedBacking,
  );
}
