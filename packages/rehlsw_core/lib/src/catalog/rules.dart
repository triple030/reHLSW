/// The rule language of the game files (01-game-catalog rules): a rule is a map of fact to pattern,
/// a list of rules matches when any does, fields ending Min/Max compare numbers.
library;

import '../common/text.dart';

final RegExp _literalWordRx = RegExp(r'^[A-Za-z0-9_-]+$');

class _NumCheck {
  const _NumCheck(this.field, this.bound, this.isMin);
  final String field;
  final double bound;
  final bool isMin;
}

class _RxCheck {
  const _RxCheck(this.field, this.rx, this.literalLower);
  final String field;
  final RegExp? rx;
  final String? literalLower;
}

class _CompiledNameEntry {
  _CompiledNameEntry({
    required this.when,
    required this.template,
    required this.hasDollar,
    required this.hasBrace,
    required this.isSimpleMap,
    required this.hasFolder,
    required this.exactFolderLower,
    required this.folderRx,
    required this.numChecks,
    required this.nonFolderChecks,
    required this.firstGroupField,
    required this.firstGroupRx,
    required this.hasNameCheck,
    required this.protoMin,
    required this.protoMax,
  });

  final Object? when;
  final String template;
  final bool hasDollar;
  final bool hasBrace;
  final bool isSimpleMap;
  final bool hasFolder;
  final String? exactFolderLower;
  final RegExp? folderRx;
  final List<_NumCheck> numChecks;
  final List<_RxCheck> nonFolderChecks;
  final String? firstGroupField;
  final RegExp? firstGroupRx;
  final bool hasNameCheck;
  final double? protoMin;
  final double? protoMax;

  bool matchesFolderLower(String folderLower) {
    if (!isSimpleMap) return true;
    if (!hasFolder) return true;
    if (exactFolderLower != null) return exactFolderLower == folderLower;
    final r = folderRx;
    return r != null && r.hasMatch(folderLower);
  }
}

class _NameRulesIndex {
  _NameRulesIndex(List<dynamic> entries) {
    for (final e in entries) {
      if (e is! Map || !e.containsKey('when') || !e.containsKey('name')) continue;
      final when = e['when'];
      final tpl = Rules._text(e['name']);
      final hasDollar = tpl.contains(r'$');
      final hasBrace = tpl.contains('{');
      if (when is Map) {
        var hasFolder = false;
        String? exactFolderLower;
        RegExp? folderRx;
        final numChecks = <_NumCheck>[];
        final nonFolderChecks = <_RxCheck>[];
        String? firstGroupField;
        RegExp? firstGroupRx;
        var hasNameCheck = false;
        double? protoMin;
        double? protoMax;
        var valid = true;
        for (final f in when.entries) {
          final name = f.key as String;
          if (name == 'modeFrom') continue;
          final isMin = name.endsWith('Min');
          final isMax = name.endsWith('Max');
          if (isMin || isMax) {
            final field = name.substring(0, name.length - 3);
            final b = tryDouble(Rules._text(f.value));
            if (b == null) {
              valid = false;
              break;
            }
            numChecks.add(_NumCheck(field, b, isMin));
            if (field == 'proto') {
              if (isMin) {
                protoMin = protoMin == null || b > protoMin ? b : protoMin;
              } else {
                protoMax = protoMax == null || b < protoMax ? b : protoMax;
              }
            }
          } else {
            final pat = Rules._text(f.value);
            final r = Rules.rx(pat);
            final lit = _literalWordRx.hasMatch(pat) ? pat.toLowerCase() : null;
            if (firstGroupField == null) {
              firstGroupField = name;
              firstGroupRx = r;
            }
            if (name == 'folder') {
              hasFolder = true;
              exactFolderLower = lit;
              folderRx = r;
            } else {
              if (name == 'name') hasNameCheck = true;
              nonFolderChecks.add(_RxCheck(name, r, lit));
            }
          }
        }
        if (!valid) continue;
        all.add(_CompiledNameEntry(
          when: when,
          template: tpl,
          hasDollar: hasDollar,
          hasBrace: hasBrace,
          isSimpleMap: true,
          hasFolder: hasFolder,
          exactFolderLower: exactFolderLower,
          folderRx: folderRx,
          numChecks: numChecks,
          nonFolderChecks: nonFolderChecks,
          firstGroupField: firstGroupField,
          firstGroupRx: firstGroupRx,
          hasNameCheck: hasNameCheck,
          protoMin: protoMin,
          protoMax: protoMax,
        ));
      } else {
        all.add(_CompiledNameEntry(
          when: when,
          template: tpl,
          hasDollar: hasDollar,
          hasBrace: hasBrace,
          isSimpleMap: false,
          hasFolder: false,
          exactFolderLower: null,
          folderRx: null,
          numChecks: const <_NumCheck>[],
          nonFolderChecks: const <_RxCheck>[],
          firstGroupField: null,
          firstGroupRx: null,
          hasNameCheck: true,
          protoMin: null,
          protoMax: null,
        ));
      }
    }
  }

