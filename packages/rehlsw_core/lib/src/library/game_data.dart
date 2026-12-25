/// Declarative game-data requirements, local install discovery, and safe folder validation
/// for open-source clients that require original commercial game files.
library;

import '../catalog/fields.dart';
import '../catalog/yaml.dart';
import 'library_download.dart' show safeRelative;
import 'library_entry.dart';
import 'library_fs.dart';
import 'library_manifests.dart';

const int _maxDataGames = 16;
const int _maxDataRequire = 16;
const int _maxDataCopy = 16;
const int _maxDataSkip = 24;
const int _maxDataSubdirs = 8;

final RegExp _dataKeyRx = RegExp(r'^[A-Za-z0-9_\-]{1,30}$');
final RegExp _dataIntoRx = RegExp(r'^[A-Za-z0-9_.\-/]{1,60}/$');
final RegExp _dataGlobNameRx = RegExp(r'^[A-Za-z0-9._\-*]{1,80}$');
final RegExp _soVersionedRx = RegExp(r'\.so(\.[0-9]+)+$');

/// Native executable and library extensions never copied from commercial game folders
/// into an open-source engine install.
const Set<String> gameDataBlockedExtensions = <String>{
  '.exe',
  '.dll',
  '.so',
  '.dylib',
  '.bat',
  '.cmd',
  '.ps1',
  '.vbs',
  '.msi',
  '.sh',
  '.appimage',
};

/// Declarative spec attached to a [ClientManifest] describing which original game files
/// can optionally be copied from an existing local folder during installation.
class GameDataSpec {
  const GameDataSpec({
    this.label = '',
    this.games = const <String>[],
    this.requireAll = const <String>[],
    this.requireAny = const <String>[],
    this.copy = const <String>[],
    this.skip = const <String>[],
    this.subdirs = const <String>[],
    this.into = '',
  });

  final String label;
  final List<String> games;
  final List<String> requireAll;
  final List<String> requireAny;
  final List<String> copy;
  final List<String> skip;
  final List<String> subdirs;

  /// Optional destination subfolder inside the install target (empty or ending with `/`).
  final String into;

  bool get hasRequirements => requireAll.isNotEmpty || requireAny.isNotEmpty;

  /// Short human-readable list of required marker files for hints and status lines.
  String requirementSummary() {
    if (requireAll.isNotEmpty) {
      return requireAll.join(', ');
    }
    if (requireAny.isEmpty) {
      return '';
    }
    final head = requireAny.take(3).join(', ');
    return requireAny.length > 3 ? '$head, ...' : head;
  }
}

/// Result of validating a user-selected or auto-detected source folder against a [GameDataSpec].
class GameDataCheck {
  const GameDataCheck({
    required this.valid,
    this.resolvedRoot = '',
    this.mappedPrefix = '',
    this.found = const <String>[],
    this.missing = const <String>[],
    this.error = '',
  });

  final bool valid;

  /// The actual directory on disk from which copy rules are resolved.
  final String resolvedRoot;

  /// Non-empty (ending with `/`) when the user picked a direct single-prefix subfolder
  /// (for example `.../baseq3` containing `pak0.pk3` directly), so files are read from
  /// [resolvedRoot] and written under `<into><mappedPrefix>`.
  final String mappedPrefix;

  /// Matched marker file paths.
  final List<String> found;

  /// Missing required marker file paths.
  final List<String> missing;

  /// Human-readable reason when [valid] is false.
  final String error;
}

/// One locally installed game folder discovered in [Library] that satisfies a [GameDataSpec].
class GameDataCandidate {
  const GameDataCandidate({
    required this.label,
    required this.path,
    required this.check,
    this.entryId = '',
  });

  final String label;
  final String path;
  final GameDataCheck check;
  final String entryId;
}

/// Merges a file-level `game-data` map with a per-client override map (client keys win).
YMap mergeGameDataMaps(YMap base, YMap over) {
  final out = YMap(over.line, over.col);
  for (final e in base.items) {
    out.items.add(e);
  }
  for (final e in over.items) {
    out.items.removeWhere((x) => x.key == e.key);
    out.items.add(e);
  }
  return out;
}