  final List<_CompiledNameEntry> all = <_CompiledNameEntry>[];
  final Map<String, List<_CompiledNameEntry>> _byFolder = <String, List<_CompiledNameEntry>>{};

  List<_CompiledNameEntry> candidatesForFolder(String folderLower) {
    final hit = _byFolder[folderLower];
    if (hit != null) return hit;
    if (_byFolder.length >= 512) _byFolder.clear();
    final list = <_CompiledNameEntry>[
      for (var i = 0; i < all.length; i++)
        if (all[i].matchesFolderLower(folderLower)) all[i],
    ];
    return _byFolder[folderLower] = list.isEmpty ? const <_CompiledNameEntry>[] : list;
  }
}

abstract final class Rules {
  static final Map<String, RegExp?> _cache = {};
  static final Expando<_NameRulesIndex> _nameIndex = Expando<_NameRulesIndex>();

  static _NameRulesIndex _indexOf(List<dynamic> entries) => _nameIndex[entries] ??= _NameRulesIndex(entries);

  /// True when any `names:` entry matching [folderLower] and [proto] inspects the `name` fact.
  static bool folderNeedsName(Object? entries, String folderLower, int proto) {
    if (entries is! List) return false;
    final candidates = _indexOf(entries).candidatesForFolder(folderLower);
    for (var i = 0; i < candidates.length; i++) {
      final c = candidates[i];
      if (!c.hasNameCheck) continue;
      if (proto > 0) {
        if (c.protoMin != null && proto < c.protoMin!) continue;
        if (c.protoMax != null && proto > c.protoMax!) continue;
      }
      return true;
    }
    return false;
  }

  static const int maxPatternLength = 256;
  static const int _maxGroupDepth = 16;

  static (int end, bool repeats)? _braceQuantifier(String p, int i) {
    if (i >= p.length || p.codeUnitAt(i) != 0x7B) return null;
    var j = i + 1;
    final startMin = j;
    while (j < p.length && p.codeUnitAt(j) >= 0x30 && p.codeUnitAt(j) <= 0x39) {
      j++;
    }
    if (j == startMin || j >= p.length) return null;
    final min = int.tryParse(p.substring(startMin, j));
    if (min == null) return null;
    if (p.codeUnitAt(j) == 0x7D) return (j + 1, min > 1);
    if (p.codeUnitAt(j) != 0x2C) return null;
    j++;
    final startMax = j;
    while (j < p.length && p.codeUnitAt(j) >= 0x30 && p.codeUnitAt(j) <= 0x39) {
      j++;
    }
    if (j >= p.length || p.codeUnitAt(j) != 0x7D) return null;
    if (j == startMax) return (j + 1, true);
    final max = int.tryParse(p.substring(startMax, j));
    if (max == null) return null;
    return (j + 1, max > 1);
  }

  /// True when a group containing a quantifier is itself repeated, or group nesting exceeds [_maxGroupDepth].
  static bool _hasNestedQuantifier(String p) {
    final stack = <bool>[];
    var inClass = false;
    var i = 0;
    while (i < p.length) {
      final c = p.codeUnitAt(i);
      if (c == 0x5C) {
        i += 2;
        continue;
      }
      if (inClass) {
        if (c == 0x5D) inClass = false;
        i++;
        continue;
      }
      if (c == 0x5B) {
        inClass = true;
        i++;
        if (i < p.length && p.codeUnitAt(i) == 0x5E) i++;
        if (i < p.length && p.codeUnitAt(i) == 0x5D) i++;
        continue;
      }
      if (c == 0x28) {
        if (stack.length >= _maxGroupDepth) return true;
        stack.add(false);
        i++;
        continue;
      }
      if (c == 0x29) {
        final innerHasQ = stack.isNotEmpty ? stack.removeLast() : false;
        if (innerHasQ && stack.isNotEmpty) {
          stack[stack.length - 1] = true;
        }
        i++;
        if (i < p.length) {
          final next = p.codeUnitAt(i);
          var groupRepeats = false;
          if (next == 0x2A || next == 0x2B) {
            groupRepeats = true;
            i++;
            if (i < p.length && p.codeUnitAt(i) == 0x3F) i++;
          } else if (next == 0x7B) {
            final q = _braceQuantifier(p, i);
            if (q != null) {
              groupRepeats = q.$2;
              i = q.$1;
              if (i < p.length && p.codeUnitAt(i) == 0x3F) i++;
            }
          }
          if (groupRepeats) {
            if (innerHasQ) return true;
            if (stack.isNotEmpty) stack[stack.length - 1] = true;
          }
        }
        continue;
      }
      if (c == 0x2A || c == 0x2B) {
        if (stack.isNotEmpty) stack[stack.length - 1] = true;
        i++;
        if (i < p.length && p.codeUnitAt(i) == 0x3F) i++;
        continue;
      }
      if (c == 0x7B) {
        final q = _braceQuantifier(p, i);
        if (q != null) {
          if (q.$2 && stack.isNotEmpty) stack[stack.length - 1] = true;
          i = q.$1;
          if (i < p.length && p.codeUnitAt(i) == 0x3F) i++;
          continue;
        }
      }
      i++;
    }
    return false;
  }