bool _copyRuleOk(String s) {
  if (s.isEmpty || s.length > 120 || s.startsWith('/') || s.contains(r'\') || s.contains('..') || s.contains(':')) {
    return false;
  }
  if (s.endsWith('/')) {
    return safeRelative(s.substring(0, s.length - 1));
  }
  if (!s.contains('*')) {
    return safeRelative(s);
  }
  if (s.contains('**')) {
    return false;
  }
  final parts = s.split('/');
  for (final dir in parts.take(parts.length - 1)) {
    if (!safeRelative(dir)) {
      return false;
    }
  }
  return _dataGlobNameRx.hasMatch(parts.last) && parts.last.replaceAll('.', '').isNotEmpty;
}

bool _skipRuleOk(String s) => _copyRuleOk(s);

List<String> _scalarList(YMap m, String key) {
  final n = m.get(key);
  if (n == null) {
    return const <String>[];
  }
  if (n is! YList) {
    throw ManifestError('game-data.$key must be a list.');
  }
  return <String>[for (final x in n.items.whereType<YScalar>()) x.value.trim()];
}

String _scalar(YMap m, String key) {
  final n = m.get(key);
  return n is YScalar ? n.value.trim() : '';
}

/// Parses and validates a `game-data` YAML map for [os] (`windows` or `linux`).
GameDataSpec parseGameDataSpec(YMap m, String os) {
  final rawLabel = _scalar(m, 'label');
  final label = rawLabel.length > 90 ? rawLabel.substring(0, 90) : rawLabel;

  final games = <String>[
    for (final g in _scalarList(m, 'games'))
      if (g.isNotEmpty) GameKeys.norm(g),
  ];
  if (games.length > _maxDataGames || games.any((g) => !_dataKeyRx.hasMatch(g))) {
    throw const ManifestError('game-data.games is not valid.');
  }

  final reqAll = _scalarList(m, 'require-all');
  if (reqAll.length > _maxDataRequire || reqAll.any((p) => !safeRelative(p))) {
    throw const ManifestError('game-data.require-all is not valid.');
  }

  final reqAny = _scalarList(m, 'require-any');
  if (reqAny.length > _maxDataRequire || reqAny.any((p) => !safeRelative(p))) {
    throw const ManifestError('game-data.require-any is not valid.');
  }

  final copy = _scalarList(m, 'copy');
  if (copy.isEmpty || copy.length > _maxDataCopy || copy.any((p) => !_copyRuleOk(p))) {
    throw const ManifestError('game-data.copy is not valid.');
  }

  final skip = _scalarList(m, 'skip');
  if (skip.length > _maxDataSkip || skip.any((p) => !_skipRuleOk(p))) {
    throw const ManifestError('game-data.skip is not valid.');
  }

  final subdirs = _scalarList(m, 'subdirs');
  if (subdirs.length > _maxDataSubdirs || subdirs.any((p) => !safeRelative(p))) {
    throw const ManifestError('game-data.subdirs is not valid.');
  }

  final into = os != 'windows' && _scalar(m, 'into-$os').isNotEmpty ? _scalar(m, 'into-$os') : _scalar(m, 'into');
  if (into.isNotEmpty && (!_dataIntoRx.hasMatch(into) || into.contains('..') || into.startsWith('/'))) {
    throw const ManifestError('game-data.into is not a folder path.');
  }

  if (reqAll.isEmpty && reqAny.isEmpty) {
    throw const ManifestError('game-data needs require-all or require-any.');
  }

  return GameDataSpec(
    label: label,
    games: games,
    requireAll: reqAll,
    requireAny: reqAny,
    copy: copy,
    skip: skip,
    subdirs: subdirs,
    into: into,
  );
}

/// Resolves [relDir] under [baseDir] case-insensitively on any [LibFs].
String? resolveDirCI(LibFs fs, String baseDir, String relDir) {
  final clean = relDir.replaceAll(r'\', '/').replaceFirst(RegExp(r'^/+'), '').replaceFirst(RegExp(r'/+$'), '');
  if (clean.isEmpty) {
    return fs.dirExists(baseDir) ? baseDir : null;
  }
  final direct = pjoin(baseDir, clean);
  if (fs.dirExists(direct)) {
    return direct;
  }
  var cur = baseDir;
  for (final seg in clean.split('/')) {
    if (seg.isEmpty) {
      continue;
    }
    final want = seg.toLowerCase();
    String? hit;
    for (final d in fs.dirs(cur)) {
      if (d.toLowerCase() == want) {
        hit = d;
        break;
      }
    }
    if (hit == null) {
      return null;
    }
    cur = pjoin(cur, hit);
  }
  return fs.dirExists(cur) ? cur : null;
}

/// Resolves [relPath] under [baseDir] case-insensitively on any [LibFs].
String? resolveFileCI(LibFs fs, String baseDir, String relPath) {
  final clean = relPath.replaceAll(r'\', '/').replaceFirst(RegExp(r'^/+'), '');
  if (clean.isEmpty) {
    return null;
  }
  final direct = pjoin(baseDir, clean);
  if (fs.exists(direct)) {
    return direct;
  }
  final parts = clean.split('/');
  var cur = baseDir;
  for (final seg in parts.take(parts.length - 1)) {
    final want = seg.toLowerCase();
    String? hit;
    for (final d in fs.dirs(cur)) {
      if (d.toLowerCase() == want) {
        hit = d;
        break;
      }
    }
    if (hit == null) {
      return null;
    }
    cur = pjoin(cur, hit);
  }
  final wantFile = parts.last.toLowerCase();
  for (final f in fs.files(cur)) {
    if (f.toLowerCase() == wantFile) {
      return pjoin(cur, f);
    }
  }
  return null;
}

final RegExp _driveOnlyRx = RegExp(r'^[A-Za-z]:$');

/// [p] without its trailing separators. A drive root keeps one (`D:\`): `D:` alone is no full path.
String _trimSlash(String p) {
  final t = p.replaceFirst(RegExp(r'[/\\]+$'), '');
  return t.length < p.length && _driveOnlyRx.hasMatch(t) ? p.substring(0, 3) : t;
}

/// A path for comparing two folders: as [pnorm], but a Unix path keeps its case (`/games/HL` and `/games/hl` are two
/// folders there), while a drive or UNC path is compared without case.
String _folderKey(String p) {
  var s = p.replaceAll(r'\', '/');
  while (s.length > 1 && s.endsWith('/')) {
    s = s.substring(0, s.length - 1);
  }
  return s.startsWith('/') && !s.startsWith('//') ? s : s.toLowerCase();
}

/// Resolves realPath even when the leaf directory of [path] does not exist yet
/// (by resolving the nearest existing ancestor and re-appending remaining segments).
String _realizePath(LibFs fs, String path) {
  final trimmed = _trimSlash(path);
  if (trimmed.isEmpty) {
    return '';
  }
  if (fs.dirExists(trimmed) || fs.exists(trimmed)) {
    return _trimSlash(fs.realPath(trimmed));
  }
  final tail = <String>[];
  var cur = trimmed;
  for (var i = 0; i < 32; i++) {
    final parent = pdir(cur);
    if (parent.isEmpty || parent == cur) {
      break;
    }
    tail.add(pname(cur));
    cur = _trimSlash(parent);
    if (fs.dirExists(cur)) {
      var res = _trimSlash(fs.realPath(cur));
      for (final seg in tail.reversed) {
        res = pjoin(res, seg);
      }
      return _trimSlash(res);
    }
  }
  return trimmed;
}

/// True when [a] and [b] refer to the same folder or either is nested inside the other,
/// checking both normalized paths and [LibFs.realPath]. Unix paths are compared with their case,
/// drive and UNC paths without it.
bool pathsOverlap(LibFs fs, String a, String b) {
  final ta = _trimSlash(a.trim());
  final tb = _trimSlash(b.trim());
  if (ta.isEmpty || tb.isEmpty) {
    return false;
  }
  bool sameOrInside(String x, String y) {
    final nx = _folderKey(x);
    final ny = _folderKey(y);
    return nx == ny || '$nx/'.startsWith('$ny/') || '$ny/'.startsWith('$nx/');
  }

  final ra = _realizePath(fs, ta);
  final rb = _realizePath(fs, tb);
  return sameOrInside(ta, tb) || sameOrInside(ta, rb) || sameOrInside(ra, tb) || sameOrInside(ra, rb);
}

/// Single shared top-level directory prefix of [paths] (ending with `/`), or null if none or multiple.
String? _singleTopDirPrefix(List<String> paths) {
  String? prefix;
  for (final p in paths) {
    final slash = p.indexOf('/');
    if (slash <= 0) {
      return null;
    }
    final top = p.substring(0, slash);
    if (prefix == null) {
      prefix = top;
    } else if (prefix.toLowerCase() != top.toLowerCase()) {
      return null;
    }
  }
  return prefix == null ? null : '$prefix/';
}

Set<String> _topDirPrefixes(GameDataSpec spec) {
  final out = <String>{};
  for (final p in <String>[...spec.requireAll, ...spec.requireAny, ...spec.copy]) {
    final slash = p.indexOf('/');
    if (slash > 0) {
      out.add(p.substring(0, slash).toLowerCase());
    }
  }
  for (final s in spec.subdirs) {
    final slash = s.indexOf('/');
    out.add((slash > 0 ? s.substring(0, slash) : s).toLowerCase());
  }
  return out;
}

({bool ok, List<String> found, List<String> missing}) _checkAt(
  LibFs fs,
  GameDataSpec spec,
  String dir, {
  String stripPrefix = '',
}) {
  final stripLower = stripPrefix.toLowerCase();
  String rel(String p) => stripLower.isNotEmpty && p.toLowerCase().startsWith(stripLower) ? p.substring(stripPrefix.length) : p;

  final found = <String>[];
  final missing = <String>[];

  for (final r in spec.requireAll) {
    final hit = resolveFileCI(fs, dir, rel(r));
    if (hit != null) {
      found.add(r);
    } else {
      missing.add(r);
    }
  }

  var anyOk = spec.requireAny.isEmpty;
  if (spec.requireAny.isNotEmpty) {
    for (final r in spec.requireAny) {
      final hit = resolveFileCI(fs, dir, rel(r));
      if (hit != null) {
        anyOk = true;
        if (found.length < 4) {
          found.add(pname(hit));
        }
      }
    }
  }

  return (ok: missing.isEmpty && anyOk, found: found, missing: missing);
}

/// Validates [rawPath] as a game-data source folder for [spec], smartly resolving
/// direct mod/data subfolders (such as `.../Half-Life/cstrike` or `.../baseq3`) and
/// configured child folders (such as `GameData` or `rerelease`), and rejecting self/nested overlaps with [target].
/// A drive root (`D:\`) is a folder like any other; a chosen folder that is a link is read where it leads to.
GameDataCheck validateGameDataSource(
  LibFs fs,
  GameDataSpec spec,
  String rawPath, {
  String target = '',
}) {
  var trimmed = _trimSlash(rawPath.trim());
  if (trimmed.isEmpty) {
    return const GameDataCheck(valid: false, error: 'Choose a folder.');
  }
  if (!isRooted(trimmed)) {
    return const GameDataCheck(valid: false, error: 'Give the full path of a folder.');
  }
  if (!fs.dirExists(trimmed)) {
    // The chosen folder itself may be a link or a junction (a game library moved to another drive): the folder it
    // leads to is read then. Links below the chosen folder are never followed.
    final real = _trimSlash(fs.realPath(trimmed));
    if (real == trimmed || !isRooted(real) || !fs.dirExists(real)) {
      return const GameDataCheck(valid: false, error: 'Folder does not exist.');
    }
    trimmed = real;
  }
  if (target.trim().isNotEmpty && pathsOverlap(fs, trimmed, target)) {
    return const GameDataCheck(
      valid: false,
      error: 'Source folder cannot be the same as or inside the install folder.',
    );
  }

  // 1. Direct match in the chosen folder.
  final direct = _checkAt(fs, spec, trimmed);
  if (direct.ok) {
    return GameDataCheck(valid: true, resolvedRoot: trimmed, found: direct.found);
  }

  // 2. Match in one of the configured subdirs (e.g. GameData, base, rerelease).
  for (final sub in spec.subdirs) {
    final subDir = resolveDirCI(fs, trimmed, sub);
    if (subDir == null) {
      continue;
    }
    final res = _checkAt(fs, spec, subDir);
    if (res.ok) {
      if (target.trim().isNotEmpty && pathsOverlap(fs, subDir, target)) {
        return const GameDataCheck(
          valid: false,
          error: 'Source folder cannot be the same as or inside the install folder.',
        );
      }
      return GameDataCheck(valid: true, resolvedRoot: subDir, found: res.found);
    }
  }

  // 3a. User selected a known mod/data subfolder directly (e.g. .../Half-Life/cstrike or .../Quake3/baseq3):
  //     check if its parent folder satisfies all requirements.
  final leaf = pname(trimmed).toLowerCase();
  final parent = _trimSlash(pdir(trimmed));
  if (parent.isNotEmpty && parent != trimmed && fs.dirExists(parent) && _topDirPrefixes(spec).contains(leaf)) {
    final parentRes = _checkAt(fs, spec, parent);
    if (parentRes.ok) {
      if (target.trim().isNotEmpty && pathsOverlap(fs, parent, target)) {
        return const GameDataCheck(
          valid: false,
          error: 'Source folder cannot be the same as or inside the install folder.',
        );
      }
      return GameDataCheck(valid: true, resolvedRoot: parent, found: parentRes.found);
    }
  }

  // 3b. User selected a standalone data folder directly (e.g. D:/Backup/MyBaseQ3 with pak0.pk3 directly inside)
  //     when all required files share a single top-level directory prefix (baseq3/, valve/, id1/, base/, etc.).
  final reqPaths = spec.requireAll.isNotEmpty ? spec.requireAll : spec.requireAny;
  final singlePrefix = _singleTopDirPrefix(reqPaths);
  if (singlePrefix != null) {
    final innerRes = _checkAt(fs, spec, trimmed, stripPrefix: singlePrefix);
    if (innerRes.ok) {
      return GameDataCheck(
        valid: true,
        resolvedRoot: trimmed,
        mappedPrefix: singlePrefix,
        found: innerRes.found,
      );
    }
  }

  if (direct.missing.length == 1 && spec.requireAny.isEmpty) {
    return GameDataCheck(
      valid: false,
      missing: direct.missing,
      error: 'Missing required file: ${direct.missing.first}',
    );
  }
  if (direct.missing.isNotEmpty) {
    return GameDataCheck(
      valid: false,
      missing: direct.missing,
      error: 'Missing required files: ${direct.missing.join(', ')}',
    );
  }
  return GameDataCheck(
    valid: false,
    missing: spec.requireAny,
    error: 'Missing required file (need one of: ${spec.requirementSummary()})',
  );
}

/// Discovers ALL matching local game installs in [library] whose files satisfy [manifest.gameData],
/// deduplicated by real path and excluding [excludeTarget].
List<GameDataCandidate> findGameDataCandidates(
  LibFs fs,
  Library library,
  ClientManifest manifest, {
  String excludeTarget = '',
}) {
  final spec = manifest.gameData;
  if (spec == null) {
    return const <GameDataCandidate>[];
  }
  final wantedGames = <String>{
    for (final g in manifest.games) GameKeys.norm(g).toLowerCase(),
    for (final g in spec.games) GameKeys.norm(g).toLowerCase(),
  };
  final seen = <String>{};
  final out = <GameDataCandidate>[];

  for (final e in library.entries) {
    if (e.incomplete) {
      continue;
    }
    if (!wantedGames.contains(GameKeys.norm(e.gameKey).toLowerCase())) {
      continue;
    }
    final dirs = <String>[
      if (e.exePath.trim().isNotEmpty) pdir(e.exePath.trim()),
      if (e.path.trim().isNotEmpty) e.path.trim(),
    ];
    for (final raw in dirs) {
      final dir = _trimSlash(raw.trim());
      if (dir.isEmpty || dir.codeUnits.any((c) => c < 0x20 || c == 0x7F)) {
        continue;
      }
      final check = validateGameDataSource(fs, spec, dir, target: excludeTarget);
      if (!check.valid) {
        continue;
      }
      final key = _folderKey(_realizePath(fs, check.resolvedRoot));
      if (!seen.add(key)) {
        continue;
      }
      final shown = library.shownTitle(e).trim();
      final note = library.versionNote(e, library.entries).trim();
      final baseLabel = shown.isNotEmpty ? shown : (e.title.trim().isNotEmpty ? e.title.trim() : pname(check.resolvedRoot));
      final label = note.isNotEmpty && !baseLabel.toLowerCase().contains(note.toLowerCase()) ? '$baseLabel ($note)' : baseLabel;
      out.add(GameDataCandidate(
        label: label,
        path: check.resolvedRoot,
        check: check,
        entryId: e.id,
      ));
    }
  }
  return out;
}

/// Matches a simple single-segment glob pattern (`*` matches any characters except `/`), case-insensitively.
bool matchesSimpleGlob(String text, String pattern) {
  final t = text.toLowerCase();
  final p = pattern.toLowerCase();
  if (!p.contains('*')) {
    return t == p;
  }
  final parts = p.split('*');
  var pos = 0;
  for (var i = 0; i < parts.length; i++) {
    final seg = parts[i];
    if (seg.isEmpty) {
      continue;
    }
    if (i == 0) {
      if (!t.startsWith(seg)) {
        return false;
      }
      pos = seg.length;
    } else if (i == parts.length - 1) {
      if (!t.endsWith(seg) || t.length - seg.length < pos) {
        return false;
      }
      pos = t.length;
    } else {
      final idx = t.indexOf(seg, pos);
      if (idx < 0) {
        return false;
      }
      pos = idx + seg.length;
    }
  }
  return true;
}

/// True when [relPath] (using `/` separators) should be skipped during game-data copy because
/// it is an internal marker, a native executable/shared library, or matches [skipPatterns].
bool shouldSkipGameDataFile(String relPath, List<String> skipPatterns) {
  final norm = relPath.replaceAll(r'\', '/').replaceFirst(RegExp(r'^/+'), '').toLowerCase();
  if (norm.isEmpty) {
    return true;
  }
  final parts = norm.split('/');
  if (parts.any((x) => x.startsWith('.rehlsw'))) {
    return true;
  }
  final file = parts.last;
  if (_soVersionedRx.hasMatch(file)) {
    return true;
  }
  final dot = file.lastIndexOf('.');
  if (dot > 0 && gameDataBlockedExtensions.contains(file.substring(dot))) {
    return true;
  }
  for (final rawPat in skipPatterns) {
    final pat = rawPat.replaceAll(r'\', '/').replaceFirst(RegExp(r'^/+'), '').toLowerCase();
    if (pat.isEmpty) {
      continue;
    }
    if (pat.endsWith('/*')) {
      final prefix = pat.substring(0, pat.length - 1);
      if (norm.startsWith(prefix)) {
        return true;
      }
      continue;
    }
    if (!pat.contains('/')) {
      if (matchesSimpleGlob(file, pat)) {
        return true;
      }
      continue;
    }
    final patSlash = pat.lastIndexOf('/');
    final normSlash = norm.lastIndexOf('/');
    if (normSlash < 0) {
      continue;
    }
    final patDir = pat.substring(0, patSlash);
    final normDir = norm.substring(0, normSlash);
    if (normDir == patDir && matchesSimpleGlob(file, pat.substring(patSlash + 1))) {
      return true;
    }
  }
  return false;
}