  /// The whole value pattern, case blind; null for a broken, overlong, or backtracking-unsafe pattern (it never matches).
  static RegExp? rx(String pattern) {
    if (pattern.length > maxPatternLength) return null;
    if (_cache.containsKey(pattern)) return _cache[pattern];
    if (_cache.length > 500) _cache.clear();
    RegExp? r;
    try {
      // patterns are case blind already; the inline flag of .NET patterns is not Dart syntax
      final p = pattern.startsWith('(?i)') ? pattern.substring(4) : pattern;
      if (!_hasNestedQuantifier(p)) {
        r = RegExp('^(?:$p)\$', caseSensitive: false);
        r.hasMatch('');
      }
    } on FormatException {
      r = null;
    }
    _cache[pattern] = r;
    return r;
  }

  static String _text(Object? v) => v is String ? v : (v?.toString() ?? '');

  static bool matches(Object? rule, Map<String, String>? facts) {
    if (facts == null) return false;
    if (rule is List) return rule.any((r) => matches(r, facts));
    if (rule is! Map) return false;
    for (final e in rule.entries) {
      final name = e.key as String;
      if (name == 'modeFrom') continue;
      final min = name.endsWith('Min'), max = name.endsWith('Max');
      final field = min || max ? name.substring(0, name.length - 3) : name;
      final have = facts[field];
      if (have == null) return false;
      if (min || max) {
        final a = tryDouble(have), b = tryDouble(_text(e.value));
        if (a == null || b == null || (min ? a < b : a > b)) return false;
      } else {
        final r = rx(_text(e.value));
        if (r == null || !r.hasMatch(have)) return false;
      }
    }
    return true;
  }

  /// The mode of a matching rule with "modeFrom": the fact it names; null when none matches.
  static String? modeFrom(Object? match, Map<String, String>? facts) {
    if (facts == null) return null;
    final list = match is List ? match : [match];
    for (final r in list) {
      if (r is Map && r.containsKey('modeFrom') && matches(r, facts)) {
        final v = facts[_text(r['modeFrom'])];
        if (v != null) return v;
      }
    }
    return null;
  }

  static bool _matchesCompiled(_CompiledNameEntry c, Map<String, String> facts, {required bool folderMatched}) {
    if (!c.isSimpleMap) return matches(c.when, facts);
    if (c.hasFolder && !folderMatched) {
      final have = facts['folder'];
      if (have == null || !c.matchesFolderLower(have.toLowerCase())) return false;
    }
    for (var i = 0; i < c.numChecks.length; i++) {
      final nc = c.numChecks[i];
      final have = facts[nc.field];
      if (have == null) return false;
      final a = tryDouble(have);
      if (a == null || (nc.isMin ? a < nc.bound : a > nc.bound)) return false;
    }
    for (var i = 0; i < c.nonFolderChecks.length; i++) {
      final rc = c.nonFolderChecks[i];
      final have = facts[rc.field];
      if (have == null) return false;
      if (rc.literalLower != null) {
        if (have.length != rc.literalLower!.length || have.toLowerCase() != rc.literalLower) return false;
      } else {
        final r = rc.rx;
        if (r == null || !r.hasMatch(have)) return false;
      }
    }
    return true;
  }

  /// "names:" entries: the first whose "when" matches gives its name; $1.. are groups of the first pattern, {fact} the fact.
  static String? name(Object? entries, Map<String, String> facts) {
    if (entries is! List) return null;
    final idx = _indexOf(entries);
    final folder = facts['folder'];
    final folderMatched = folder != null;
    final candidates = folderMatched ? idx.candidatesForFolder(folder.toLowerCase()) : idx.all;
    for (var i = 0; i < candidates.length; i++) {
      final c = candidates[i];
      if (!_matchesCompiled(c, facts, folderMatched: folderMatched)) continue;
      var t = c.template;
      if (c.hasDollar && c.firstGroupField != null && c.firstGroupRx != null) {
        final have = facts[c.firstGroupField!];
        if (have != null) {
          final m = c.firstGroupRx!.firstMatch(have);
          if (m != null && m.groupCount > 0) {
            for (var g = m.groupCount; g >= 1; g--) {
              t = t.replaceAll('\$$g', m.group(g) ?? '');
            }
          }
        }
      }
      if (c.hasBrace) {
        for (final kv in facts.entries) {
          t = t.replaceAll('{${kv.key}}', kv.value);
        }
      }
      return t;
    }
    return null;
  }
}
