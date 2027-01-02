import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:rehlsw_core/io.dart' show IoDownloadTransport, IoLibFs, WinRegistry;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'check_run.dart';
import 'game_icon_import.dart';
import 'mono.dart';

/// The client manifests of `data/gamedownloader` and the user's own copies (08 G24), each at most 64 KB.
class DirManifestSource implements ManifestSource {
  DirManifestSource(this.shippedDir, this.ownDir);
  final String shippedDir, ownDir;

  static String? _read(String path) {
    final f = File(path);
    try {
      return f.existsSync() && f.lengthSync() <= 65536 ? f.readAsStringSync() : null;
    } on FileSystemException {
      return null;
    }
  }

  @override
  List<String> shippedNames() {
    final d = Directory(shippedDir);
    if (!d.existsSync()) {
      return const [];
    }
    return [for (final f in d.listSync().whereType<File>().take(200)) f.uri.pathSegments.last];
  }

  @override
  String? shipped(String name) => name.contains('/') || name.contains('\\') ? null : _read('$shippedDir/$name');
  @override
  String? own(String name) => name.contains('/') || name.contains('\\') ? null : _read('$ownDir/$name');
}

/// The folder new games go into: the one of the last install, else C:\Games or ~/Games (08 G4, GD2).
String installRootOf(plat.Settings settings, {required bool windows}) {
  final s = settings.get('games.installRoot');
  return s.isNotEmpty ? s : (windows ? r'C:\Games' : '${Platform.environment['HOME'] ?? ''}/Games');
}

/// The library's files with every whole write told to [onSaved]: the file's name and whether the folder took it
/// (13 S6b: the core keeps the entries for the run and says nothing; the program says a refused save once).
class SaveWatchFs implements WrappingLibFs {
  SaveWatchFs(this.inner);
  final LibFs inner;
  void Function(String name, bool ok)? onSaved;

  @override
  LibFs get wrappedFs => inner;

  @override
  void writeAtomic(String path, List<int> bytes) {
    try {
      inner.writeAtomic(path, bytes);
    } on Object {
      onSaved?.call(pname(path), false);
      rethrow;
    }
    onSaved?.call(pname(path), true);
  }

  @override
  bool exists(String path) => inner.exists(path);
  @override
  bool dirExists(String path) => inner.dirExists(path);
  @override
  int? size(String path) => inner.size(path);
  @override
  Uint8List? read(String path, {required int max}) => inner.read(path, max: max);
  @override
  Uint8List? head(String path, int max) => inner.head(path, max);
  @override
  List<String> files(String dir) => inner.files(dir);
  @override
  List<String> dirs(String dir) => inner.dirs(dir);
  @override
  void mkdirs(String path) => inner.mkdirs(path);
  @override
  void deleteTree(String path) => inner.deleteTree(path);
  @override
  void delete(String path) => inner.delete(path);
  @override
  void move(String from, String to) => inner.move(from, to);
  @override
  LibFsWriter openWrite(String path) => inner.openWrite(path);
  @override
  LibFsReader? openRead(String path) => inner.openRead(path);
  @override
  String realPath(String path) => inner.realPath(path);
  @override
  void markDownloaded(String path, {String? hostUrl}) => inner.markDownloaded(path, hostUrl: hostUrl);
}

/// The library (area 08) as the Servers window uses it: entries for joins, installed games, free clients,
/// Steam apps, the first start search, Add Game to Library.
class AppLibrary {
  AppLibrary(
    this.catalog,
    this.lib, {
    this.clients = const [],
    this.registry = const NoRegistry(),
    this.loadClients,
    LibFs? fs,
    DownloadTransport? transport,
    this.redist = const {},
    int Function()? nowMs,
    this.windows,
    this.home,
    this.localAppDataPath,
  }) : fs = fs ?? const IoLibFs(),
       transport = transport ?? CheckRun.current.downloads(IoDownloadTransport()),
       nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch) {
    changed.addListener(_invalidateDerived);
  }

  final bool? windows;
  final String? home;

  /// Optional override for Windows `%LOCALAPPDATA%` path used by CoD4 version detection (tests).
  final String? Function()? localAppDataPath;

  String get _localAppData {
    final override = localAppDataPath?.call();
    if (override != null) return override;
    final win = windows ?? Platform.isWindows;
    return win ? (Platform.environment['LOCALAPPDATA'] ?? '') : '';
  }

  String _detectEntryBuildVersion(LibraryEntry e, {Cod4AppDataInfo? cod4AppData}) {
    final exe = e.exePath.trim();
    if (exe.isEmpty || exe.startsWith(r'\\') || exe.startsWith('//')) {
      return '';
    }
    if (e.gameKey == 'callofduty2') {
      return detectCod2Install(fs, exe).displayVersion;
    }
    if (e.gameKey == 'callofduty4') {
      return detectCod4Install(
        fs,
        exe,
        localAppData: _localAppData,
        launchOptions: '${e.launchOptions} ${e.joinExtra}',
        inspectPb: false,
        cachedAppData: cod4AppData,
      ).displayVersion;
    }
    return versions.detectAny(e.gameKey, exe);
  }

  /// HTTP of the downloads and release facts (a fake in tests; never real files in tests).
  final DownloadTransport transport;
  final int Function() nowMs;

  /// The built in runtimes (data/redist/redist.yml, 08 G41).
  final Map<String, RedistEntry> redist;

  /// Bumped when the list changes outside a window (install done, update look): windows redraw.
  final ValueNotifier<int> changed = ValueNotifier<int>(0);
  void touched() {
    _invalidateDerived();
    changed.value++;
  }

  Set<String>? _installedCache;
  int _installedCatalogGen = -1;
  int _installedEntriesLen = -1;
  Set<String>? _freeClientsCache;
  int _freeClientsCatalogGen = -1;
  List<ClientManifest>? _freeClientsSrc;
  List<JoinEntry>? _joinEntriesCache;
  int _joinEntriesLen = -1;
  List<ClientManifest>? _joinEntriesClients;
  final Map<String, String?> _incompatCache = <String, String?>{};

  void _invalidateDerived() {
    _installedCache = null;
    _freeClientsCache = null;
    _joinEntriesCache = null;
    _incompatCache.clear();
  }

  /// Cached incompatibility reason for [e] (e.g. encrypted Valve `cl_dlls/client.dll` on Xash3D or Steam),
  /// or null when compatible. Set [refresh] to true before launching to bypass the cache.
  String? incompatReasonOf(LibraryEntry e, {bool refresh = false}) {
    if (e.incomplete || e.exePath.trim().isEmpty) {
      return null;
    }
    final key = '${e.id}|${e.gameKey}|${e.exePath}|${e.launchOptions}';
    if (!refresh && _incompatCache.containsKey(key)) {
      return _incompatCache[key];
    }
    final mod = lib.modOf(e);
    final reason = goldSrcModIncompatReason(fs, gameKey: e.gameKey, exePath: e.exePath, modFolder: mod);
    if (_incompatCache.length >= 2000) {
      _incompatCache.clear();
    }
    return _incompatCache[key] = reason;
  }

  late final Downloader downloader = Downloader(transport);

  /// Release facts (08 G30): kept in cache/releases of the data folder.
  late final ReleaseResolver releases = ReleaseResolver(transport, lib.fs, pjoin(pjoin(lib.folder, 'cache'), 'releases'), nowMs: nowMs);

  /// Where downloads wait until they are unpacked.
  String get downloadDir => pjoin(lib.folder, 'downloads');

  /// Verified shared extra archives (e.g. pak0.pak zips, WADs, pk3 packs) reused across installs.
  String get extraCacheDir => pjoin(pjoin(lib.folder, 'cache'), 'extras');

  /// Client update looks (08 G37 to G39).
  late final ClientUpdates clientUpdates = ClientUpdates(nowMs: nowMs, resolve: releases.resolve);

  /// Entry id to the newer version ("Update to X").
  Map<String, String> get updateVersions => {
    for (final kv in clientUpdates.found.entries)
      if (lib.byId(kv.key) != null) kv.key: kv.value.asset.release.isNotEmpty ? kv.value.asset.release : kv.value.asset.name,
  };

  /// Looks for newer clients (at most once an hour unless [force]); the windows redraw when done.
  Future<void> checkUpdates({bool force = false}) async {
    final l = [
      for (final e in lib.entries)
        if (e.clientSource.isNotEmpty && !e.incomplete) ClientCheck(e.id, e.clientSource, e.clientRelease, e.clientSha, shippedSpecs(e.gameKey)),
    ];
    if (await clientUpdates.check(l, force: force)) {
      touched();
    }
  }

  /// Runs an automatic client update check only when [enabled] is true.
  Future<bool> checkAutomaticUpdates({required bool enabled}) async {
    if (!enabled) {
      return false;
    }
    await checkUpdates();
    return true;
  }

  /// The client downloads the shipped manifests name for [gameKey] (G39a): a pinned client is offered only a spec of its
  /// own game (one host serves Tremulous, Nexuiz and Sauerbraten).
  List<String> shippedSpecs(String gameKey) => <String>{for (final m in clientsFor(clients, gameKey)) if (m.source.isNotEmpty) m.source}.toList();

  /// The clients of a game (08 G25), by order; `available: no` only keeps a game off Available Games (G25a).
  List<ClientManifest> clientsOf(String gameKey) => clientsFor(clients, gameKey);

  /// A game listed under Available Games and marked " free" (L29): one of its download clients is `available`.
  bool freeToGet(String gameKey) => clientsFor(clients, gameKey).any((m) => m.steamApp == 0 && m.available);

  /// A game whose download clients all say `available: no` (08 G0c, G25a: Quake 2, Quake Live): listed under Available
  /// Games that need the bought game: listed without a note (08 G0h), never marked " free".
  bool needsGame(String gameKey) => !freeToGet(gameKey) && clientsFor(clients, gameKey).any((m) => m.steamApp == 0);

  /// The game keys an entry starts (07 J13): its own, and the other games of the client manifest it came from.
  Set<String> served(LibraryEntry e) => servedGames(e.gameKey, e.clientName, clients);

  /// A new entry id (a random GUID).
  String newId() => _id('');

  final Catalog catalog;
  final Library lib;

  /// The client files (08 G24, G61); read again by [reloadClients] after Add a game wrote an own one.
  List<ClientManifest> clients;

  /// Reads the client files again (null: tests keep [clients]).
  final List<ClientManifest> Function()? loadClients;

  void reloadClients() {
    final f = loadClients;
    if (f != null) {
      clients = f();
      touched();
    }
  }

  /// The folder of the imported pictures (08 G19) and of own games' icons (G56).
  String get iconDir => pjoin(lib.folder, 'icons');

  /// 08 G56: the GameIcon name of an own game's icon ('' when it has none); the file is looked for once per key (a
  /// redraw reads no file), again after [forgetGameIcon].
  String gameIcon(String key) {
    final k = key.replaceAll(RegExp('[^a-z0-9_]'), '');
    if (k.isEmpty || !_gameIcons.putIfAbsent(k, () => fs.exists(pjoin(iconDir, 'game-$k-32.png')))) {
      return '';
    }
    return 'file:${pjoin(iconDir, 'game-$k')}';
  }

  final Map<String, bool> _gameIcons = <String, bool>{};

  /// Add a game wrote or removed the icon of [key].
  void forgetGameIcon(String key) => _gameIcons.remove(key);

  /// 08 G57a: told when library entries ([entries], their ids) or a whole game ([key], shown as [name]; '' for entries
  /// alone) left: the Servers model drops what names them.
  void Function(String key, String name, List<String> entries)? onRemoved;

  static const int _maxDismissedModsFile = 256 * 1024;
  Map<String, Set<String>>? _dismissedModsCache;

  String get _dismissedModsFile => pjoin(lib.folder, 'dismissed_mods.json');

  Map<String, Set<String>> _dismissedMods() {
    final cached = _dismissedModsCache;
    if (cached != null) {
      return cached;
    }
    final out = <String, Set<String>>{};
    final b = unwrapLibFs(lib.fs).read(_dismissedModsFile, max: _maxDismissedModsFile);
    if (b != null && b.isNotEmpty) {
      try {
        final o = boundedJson(utf8.decode(b, allowMalformed: true), maxChars: _maxDismissedModsFile, maxDepth: 4);
        if (o is Map) {
          for (final kv in o.entries.take(1000)) {
            if (kv.key is! String || kv.value is! List) {
              continue;
            }
            final exeNorm = pnorm(kv.key as String);
            if (exeNorm.isEmpty || exeNorm.length > 2000) {
              continue;
            }
            final mods = <String>{};
            for (final m in (kv.value as List).take(500)) {
              if (m is String) {
                final low = m.trim().toLowerCase();
                if (low.isNotEmpty && low.length <= 64) {
                  mods.add(low);
                }
              }
            }
            if (mods.isNotEmpty) {
              out[exeNorm] = mods;
            }
          }
        }
      } on Object {
        // corrupt or unreadable file: start empty
      }
    }
    return _dismissedModsCache = out;
  }

  void _saveDismissedMods() {
    final map = _dismissedModsCache;
    if (map == null) {
      return;
    }
    final metaFs = unwrapLibFs(lib.fs);
    final payload = <String, List<String>>{};
    for (final kv in map.entries) {
      if (kv.value.isNotEmpty) {
        payload[kv.key] = kv.value.toList()..sort();
      }
    }
    try {
      if (payload.isEmpty) {
        if (metaFs.exists(_dismissedModsFile)) {
          metaFs.delete(_dismissedModsFile);
        }
      } else {
        metaFs.mkdirs(lib.folder);
        metaFs.writeAtomic(_dismissedModsFile, utf8.encode(jsonEncode(payload)));
      }
    } on Object {
      // best-effort persistence; keep state in memory for this run
    }
  }

  void _dismissMod(String exePath, String modFolder) {
    final exeNorm = pnorm(exePath);
    final modLow = modFolder.trim().toLowerCase();
    if (exeNorm.isEmpty || modLow.isEmpty) {
      return;
    }
    final set = _dismissedMods().putIfAbsent(exeNorm, () => <String>{});
    if (set.add(modLow)) {
      _saveDismissedMods();
    }
  }

  bool _isModDismissed(String exeNorm, String modLow) => _dismissedMods()[exeNorm]?.contains(modLow) ?? false;

  /// Clears any dismissed mod entries for [exePath] (e.g. after removing the last
  /// entry for that executable, freshly installing or adding it, or running a full scan).
  void clearDismissedModsForExe(String exePath) {
    final exeNorm = pnorm(exePath);
    if (exeNorm.isEmpty) {
      return;
    }
    if (_dismissedMods().remove(exeNorm) != null) {
      _saveDismissedMods();
    }
  }

  /// Removes [modFolder] from the dismissed list for [exePath], e.g. when the user
  /// explicitly installs that mod.
  void undismissMod(String exePath, String modFolder) {
    final exeNorm = pnorm(exePath);
    final modLow = modFolder.trim().toLowerCase();
    if (exeNorm.isEmpty || modLow.isEmpty) {
      return;
    }
    final map = _dismissedMods();
    final set = map[exeNorm];
    if (set != null && set.remove(modLow)) {
      if (set.isEmpty) {
        map.remove(exeNorm);
      }
      _saveDismissedMods();
    }
  }

  void _pruneDismissedModsForAbsentExes() {
    final map = _dismissedMods();
    if (map.isEmpty) {
      return;
    }
    final activeExes = <String>{
      for (final e in lib.entries)
        if (e.exePath.isNotEmpty) pnorm(e.exePath),
    };
    final before = map.length;
    map.removeWhere((exeNorm, _) => !activeExes.contains(exeNorm));
    if (map.length != before) {
      _saveDismissedMods();
    }
  }

  /// 08 G57a: an entry leaves the library with its pictures in the icons folder (the user's `ID-32.png`, the program
  /// icon `exe-ID-STAMP-32.png`, their 16 px twins). False when there is no such entry. [tell]: [onRemoved] hears of it.
  bool removeEntry(String id, {bool tell = true}) {
    final removed = lib.byId(id);
    final removedExe = removed?.exePath ?? '';
    final removedMod = removed != null && removedExe.isNotEmpty ? lib.modOf(removed) : '';
    if (!lib.remove(id)) {
      return false;
    }
    if (removedExe.isNotEmpty) {
      final exeNorm = pnorm(removedExe);
      final anyRemainingForExe = lib.entries.any(
        (o) => o.exePath.isNotEmpty && pnorm(o.exePath) == exeNorm,
      );
      if (!anyRemainingForExe) {
        clearDismissedModsForExe(exeNorm);
      } else if (removedMod.isNotEmpty) {
        final modLow = removedMod.toLowerCase();
        final stillPresent = lib.entries.any(
          (o) => o.exePath.isNotEmpty && pnorm(o.exePath) == exeNorm && lib.modOf(o).toLowerCase() == modLow,
        );
        if (!stillPresent) {
          _dismissMod(exeNorm, modLow);
        }
      }
    }
    _invalidateDerived();
    _dropPictures(id);
    if (tell) {
      onRemoved?.call('', '', [id]);
    }
    return true;
  }

  /// 08 G3b: the entries an uninstall took out of the library ([gone], their ids) leave as [removeEntry] leaves them
  /// (G57a): their pictures go and [onRemoved] hears of them.
  void entriesGone(List<String> gone) {
    if (gone.isEmpty) {
      return;
    }
    _pruneDismissedModsForAbsentExes();
    _invalidateDerived();
    for (final id in gone) {
      _dropPictures(id);
    }
    onRemoved?.call('', '', gone);
  }

  void _dropPictures(String id) {
    programIcons.remove(id);
    final name = id.replaceAll(RegExp('[^A-Za-z0-9-]'), '').toLowerCase();
    if (name.isNotEmpty) {
      final own = RegExp('^(?:${RegExp.escape(name)}|exe-${RegExp.escape(name)}-[0-9a-f]{8})' r'-(?:16|32)\.png$');
      try {
        for (final f in fs.files(iconDir)) {
          if (own.hasMatch(f.toLowerCase())) {
            fs.delete(pjoin(iconDir, f));
          }
        }
      } on Object {
        // a picture that cannot be deleted stays a file nobody reads
      }
    }
  }
  final RegistryReader registry;
  final LibFs fs;
  late final SteamLibrary steam = SteamLibrary(
    fs,
    registry: registry,
    windows: windows ?? Platform.isWindows,
    home: home ?? (Platform.environment['HOME'] ?? ''),
  );
  // asked again every minute of running time (05 L32a)
  late final SteamInstalled steamInstalled = SteamInstalled(steam, nowMs: monoMs);
  late final GameVersions versions = GameVersions(fs, catalog: catalog);

  /// library.json in [userDir]; manifests from [shipped]/gamedownloader and [userDir]/gamedownloader.
  /// The library's files of the real run: tells every write into the data folder (13 S6b); null on a test's own files.
  SaveWatchFs? saveWatch;

  static AppLibrary load(Catalog c, String userDir, String shipped, {bool deferPostLoad = false}) {
    final sw = DebugLog.enabled ? (Stopwatch()..start()) : null;
    final watch = SaveWatchFs(const IoLibFs());
    final lib = Library(watch, userDir)..load();
    List<ClientManifest> readClients() {
      final own = Directory('$userDir/gamedownloader');
      final names = <String>[
        if (own.existsSync())
          for (final f in own.listSync(followLinks: false).whereType<File>().take(1000)) f.uri.pathSegments.last,
      ];
      return loadManifests(DirManifestSource('$shipped/gamedownloader', '$userDir/gamedownloader'), Platform.isWindows ? 'windows' : 'linux', ownNames: names);
    }

    final clients = readClients();
    var redist = const <String, RedistEntry>{};
    try {
      final f = File('$shipped/redist/redist.yml');
      if (f.existsSync() && f.lengthSync() <= 256 * 1024) {
        redist = readRedistCatalog(f.readAsStringSync());
      }
    } on FileSystemException {
      // no runtimes known
    }
    final repaired = DebugLog.enabled ? <String>[] : null;
    final appLib = AppLibrary(
        c,
        lib,
        clients: clients,
        loadClients: readClients,
        registry: Platform.isWindows ? WinRegistry() : const NoRegistry(),
        redist: redist,
      )
      ..saveWatch = watch
      ..repairEntries(repairedLog: repaired);
    if (!deferPostLoad) {
      appLib
        ..scheduleSyncInstalledMods()
        ..scheduleDetectVersions();
    }
    if (DebugLog.enabled && sw != null) {
      DebugLog.log(
        'lib',
        'load count=${lib.entries.length} repaired=[${(repaired ?? const <String>[]).join(',')}] ms=${sw.elapsedMilliseconds}',
      );
    }
    return appLib;
  }

  bool _syncingMods = false;

  /// Schedules background mod-folder discovery off the current frame, saving and redrawing when new mods are found.
  void scheduleSyncInstalledMods({bool respectDismissed = true}) {
    if (_syncingMods) {
      return;
    }
    _syncingMods = true;
    unawaited(
      Future<void>(() {
        try {
          syncInstalledMods(respectDismissed: respectDismissed);
        } finally {
          _syncingMods = false;
        }
      }),
    );
  }

  /// Scans existing GoldSrc and Quake install folders for newly added mod subfolders.
  /// When [respectDismissed] is true, mods explicitly removed via [removeEntry] are skipped.
  /// When [respectDismissed] is false, dismissed entries for scanned executables are cleared.
  int syncInstalledMods({bool respectDismissed = true, String? onlyExe}) =>
      _syncInstalledMods(respectDismissed: respectDismissed, onlyExe: onlyExe, saveAndTouch: true);

  int _syncInstalledMods({required bool respectDismissed, String? onlyExe, required bool saveAndTouch}) {
    final onlyNorm = onlyExe == null || onlyExe.isEmpty ? '' : pnorm(onlyExe);
    final targets = <String, ({String exe, GameDef def, LibraryEntry rep, bool gold})>{};
    final existingMods = <String, Set<String>>{};
    for (final e in lib.entries) {
      final exe = e.exePath;
      if (exe.isEmpty) {
        continue;
      }
      final exeNorm = pnorm(exe);
      final modLow = lib.modOf(e).toLowerCase();
      if (modLow.isNotEmpty) {
        (existingMods[exeNorm] ??= <String>{}).add(modLow);
      } else {
        final keyMod = _standaloneGoldSrcModByKey[e.gameKey];
        if (keyMod != null) {
          (existingMods[exeNorm] ??= <String>{}).add(keyMod);
        }
      }
      if (e.incomplete || exe.startsWith(r'\\') || exe.startsWith('//')) {
        continue;
      }
      if (onlyNorm.isNotEmpty && exeNorm != onlyNorm) {
        continue;
      }
      final d = isXash3DEntry(e) ? (catalog.byKey('halflife_xash3d') ?? catalog.byKey(e.gameKey)) : catalog.byKey(e.gameKey);
      if (d == null) {
        continue;
      }
      final gold = GameFinder.isGoldSrcExe(exe, d);
      final quake = !gold && GameFinder.isQuakeModExe(d);
      if (!gold && !quake) {
        continue;
      }
      final prev = targets[exeNorm];
      if (prev == null || (modLow.isEmpty && lib.modOf(prev.rep).isNotEmpty)) {
        targets[exeNorm] = (exe: exe, def: d, rep: e, gold: gold);
      }
    }
    if (targets.isEmpty) {
      return 0;
    }
    final finder = GameFinder(catalog, fs, registry: registry, versions: versions);
    var added = 0;
    for (final kv in targets.entries) {
      final exeNorm = kv.key;
      final t = kv.value;
      if (!fs.exists(t.exe)) {
        continue;
      }
      if (!respectDismissed) {
        clearDismissedModsForExe(exeNorm);
      }
      final rows = t.gold ? finder.goldSrcEntrySpecs(t.exe, t.def) : finder.quakeEntrySpecs(t.exe, t.def);
      if (rows.length <= 1) {
        continue;
      }
      final defOpts = _templates.defaultOptions(t.def);
      final rodirOpt = (t.def.key == 'halflife_xash3d' || isXash3DEntry(t.rep)) ? _inheritedXashRodirOption(t.rep.launchOptions) : '';
      final present = existingMods.putIfAbsent(exeNorm, () => <String>{});
      for (var i = 1; i < rows.length; i++) {
        final r = rows[i];
        final launchOptions = <String>[r.launchOptions, rodirOpt, defOpts].where((x) => x.isNotEmpty).join(' ');
        final candidate = LibraryEntry(id: _id(t.def.key))
          ..title = r.title
          ..exePath = t.exe
          ..gameKey = t.def.key
          ..path = pdir(t.exe)
          ..launchOptions = launchOptions
          ..modVersion = r.modVersion
          ..manual = t.rep.manual;
        final modLow = lib.modOf(candidate).toLowerCase();
        if (modLow.isEmpty || present.contains(modLow)) {
          continue;
        }
        if (respectDismissed && _isModDismissed(exeNorm, modLow)) {
          continue;
        }
        if (isXash3DEntry(candidate)) {
          final baseClient = t.rep.clientName.trim();
          candidate
            ..clientName = baseClient.isNotEmpty ? baseClient : 'Xash3D FWGS'
            ..showVersion = true;
        } else {
          final baseClient = t.rep.clientName.trim();
          final inferred = baseClient.isNotEmpty ? baseClient : sourcePortClientName(candidate.gameKey, candidate.exePath);
          if (inferred.isNotEmpty) {
            candidate.clientName = inferred;
          }
          candidate.buildVersion = _detectEntryBuildVersion(candidate);
        }
        if (t.def.key == 'halflife_steam') {
          lib.entries.removeWhere(
            (o) => o.exePath.isEmpty && _steamGoldSrcModApps[o.steamAppId] == modLow,
          );
        }
        lib.entries.add(candidate);
        present.add(modLow);
        added++;
      }
    }
    if (added > 0 && saveAndTouch) {
      lib.save();
      touched();
    }
    return added;
  }

  bool _detectingVersions = false;

  /// Schedules background version detection (08 G21) off the current frame, saving and redrawing when versions are found.
  void scheduleDetectVersions({bool force = false}) {
    if (_detectingVersions) {
      return;
    }
    _detectingVersions = true;
    unawaited(
      Future<void>(() {
        try {
          detectVersions(force: force);
        } finally {
          _detectingVersions = false;
        }
      }),
    );
  }

  /// Refreshes [LibraryEntry.modVersion] for a single local entry when its executable exists on disk (skips UNC/missing).
  /// Clears stale [LibraryEntry.modVersion] when `liblist.gam` is readable and carries no version.
  bool _refreshModVersion(GameFinder finder, LibraryEntry e) {
    final exe = e.exePath.trim();
    if (exe.isEmpty || exe.startsWith(r'\\') || exe.startsWith('//') || !fs.exists(exe)) {
      return false;
    }
    final d = catalog.byKey(e.gameKey);
    final baseExe = pname(exe).toLowerCase();
    if (d?.key == 'svencoop' || baseExe == 'svencoop.exe' || baseExe == 'svencoop_linux') {
      final gamPath = pjoin(pjoin(pdir(exe), 'svencoop'), 'liblist.gam');
      if (!fs.exists(gamPath)) return false;
      final sv = finder.standaloneModVersion(exe, d);
      if (e.modVersion != sv) {
        e.modVersion = sv;
        return true;
      }
      return false;
    }
    final mod = lib.modOf(e);
    if (d != null && mod.isNotEmpty && GameFinder.isGoldSrcExe(exe, d) && !GameFinder.isCsTitleVersionedMod(mod)) {
      var ver = versions.goldVersionOf(exe);
      if (ver.isEmpty && d.key == 'halflife_won') {
        ver = RegExp(r'\(WON\s+([0-9.]+)\)$').firstMatch(e.title)?.group(1) ?? '';
      }
      final info = finder.goldModInfo(mod, d, ver, hlDir: pdir(exe), exe: exe);
      final gamPath = pjoin(pjoin(pdir(exe), mod), 'liblist.gam');
      if ((info.modVersion.isNotEmpty || fs.exists(gamPath)) && e.modVersion != info.modVersion) {
        e.modVersion = info.modVersion;
        return true;
      }
      return false;
    }
    if (d != null && d.key == 'quake3' && mod.toLowerCase() == 'q3tc045') {
      final qInfo = finder.quakeModInfo(mod, d);
      if (qInfo.modVersion.isNotEmpty && e.modVersion != qInfo.modVersion) {
        e.modVersion = qInfo.modVersion;
        return true;
      }
    }
    return false;
  }

  /// Detects build versions (UT99, UT2004, Quake 3, Call of Duty 4 / CoD4X, TeamSpeak 3, plus PE FileVersion fallback)
  /// and refreshes structured [LibraryEntry.modVersion] for local GoldSrc/Sven Co-op/Quake 3 mods missing one.
  int detectVersions({bool force = false}) {
    var changed = 0;
    GameFinder? finder;
    Cod4AppDataInfo? cod4AppData;
    for (final e in lib.entries) {
      if (e.exePath.isEmpty) {
        continue;
      }
      if (force || e.modVersion.isEmpty) {
        finder ??= GameFinder(catalog, fs, registry: registry, versions: versions);
        if (_refreshModVersion(finder, e)) {
          changed++;
        }
      }
      final isCod2 = e.gameKey == 'callofduty2';
      final isCod4 = e.gameKey == 'callofduty4';
      if (!isCod2 && !isCod4) {
        if (!force && e.buildVersion != null && e.buildVersion!.isNotEmpty) {
          continue;
        }
        if (!force && e.buildVersion != null && !GameVersions.has(e.gameKey)) {
          continue;
        }
      } else if (isCod4) {
        cod4AppData ??= inspectCod4AppData(fs, _localAppData);
      }
      final prev = e.buildVersion;
      final v = _detectEntryBuildVersion(e, cod4AppData: isCod4 ? cod4AppData : null);
      if (v != (prev ?? '')) {
        e.buildVersion = v;
        if (v.isNotEmpty || (prev != null && prev.isNotEmpty)) {
          changed++;
        }
      } else {
        e.buildVersion ??= v;
      }
    }
    if (changed > 0) {
      lib.save();
      touched();
    }
    return changed;
  }

  List<JoinEntry> get joinEntries {
    final cached = _joinEntriesCache;
    if (cached != null && _joinEntriesLen == lib.entries.length && identical(_joinEntriesClients, clients)) {
      return cached;
    }
    _joinEntriesLen = lib.entries.length;
    _joinEntriesClients = clients;
    return _joinEntriesCache = List<JoinEntry>.unmodifiable(
      libraryJoinEntries(
        lib,
        exeVersion: exeVersion,
        clients: clients,
        incompatReason: incompatReasonOf,
      ),
    );
  }

  /// Real executable installs of [gameKey] for Launch / Choose version (07 J14: no `-game` mod shortcuts), by title;
  /// without an entry of the game itself the entries whose client serves it (J13).
  List<JoinEntry> executableVersionsFor(String gameKey) {
    final all = joinEntries;
    final own = [for (final e in all) if (!e.incompatible && e.gameKey == gameKey) e];
    // 08 G6c: the order of the Games list (the shown title, then the note; 05 L15a)
    final order = <String, int>{for (final (i, r) in lib.listRows().indexed) r.entry.id: i};
    return fittingForChoose(own.isNotEmpty ? own : [for (final e in all) if (!e.incompatible && e.also.contains(gameKey)) e])
      ..sort((a, b) {
        final c = (order[a.id] ?? 1 << 30).compareTo(order[b.id] ?? 1 << 30);
        return c != 0 ? c : compareNames(a.title, b.title);
      });
  }

  /// Change icon (08 G19): the GameIcon name of the imported picture of [game]: the entry of mod [folder], else (when
  /// [base]) the base entry; '' when none.
  String userIcon(String game, String folder, {bool base = true, String entry = ''}) {
    final d = catalog.byName(game);
    if (d == null) {
      return '';
    }
    // 08 G19e: one install's picture only: the entry's, else for a mod showing the game's own icon its base entry's
    if (entry.isNotEmpty) {
      final e = lib.byId(entry);
      var own = userIconName(e?.iconFile ?? '');
      if (own.isEmpty && base && e != null && lib.modOf(e).isNotEmpty) {
        own = userIconName(lib.baseOf(e)?.iconFile ?? '');
      }
      return own.isNotEmpty ? own : (base ? gameIcon(d.key) : '');
    }
    var any = '';
    for (final e in lib.entries) {
      final name = e.gameKey == d.key ? userIconName(e.iconFile) : '';
      if (name.isEmpty) {
        continue;
      }
      final m = lib.modOf(e);
      if (folder.isNotEmpty && m.toLowerCase() == folder.toLowerCase()) {
        return name;
      }
      if (m.isEmpty && any.isEmpty) {
        any = name;
      }
    }
    // 08 G56: the own game's icon for its entries without a picture of their own
    return base ? (any.isNotEmpty ? any : gameIcon(d.key)) : '';
  }

  /// Steam GoldSrc engine mod AppIDs mapped to their `-game` mod folder under Half-Life.
  static const Map<int, String> _steamGoldSrcModApps = <int, String>{
    10: 'cstrike',
    20: 'tfc',
    30: 'dod',
    40: 'dmc',
    50: 'gearbox',
    60: 'ricochet',
    80: 'czero',
  };

  /// Steam GoldSrc mod folders mapped to standalone catalog game keys for installed detection.
  static const Map<String, String> _steamGoldSrcModKeys = <String, String>{
    'cstrike': 'counterstrike16',
    'tfc': 'tfc',
    'dod': 'dod_13',
    'czero': 'cs_cz',
  };

  /// Standalone GoldSrc mod game keys mapped to the mod folder they already represent.
  static const Map<String, String> _standaloneGoldSrcModByKey = <String, String>{
    'counterstrike16': 'cstrike',
    'cs_cz': 'czero',
    'dod_13': 'dod',
    'tfc': 'tfc',
  };

  /// Game names with a complete entry (installed, L29).
  Set<String> get installed {
    final cached = _installedCache;
    if (cached != null && _installedCatalogGen == catalog.generation && _installedEntriesLen == lib.entries.length) {
      return cached;
    }
    _installedCatalogGen = catalog.generation;
    _installedEntriesLen = lib.entries.length;
    return _installedCache = Set<String>.unmodifiable(<String>{
      for (final e in lib.entries)
        if (!e.incomplete && incompatReasonOf(e) == null && (e.exePath.isNotEmpty || e.steamAppId > 0))
          // the games its client serves (07 J13), a Doom carrier plays Doom and Doom II (03 rule 20a)
          for (final k in <String>{
            ...served(e),
            if (e.gameKey == 'halflife_steam') ?_steamGoldSrcModKeys[lib.modOf(e).toLowerCase()],
            if (catalog.byKey(e.gameKey) case final c? when !isListedGame(c)) ...const <String>['doom', 'doom2'],
          })
            if (catalog.byKey(k) case final d? when isListedGame(d)) d.name,
    });
  }

  /// Game names whose free client can be installed (L29 " free").
  Set<String> get freeClients {
    final cached = _freeClientsCache;
    if (cached != null && _freeClientsCatalogGen == catalog.generation && identical(_freeClientsSrc, clients)) {
      return cached;
    }
    _freeClientsCatalogGen = catalog.generation;
    _freeClientsSrc = clients;
    return _freeClientsCache = Set<String>.unmodifiable(<String>{
      for (final d in catalog.games)
        if (freeToGet(d.key)) d.name,
    });
  }

  String Function(String exe) get exeVersion => exeVersionOf(versions);

  static final Random _rnd = Random.secure();

  /// A new entry id: a random GUID (library.json keeps only GUID ids).
  String _id(String key) {
    String hex(int n) => List.generate(n, (_) => _rnd.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    while (true) {
      final h = hex(16);
      final id = '${h.substring(0, 8)}-${h.substring(8, 12)}-4${h.substring(13, 16)}-${h.substring(16, 20)}-${h.substring(20, 32)}';
      if (lib.byId(id) == null) {
        return id;
      }
    }
  }

  /// Find installed games (G9 to G12): registry hints and Steam apps; new ones are added. Returns how many.
  /// 08 G4: folders of the install folder with the marker that no entry names come back (the list was lost); how many.
  int addLost(String root) {
    // `games.installRoot` comes from settings.json, and a share there (`\\host\folder`) would make every start sign in
    // to that computer. A share the user installs to is asked when they install, not at the start.
    if (root.isEmpty || root.startsWith(r'\\') || root.startsWith('//') || !fs.dirExists(root)) {
      return 0;
    }
    var n = 0;
    for (final (dir, key) in lib.lostFolders(root)) {
      final d = catalog.byKey(GameKeys.norm(key));
      if (d == null) {
        continue;
      }
      final files = fs.files(dir);
      final dirs = fs.dirs(dir);
      final onlyMarker = dirs.isEmpty && (files.isEmpty || (files.length == 1 && files.single == gameMarker));
      if (onlyMarker) {
        continue;
      }
      final e = LibraryEntry(id: _id(d.key))
        ..title = d.name
        ..gameKey = d.key
        ..path = dir;
      // the program of its free client, when one of the game's manifests names a file that is there
      final hit = _matchManifestExe(dir, clientsFor(clients, d.key));
      if (hit != null) {
        final (m, found) = hit;
        e
          ..exePath = found
          ..workingDirectory = m.startInInstall ? dir : ''
          ..clientName = m.name
          ..connectArgs = m.connect;
        if (e.launchOptions.trim().isEmpty && m.options.isNotEmpty) {
          e.launchOptions = m.options;
        }
      }
      if (e.exePath.isNotEmpty) {
        lib.undismissEntry(e);
        clearDismissedModsForExe(e.exePath);
      }
      lib.entries.add(e);
      n++;
    }
    if (n > 0) {
      lib.save();
      touched();
    }
    return n;
  }

  /// Matches a non-Steam client manifest executable inside [dir], preferring direct paths before nested [findProgram] lookup.
  (ClientManifest, String)? _matchManifestExe(String dir, Iterable<ClientManifest> manifests, {String preferClient = ''}) {
    final list = <ClientManifest>[
      for (final m in manifests)
        if (m.steamApp == 0 && m.exe.isNotEmpty) m,
    ];
    if (list.isEmpty) {
      return null;
    }
    if (preferClient.isNotEmpty) {
      final want = preferClient.toLowerCase();
      list.sort((a, b) {
        final am = a.name.toLowerCase() == want ? 0 : 1;
        final bm = b.name.toLowerCase() == want ? 0 : 1;
        return am.compareTo(bm);
      });
    }
    for (final m in list) {
      final direct = pjoin(dir, m.exe);
      if (fs.exists(direct)) {
        return (m, direct);
      }
    }
    for (final m in list) {
      final found = findProgram(fs, dir, pname(m.exe));
      if (found != null && found.isNotEmpty) {
        return (m, found);
      }
    }
    return null;
  }

  /// Find installed games, all at once (tests, the core's own callers); [findInstalledAsync] is the one the windows use.
  /// When [respectDismissed] is true (automatic startup rescan), entries the user explicitly removed are skipped.
  /// When [respectDismissed] is false (manual "Find installed games"), saved dismissals are cleared first.
  int findInstalled({bool respectDismissed = false}) {
    final found = _FoundCount();
    _findSteps(found, respectDismissed: respectDismissed).forEach((_) {});
    return found.n;
  }

  Future<int>? _finding;
  bool _findingRespectedDismissed = false;

  /// True while [findInstalledAsync] runs (08 G12a).
  bool get finding => _finding != null;

  /// 08 G12a: the same search in steps of at most 8 ms with the event loop served between them; a second call while
  /// one runs gets the running one's result. If a startup rescan is running when the user triggers a manual scan,
  /// waits for the startup scan and then runs the manual scan.
  Future<int> findInstalledAsync({bool respectDismissed = false, String reason = 'manual'}) {
    final active = _finding;
    if (active != null) {
      if (!respectDismissed && _findingRespectedDismissed) {
        return active.then((_) => findInstalledAsync(respectDismissed: false, reason: reason));
      }
      return active;
    }
    _findingRespectedDismissed = respectDismissed;
    return _finding = _findAsync(respectDismissed: respectDismissed, reason: reason).whenComplete(() {
      _finding = null;
      _findingRespectedDismissed = false;
    });
  }

  Future<int> _findAsync({required bool respectDismissed, required String reason}) async {
    final totalSw = DebugLog.enabled ? (Stopwatch()..start()) : null;
    final found = _FoundCount();
    final addedNames = DebugLog.enabled ? <String>[] : null;
    final skipped = <int>[0];
    final clock = Stopwatch()..start();
    for (final _ in _findSteps(found, respectDismissed: respectDismissed, addedNames: addedNames, skippedDismissed: skipped)) {
      if (clock.elapsedMilliseconds >= 6) {
        await Future<void>.delayed(const Duration(milliseconds: 4));
        clock.reset();
      }
    }
    if (DebugLog.enabled && totalSw != null) {
      final names = addedNames ?? const <String>[];
      final shown = names.length <= 12 ? names.join(',') : '${names.take(12).join(',')},+${names.length - 12}';
      DebugLog.log(
        'lib',
        'scan reason=$reason added=[$shown] count=${found.n} skippedDismissed=${skipped[0]} ms=${totalSw.elapsedMilliseconds}',
      );
    }
    return found.n;
  }

  Iterable<void> _findSteps(
    _FoundCount found, {
    required bool respectDismissed,
    List<String>? addedNames,
    List<int>? skippedDismissed,
  }) sync* {
    void noteAdded(String name) {
      if (addedNames != null && name.isNotEmpty) addedNames.add(name);
    }
    void noteSkipped() {
      if (skippedDismissed != null) skippedDismissed[0]++;
    }
    yield null;
    var upgraded = false;
    final clearedDismissed = !respectDismissed && lib.dismissed.isNotEmpty;
    if (clearedDismissed) {
      lib.clearDismissed();
    }
    final syncedMods = _syncInstalledMods(respectDismissed: respectDismissed, saveAndTouch: false);
    if (syncedMods > 0) {
      found.n += syncedMods;
      noteAdded('mods:$syncedMods');
    }
    final finder = GameFinder(catalog, fs, registry: registry, versions: versions);
    final exes = [for (final e in lib.entries) e.exePath];
    for (final f in finder.findNewSteps(exes)) {
      yield null;
      if (f == null || lib.hasProgram(f.exe)) {
        continue;
      }
      if (respectDismissed && lib.isDismissedExe(f.exe)) {
        noteSkipped();
        continue;
      }
      lib.undismissExe(f.exe);
      clearDismissedModsForExe(f.exe);
      lib.entries.addAll(_entriesFor(finder, f.def, f.exe, title: finder.foundTitle(f)));
      noteAdded(f.def.key);
      found.n++;
    }
    try {
      for (final app in steam.installedSteps()) {
        yield null;
        if (app == null) {
          continue;
        }
        // G12: app 70 (or standalone GoldSrc mod apps 10/20/30/40/50/60/80) adds Steam Half-Life (hl.exe or hl_linux) and its mods, app 225840 is Sven Co-op.
        var hlExe = '';
        if (app.id == 70 || _steamGoldSrcModApps.containsKey(app.id)) {
          final hl = catalog.byKey('halflife_steam');
          final hlWin = pjoin(app.dir, 'hl.exe');
          final hlLin = pjoin(app.dir, 'hl_linux');
          hlExe = fs.exists(hlWin) ? hlWin : (fs.exists(hlLin) ? hlLin : '');
          if (hl != null && hlExe.isNotEmpty && !lib.hasProgram(hlExe)) {
            if (respectDismissed && (lib.isDismissedSteam(app.id) || lib.isDismissedExe(hlExe))) {
              noteSkipped();
              if (app.id == 70) continue;
            } else {
              lib.undismissExe(hlExe);
              clearDismissedModsForExe(hlExe);
              lib.entries.addAll(_entriesFor(finder, hl, hlExe));
              noteAdded(hl.key);
              found.n++;
              if (app.id == 70) continue;
            }
          }
        }
        final goldMod = _steamGoldSrcModApps[app.id];
        if (goldMod != null) {
          if (lib.entries.any((e) => e.gameKey == 'halflife_steam' && lib.modOf(e).toLowerCase() == goldMod)) {
            continue;
          }
          if (respectDismissed && hlExe.isNotEmpty && (lib.isDismissedExe(hlExe) || _isModDismissed(pnorm(hlExe), goldMod))) {
            noteSkipped();
            continue;
          }
        }
        final d = catalog.games.where((g) => g.steamApp == app.id).firstOrNull;
        if (d == null) {
          continue;
        }
        if (lib.entries.any((e) => e.gameKey == d.key && e.exePath.isNotEmpty && inSteamApps(e.exePath))) {
          continue;
        }
        if (respectDismissed && lib.isDismissedSteam(app.id)) {
          noteSkipped();
          continue;
        }
        final existingStub = lib.entries
            .where((e) => e.steamAppId == app.id && e.exePath.isEmpty && (d.key != 'svencoop' || e.gameKey == 'svencoop'))
            .firstOrNull;
        final hasSteamEntry = lib.entries.any((e) {
          if (e.steamAppId != app.id) return false;
          if (d.key != 'svencoop') return true;
          final exeName = pname(e.exePath.trim()).toLowerCase();
          return e.gameKey == 'svencoop' && exeName != 'hl.exe' && exeName != 'hl_linux';
        });
        if (d.key == 'svencoop') {
          final svenExe = steam.appExecutable(app, 'svencoop.exe') ?? steam.appExecutable(app, 'svencoop_linux');
          if (svenExe != null) {
            if (lib.hasProgram(svenExe)) {
              continue;
            }
            if (respectDismissed && lib.isDismissedExe(svenExe)) {
              noteSkipped();
              continue;
            }
            lib.undismissExe(svenExe);
            clearDismissedModsForExe(svenExe);
            if (existingStub != null && !existingStub.manual) {
              existingStub
                ..exePath = svenExe
                ..path = app.dir
                ..modVersion = finder.standaloneModVersion(svenExe, d);
              if (existingStub.launchOptions.trim().isEmpty) {
                existingStub.launchOptions = _templates.defaultOptions(d);
              }
              noteAdded(d.key);
              found.n++;
              continue;
            }
            if (hasSteamEntry) continue;
            lib.entries.add(
              LibraryEntry(id: _id(d.key))
                ..title = d.name
                ..gameKey = d.key
                ..exePath = svenExe
                ..path = app.dir
                ..steamAppId = app.id
                ..modVersion = finder.standaloneModVersion(svenExe, d)
                ..launchOptions = _templates.defaultOptions(d),
            );
            noteAdded(d.key);
            found.n++;
            continue;
          }
        }
        if (d.key == 'projectzomboid' &&
            steam.windows &&
            d.steamExe != null &&
            d.steamExe!.isNotEmpty &&
            existingStub != null &&
            existingStub.gameKey == d.key &&
            _isUntouchedSteamStub(existingStub)) {
          final pzExe = steam.appExecutable(app, d.steamExe!);
          if (pzExe != null && !lib.hasProgram(pzExe)) {
            if (respectDismissed && lib.isDismissedExe(pzExe)) {
              noteSkipped();
              continue;
            }
            lib.undismissExe(pzExe);
            clearDismissedModsForExe(pzExe);
            existingStub
              ..exePath = pzExe
              ..path = pdir(pzExe)
              ..joinLauncher = ''
              ..launchOptions = _templates.defaultOptions(d);
            upgraded = true;
            continue;
          }
        }
        if (hasSteamEntry) {
          continue;
        }
        if (d.steamExe != null && d.steamExe!.isNotEmpty && (d.key != 'projectzomboid' || steam.windows)) {
          final mpExe = steam.appExecutable(app, d.steamExe!);
          if (mpExe != null) {
            if (lib.hasProgram(mpExe)) {
              continue;
            }
            if (respectDismissed && lib.isDismissedExe(mpExe)) {
              noteSkipped();
              continue;
            }
            lib.undismissExe(mpExe);
            clearDismissedModsForExe(mpExe);
            final entry = LibraryEntry(id: _id(d.key))
              ..title = d.name
              ..gameKey = d.key
              ..exePath = mpExe
              ..path = pdir(mpExe)
              ..steamAppId = app.id
              ..joinLauncher = ''
              ..launchOptions = _templates.defaultOptions(d);
            if (d.key != 'projectzomboid') {
              entry
                ..useSteam = false
                ..launcher = '';
            }
            lib.entries.add(entry);
            noteAdded(d.key);
            found.n++;
            continue;
          }
        }
        if (d.key == 'garrysmod') {
          final gmodExe = steam.appExecutable(app, 'bin/win64/gmod.exe') ??
              steam.appExecutable(app, 'gmod.exe') ??
              steam.appExecutable(app, 'hl2.exe');
          if (gmodExe != null) {
            if (lib.hasProgram(gmodExe)) {
              continue;
            }
            if (respectDismissed && lib.isDismissedExe(gmodExe)) {
              noteSkipped();
              continue;
            }
            lib.undismissExe(gmodExe);
            clearDismissedModsForExe(gmodExe);
            lib.entries.add(
              LibraryEntry(id: _id(d.key))
                ..title = d.name
                ..gameKey = d.key
                ..exePath = gmodExe
                ..path = app.dir
                ..steamAppId = app.id
                ..launchOptions = _templates.defaultOptions(d),
            );
            noteAdded(d.key);
            found.n++;
            continue;
          }
        }
        if (respectDismissed && lib.isDismissedUnderDir(app.dir)) {
          noteSkipped();
          continue;
        }
        lib.entries.add(
          LibraryEntry(id: _id(d.key))
            ..title = d.name
            ..gameKey = d.key
            ..steamAppId = app.id,
        );
        noteAdded(d.key);
        found.n++;
      }
    } on Object {
      // no Steam on this computer
    }
    // G14: scan GOG, Epic Games, Ubisoft Connect, and EA App folders for known game executables.
    try {
      final launchers = LauncherIds(fs, registry: registry);
      final envProgramData = Platform.isWindows ? (Platform.environment['ProgramData'] ?? '').trim() : '';
      final programData = envProgramData.isNotEmpty ? envProgramData : r'C:\ProgramData';
      final dirs = <String>[
        for (final (_, dir) in launchers.gog()) if (dir.isNotEmpty) dir,
        if (Platform.isWindows)
          for (final (_, dir) in launchers.epic(pjoin(programData, r'Epic\EpicGamesLauncher\Data\Manifests'))) if (dir.isNotEmpty) dir,
        for (final (_, dir) in launchers.ubisoft()) if (dir.isNotEmpty) dir,
      ];
      const subDirs = ['', 'System', 'System64', 'Binaries', 'bin', 'Bin64', 'bin32', 'Main'];
      for (final dir in dirs.take(300)) {
        yield null;
        for (final sub in subDirs) {
          final folder = sub.isEmpty ? dir : pjoin(dir, sub);
          for (final file in fs.files(folder).take(80)) {
            if (!file.toLowerCase().endsWith('.exe')) continue;
            final rawExe = pjoin(folder, file);
            final exe = rawExe.contains('~') ? fs.realPath(rawExe) : rawExe;
            if (lib.hasProgram(exe)) continue;
            if (respectDismissed && lib.isDismissedExe(exe)) {
              noteSkipped();
              continue;
            }
            final def = finder.defForExe(exe);
            if (def == null) continue;
            lib.undismissExe(exe);
            clearDismissedModsForExe(exe);
            lib.entries.addAll(_entriesFor(finder, def, exe));
            noteAdded(def.key);
            found.n++;
          }
        }
      }
    } on Object {
      // non-Steam launchers unavailable
    }
    if (found.n > 0 || upgraded) {
      detectVersions();
      lib.save();
      touched();
    } else if (clearedDismissed) {
      lib.save();
    }
  }

  bool _isUntouchedSteamStub(LibraryEntry e) =>
      e.exePath.isEmpty &&
      !e.manual &&
      !lib.isRenamed(e.id) &&
      e.launchOptions.trim().isEmpty &&
      e.iconFile.isEmpty &&
      !e.iconCustom &&
      e.customVersion.isEmpty &&
      e.goldVersion.isEmpty &&
      e.showVersion == null &&
      e.listed == null &&
      e.listMods == null &&
      e.useSteam == null &&
      (e.launcher == null || e.launcher!.isEmpty) &&
      (e.joinLauncher == null || e.joinLauncher!.isEmpty) &&
      (e.launchIds == null || e.launchIds!.isEmpty) &&
      (e.joinParams == null || e.joinParams!.isEmpty) &&
      e.joinExtra.trim().isEmpty &&
      e.connectArgs.trim().isEmpty &&
      e.workingDirectory.trim().isEmpty &&
      e.playerName.trim().isEmpty &&
      e.configPath.trim().isEmpty;

  /// The game of a program file (G16), null when not recognised.
  GameDef? recognize(String exe) {
    try {
      return GameFinder(catalog, fs, registry: registry, versions: versions).defForExe(exe);
    } on Object {
      return null;
    }
  }

  /// Add Game to Library with a checked program file (G16 recognition is the Games window's); [title] defaults to the game.
  JoinEntry? addExe(GameDef d, String exe, {String? title}) {
    final full = exe.contains('~') ? fs.realPath(exe) : exe;
    lib.undismissExe(full);
    clearDismissedModsForExe(full);
    if (lib.hasProgram(full)) {
      syncInstalledMods(respectDismissed: false, onlyExe: full);
      return libraryJoinEntries(lib, clients: clients, incompatReason: incompatReasonOf)
          .where((e) => pnorm(e.exe) == pnorm(full))
          .firstOrNull;
    }
    final typed = (title ?? '').trim();
    final finder = GameFinder(catalog, fs, registry: registry, versions: versions);
    var effectiveDef = d;
    if (d.key == 'halflife_steam' || d.key == 'halflife_won') {
      final base = pname(full).toLowerCase();
      if (base == 'hl.exe' || base == 'hl_linux') {
        final normPath = full.replaceAll(r'\', '/').toLowerCase();
        final isSteamPath = normPath.contains('/steamapps/');
        final proto = versions.protocolOfExe(full);
        final looksCsBeta = csBetaGameDirForEntry(JoinEntry(id: '', title: '', exe: full)).isNotEmpty;
        if (d.key == 'halflife_steam' && !isSteamPath && ((proto > 0 && proto < 47) || (proto == 0 && looksCsBeta))) {
          effectiveDef = catalog.byKey('halflife_won') ?? d;
        } else if (d.key == 'halflife_won' && (isSteamPath || proto >= 47)) {
          effectiveDef = catalog.byKey('halflife_steam') ?? d;
        }
      }
    }
    final useDefaultTitle = typed.isEmpty || typed == d.name || typed == effectiveDef.name;
    final resolvedTitle = useDefaultTitle && pname(full).toLowerCase() == 'cstrike.exe'
        ? finder.foundTitle(FoundGame(effectiveDef, full))
        : (useDefaultTitle ? null : typed);
    final l = _entriesFor(
      finder,
      effectiveDef,
      full,
      title: resolvedTitle,
      manual: true,
    );
    for (final e in l) {
      lib.undismissEntry(e);
      if (e.exePath.isNotEmpty && e.clientName.isEmpty) {
        e.buildVersion = _detectEntryBuildVersion(e);
      }
    }
    lib.entries.addAll(l);
    lib.save();
    touched();
    return joinEntryOf(l.first, clients: clients);
  }

  late final JoinTemplates _templates = JoinTemplates(catalog);

  String _xashCs16DefaultOptions() =>
      clientsFor(clients, 'counterstrike16')
          .where((m) => m.steamApp == 0 && isXash3DExe(m.exe) && m.options.isNotEmpty)
          .firstOrNull
          ?.options ??
      '-game cstrike -nointro -console +http_useragent Half-Life';

  static String _exactExeKey(String path) =>
      Platform.isWindows ? pnorm(path) : path.trim().replaceAll(r'\', '/').replaceFirst(RegExp(r'/+$'), '');

  /// The entries a program file brings (G18): hl.exe its base game and every mod folder beside it, titled by its version;
  /// a Quake engine executable its base game and mod folders; another program itself. Each starts with the default
  /// parameters of its game's template.
  /// [title]: the name of the first entry when the user or the search gave one.
  List<LibraryEntry> _entriesFor(GameFinder finder, GameDef d, String exe, {String? title, bool manual = false}) {
    final xash = isXash3DExe(exe);
    final def = (xash && d.key == 'counterstrike16') ? _xashCs16DefaultOptions() : _templates.defaultOptions(d);
    final gold = GameFinder.isGoldSrcExe(exe, d);
    final quake = !gold && GameFinder.isQuakeModExe(d);
    final client = sourcePortClientName(d.key, exe);
    final rows = gold
        ? finder.goldSrcEntrySpecs(exe, d)
        : (quake
            ? finder.quakeEntrySpecs(exe, d)
            : <({String title, String launchOptions, String modVersion})>[
                (title: title ?? d.name, launchOptions: '', modVersion: finder.standaloneModVersion(exe, d)),
              ]);
    return <LibraryEntry>[
      for (final (i, r) in rows.indexed)
        LibraryEntry(id: _id(d.key))
          ..title = i == 0 && title != null && !((gold || quake) && title == d.name) ? title : r.title
          ..exePath = exe
          ..gameKey = d.key
          ..path = pdir(exe)
          ..clientName = client
          ..launchOptions = <String>[r.launchOptions, def].where((x) => x.isNotEmpty).join(' ')
          ..modVersion = r.modVersion
          ..manual = manual,
    ];
  }

  /// Entries made before these rules: a hl.exe entry still named like its game gets its version title;
  /// once (marker file in the data folder) every entry without parameters gets its template's defaults.
  void repairEntries({List<String>? repairedLog}) {
    final finder = GameFinder(catalog, fs, registry: registry, versions: versions);
    final marker = pjoin(lib.folder, 'defaults-v1');
    final first = !fs.exists(marker);
    // 07 J1g: QuakeWorld opens the console on startup (+set cl_onload console, parsed early by Cbuf_AddEarlyCommands); migrate once
    final qwMarker = pjoin(lib.folder, 'qw-console-v3');
    final qwFirst = !fs.exists(qwMarker);
    // 08 G13c: an empty Join servers with saved next to a Steam start was a default, not a choice: never set, once
    final joinMarker = pjoin(lib.folder, 'join-launcher-v1');
    final joinFirst = !fs.exists(joinMarker);
    var changed = false;
    void noteRepair(String tag) {
      if (repairedLog != null && !repairedLog.contains(tag)) repairedLog.add(tag);
    }
    // Expand Windows 8.3 short paths (e.g. COUNTE~2 -> Counter-Strike) and drop auto-detected duplicates they caused.
    final expandedShortIds = <String>{};
    for (final e in lib.entries) {
      if (e.exePath.contains('~')) {
        final full = fs.realPath(e.exePath);
        if (full != e.exePath) {
          e.exePath = full;
          expandedShortIds.add(e.id);
          changed = true;
        }
      }
      if (e.path.contains('~')) {
        final full = fs.realPath(e.path);
        if (full != e.path) {
          e.path = full;
          expandedShortIds.add(e.id);
          changed = true;
        }
      }
      if (e.workingDirectory.contains('~')) {
        final full = fs.realPath(e.workingDirectory);
        if (full != e.workingDirectory) {
          e.workingDirectory = full;
          changed = true;
        }
      }
    }
    if (expandedShortIds.isNotEmpty) {
      noteRepair('shortPaths:${expandedShortIds.length}');
      final seen = <String>{};
      final drop = <String>{};
      for (final e in lib.entries) {
        if (e.exePath.isEmpty) continue;
        final sig = '${e.gameKey}|${pnorm(e.exePath)}|${e.launchOptions.trim().toLowerCase()}';
        if (!seen.add(sig) && expandedShortIds.contains(e.id) && !e.manual && e.iconFile.isEmpty && !lib.isRenamed(e.id)) {
          drop.add(e.id);
        }
      }
      if (drop.isNotEmpty) {
        lib.entries.removeWhere((e) => drop.contains(e.id));
        changed = true;
      }
    }
    // Drop stale incomplete entries left behind by failed or cancelled installs whose executable is missing.
    final staleIncomplete = <LibraryEntry>[
      for (final e in lib.entries)
        if (e.incomplete && (e.exePath.isEmpty || !fs.exists(e.exePath))) e,
    ];
    if (staleIncomplete.isNotEmpty) {
      noteRepair('staleIncomplete:${staleIncomplete.length}');
      for (final e in staleIncomplete) {
        lib.entries.remove(e);
        if (e.path.isNotEmpty && fs.dirExists(e.path)) {
          try {
            final files = fs.files(e.path);
            final dirs = fs.dirs(e.path);
            final onlyMarker = dirs.isEmpty && (files.isEmpty || (files.length == 1 && files.single == gameMarker));
            if (onlyMarker) {
              fs.delete(pjoin(e.path, gameMarker));
              fs.deleteTree(e.path);
            }
          } on Object {
            // best-effort cleanup of stale empty install folder
          }
        }
      }
      changed = true;
    }
    // Avoid duplicate Steam GoldSrc mod entries (CS 1.6, TFC, DoD, DMC, OpFor, Ricochet, CZ)
    // when Half-Life (Steam) already has the corresponding -game <mod> entry.
    final presentSteamMods = <String>{
      for (final e in lib.entries)
        if (e.gameKey == 'halflife_steam' && e.exePath.isNotEmpty && lib.modOf(e).isNotEmpty) lib.modOf(e).toLowerCase(),
    };
    if (presentSteamMods.isNotEmpty) {
      final before = lib.entries.length;
      lib.entries.removeWhere((e) {
        final mod = _steamGoldSrcModApps[e.steamAppId];
        return mod != null && e.exePath.isEmpty && presentSteamMods.contains(mod);
      });
      if (lib.entries.length != before) {
        noteRepair('dupSteamMods:${before - lib.entries.length}');
        changed = true;
      }
    }
    // Remove clean unedited exe-less Steam stub duplicates (e.g. SteamAppId 225840 alongside svencoop.exe)
    // directly from lib.entries so they are never recorded in dismissed.
    final beforeStubs = lib.entries.length;
    lib.entries.removeWhere((e) => lib.sameSteamInstall(e) && _isUntouchedSteamStub(e));
    if (lib.entries.length != beforeStubs) {
      noteRepair('dupSteamStubs:${beforeStubs - lib.entries.length}');
      changed = true;
    }
    for (final e in lib.entries) {
      if (joinFirst && e.launcher == 'steam' && e.joinLauncher == '') {
        e.joinLauncher = null;
        changed = true;
      }
      if (qwFirst && e.gameKey == 'quakeworld') {
        var opts = e.launchOptions
            .replaceAll(RegExp(r'(?:^|\s)\+toggleconsole(?=\s|$)'), '')
            .replaceAll(RegExp(r'(?:^|\s)\+cl_onload\s+console(?=\s|$)', caseSensitive: false), '')
            .trim();
        if (!opts.toLowerCase().contains('cl_onload')) {
          opts = opts.isEmpty ? '+set cl_onload console' : '+set cl_onload console $opts';
        }
        if (opts != e.launchOptions) {
          e.launchOptions = opts;
          changed = true;
        }
      }
      // OpenArena is its own game (protocol 71, 08 G24a), no client of Quake 3: an old entry moves over
      if (e.gameKey == 'quake3' && e.clientName == 'OpenArena' && catalog.byKey('openarena') != null) {
        e
          ..gameKey = 'openarena'
          ..clientName = clientsFor(clients, 'openarena').where((m) => m.steamApp == 0).firstOrNull?.name ?? e.clientName;
        if (e.title == catalog.byKey('quake3')!.name) {
          e.title = catalog.byKey('openarena')!.name;
        }
        changed = true;
      }
      if ((isXash3DEntry(e) || e.gameKey == 'counterstrike16') &&
          e.clientName.trim().toLowerCase() == 'cs16client (xash3d)') {
        e.clientName = 'Xash3D FWGS';
        changed = true;
      }
      if (isXash3DEntry(e) && e.buildVersion != null && e.buildVersion!.isNotEmpty) {
        e.buildVersion = '';
        changed = true;
      }
      // Safe idempotent modVersion & canonical title migration (runs BEFORE redundant-version cleanup so customVersion is preserved).
      if (e.exePath.isNotEmpty && !e.exePath.startsWith(r'\\') && !e.exePath.startsWith('//') && fs.exists(e.exePath)) {
        if (_refreshModVersion(finder, e)) {
          noteRepair('modVersion');
          changed = true;
        }
        final dMig = catalog.byKey(e.gameKey);
        final modMig = lib.modOf(e);
        if (dMig != null && modMig.isNotEmpty && GameFinder.isGoldSrcExe(e.exePath, dMig) && !GameFinder.isCsTitleVersionedMod(modMig)) {
          if (!e.manual && !lib.isRenamed(e.id)) {
            final existingTailMatch = versionTailRx.firstMatch(e.title);
            if (existingTailMatch != null) {
              var ver = versions.goldVersionOf(e.exePath);
              if (ver.isEmpty && dMig.key == 'halflife_won') {
                ver = RegExp(r'\(WON\s+([0-9.]+)\)$').firstMatch(e.title)?.group(1) ?? '';
              }
              final info = finder.goldModInfo(modMig, dMig, ver, hlDir: pdir(e.exePath), exe: e.exePath);
              final oldBase = e.title.replaceFirst(versionTailRx, '').trim();
              final newBase = info.title.replaceFirst(versionTailRx, '').trim();
              final protoMig = versions.protocolOf(ver) > 0
                  ? versions.protocolOf(ver)
                  : (dMig.key == 'halflife_won' ? 46 : 48);
              final legacyShown = finder.templates.modDisplay(modMig, proto: protoMig, version: ver);
              final legacyTail = ' ($modMig)';
              final legacyBase = legacyShown.toLowerCase().endsWith(legacyTail.toLowerCase())
                  ? legacyShown.substring(0, legacyShown.length - legacyTail.length)
                  : legacyShown;
              if (oldBase.toLowerCase() != newBase.toLowerCase() &&
                  GameFinder.isLegacyGeneratedGoldModTitle(
                    oldBase,
                    modMig,
                    newBase,
                    modVersion: info.modVersion,
                    legacyDisplay: legacyBase,
                  )) {
                // Keep the entry's existing engine tail verbatim (preserving manual WON versions in title).
                e.title = '$newBase${existingTailMatch.group(0)!}';
                noteRepair('modTitle');
                changed = true;
              }
            }
          }
        } else if (dMig != null && dMig.key == 'quake3' && modMig.toLowerCase() == 'q3tc045') {
          if (!e.manual && !lib.isRenamed(e.id) && e.title == 'True Combat 0.45') {
            e.title = finder.quakeModInfo(modMig, dMig).title;
            noteRepair('modTitle');
            changed = true;
          }
        }
      }
      if (e.exePath.isNotEmpty) {
        final modFolder = lib.modOf(e);
        if (modFolder.isNotEmpty) {
          final shownName = lib.shownTitle(e);
          final canCleanCustom = !e.manual && !lib.isRenamed(e.id);
          if (isXash3DEntry(e)) {
            if (e.clientName.isEmpty) {
              final baseClient = lib.baseOf(e)?.clientName.trim() ?? '';
              e.clientName = baseClient.isNotEmpty ? baseClient : 'Xash3D FWGS';
              changed = true;
            }
            if (e.showVersion == null) {
              e.showVersion = true;
              changed = true;
            }
            if (canCleanCustom &&
                e.customVersion.isNotEmpty &&
                (isRedundantTitleVersion(shownName, e.customVersion) ||
                    (e.clientRelease.isNotEmpty && e.customVersion.toLowerCase() == e.clientRelease.toLowerCase()))) {
              e.customVersion = '';
              changed = true;
            }
            if (e.buildVersion != null &&
                e.buildVersion!.isNotEmpty &&
                (isRedundantTitleVersion(shownName, e.buildVersion!) ||
                    (e.clientRelease.isNotEmpty && e.buildVersion!.toLowerCase() == e.clientRelease.toLowerCase()))) {
              e.buildVersion = '';
              changed = true;
            }
          } else if (GameFinder.isGoldSrcExe(e.exePath, catalog.byKey(e.gameKey))) {
            if (canCleanCustom && e.customVersion.isNotEmpty && isRedundantTitleVersion(shownName, e.customVersion)) {
              e.customVersion = '';
              changed = true;
            }
            if (e.buildVersion != null &&
                e.buildVersion!.isNotEmpty &&
                isRedundantTitleVersion(shownName, e.buildVersion!)) {
              e.buildVersion = '';
              changed = true;
            }
          }
        }
      }
      if (!e.incomplete &&
          e.exePath.isEmpty &&
          e.path.isNotEmpty &&
          !e.path.startsWith(r'\\') &&
          !e.path.startsWith('//') &&
          e.steamAppId == 0 &&
          e.gameKey.isNotEmpty) {
        final hit = _matchManifestExe(e.path, clientsFor(clients, e.gameKey), preferClient: e.clientName);
        if (hit != null) {
          final (m, found) = hit;
          e
            ..exePath = found
            ..clientName = m.name
            ..workingDirectory = e.workingDirectory.isNotEmpty ? e.workingDirectory : (m.startInInstall ? e.path : '')
            ..connectArgs = e.connectArgs.isNotEmpty ? e.connectArgs : m.connect;
          if (e.launchOptions.trim().isEmpty && m.options.isNotEmpty) {
            e.launchOptions = m.options;
          }
          changed = true;
        }
      }
      if (e.exePath.isNotEmpty && e.clientName.isEmpty) {
        final inferred = sourcePortClientName(e.gameKey, e.exePath);
        if (inferred.isNotEmpty) {
          e.clientName = inferred;
          changed = true;
        }
      }
      final d = catalog.byKey(e.gameKey);
      if (d == null || e.exePath.isEmpty) {
        continue;
      }
      // the join arguments of an installed client follow its manifest (Odamex: the password after the address, 07 J1c)
      final m = e.clientName.isEmpty ? null : clientsFor(clients, e.gameKey).where((x) => x.name == e.clientName).firstOrNull;
      if (m != null && m.connect.isNotEmpty && e.connectArgs.isNotEmpty && e.connectArgs != m.connect) {
        e.connectArgs = m.connect;
        changed = true;
      }
      if (GameFinder.isGoldSrcExe(e.exePath, d)) {
        final mod = lib.modOf(e);
        if (mod.isEmpty && e.title == d.name) {
          final t = finder.goldBaseTitle(d, versions.goldVersionOf(e.exePath));
          if (t != e.title) {
            e.title = t;
            changed = true;
          }
        } else if (mod.isNotEmpty && !e.manual && !lib.isRenamed(e.id)) {
          final modLow = mod.toLowerCase();
          final stripped = e.title.replaceFirst(versionTailRx, '').trim();
          final localExe = !e.exePath.startsWith(r'\\') && !e.exePath.startsWith('//') && fs.exists(e.exePath);
          final recheckCstrike = modLow == 'cstrike' &&
              (d.key == 'halflife_xash3d' || d.key == 'halflife_steam') &&
              localExe;
          final recheckRicochet = modLow == 'ricochet' && stripped.toLowerCase() == 'ricochet 1';
          final unknownMod = localExe && stripped.toLowerCase() == modLow && !finder.templates.hasModName(mod);
          if (recheckRicochet && !localExe) {
            final existingTail = versionTailRx.firstMatch(e.title)?.group(0) ?? '';
            final nextTitle = 'Ricochet$existingTail';
            if (nextTitle != e.title) {
              e.title = nextTitle;
              changed = true;
            }
          } else if (localExe && (unknownMod || recheckCstrike || recheckRicochet)) {
            var ver = versions.goldVersionOf(e.exePath);
            if (ver.isEmpty && d.key == 'halflife_won') {
              ver = RegExp(r'\(WON\s+([0-9.]+)\)$').firstMatch(e.title)?.group(1) ?? '';
            }
            final t = finder.goldModTitle(mod, d, ver, hlDir: pdir(e.exePath), exe: e.exePath);
            final newStripped = t.replaceFirst(versionTailRx, '').trim();
            final okUpdate = recheckRicochet || newStripped.toLowerCase() != modLow;
            if (okUpdate && t != e.title) {
              e.title = t;
              changed = true;
            }
          }
        }
      } else if (pname(e.exePath).toLowerCase() == 'cstrike.exe' &&
          !lib.isRenamed(e.id) &&
          (e.title == d.name || e.title.replaceFirst(versionTailRx, '').trim() == 'Half-Life') &&
          !e.exePath.startsWith(r'\\') &&
          !e.exePath.startsWith('//')) {
        final t = finder.foundTitle(FoundGame(d, e.exePath));
        if (t != e.title) {
          e.title = t;
          changed = true;
        }
      }
      if (first) {
        final def = _templates.defaultOptions(d);
        final mod = lib.modOf(e);
        final only = e.launchOptions.trim();
        if (def.isNotEmpty && (only.isEmpty || (mod.isNotEmpty && only == GameFinder.modOption('-game', mod)))) {
          e.launchOptions = <String>[only, def].where((x) => x.isNotEmpty).join(' ');
          changed = true;
        }
      }
    }
    // Deduplicate broken legacy CS 1.6 Xash3D pairs (counterstrike16 + auto-generated halflife_xash3d -game cstrike)
    // sharing the exact same xash3d executable, while preserving legitimate user-created counterstrike16 copies.
    final xashCs16ByExe = <String, LibraryEntry>{};
    for (final e in lib.entries) {
      if (e.gameKey == 'counterstrike16' && isXash3DExe(e.exePath)) {
        final modLow = lib.modOf(e).toLowerCase();
        if (modLow.isEmpty || modLow == 'cstrike') {
          final exeKey = _exactExeKey(e.exePath);
          final prev = xashCs16ByExe[exeKey];
          if (prev == null || (lib.modOf(prev).isEmpty && modLow == 'cstrike')) {
            xashCs16ByExe[exeKey] = e;
          }
        }
      }
    }
    if (xashCs16ByExe.isNotEmpty) {
      final dropIds = <String>{};
      for (final kv in xashCs16ByExe.entries) {
        final exeKey = kv.key;
        final keep = kv.value;
        var dropped = false;
        var droppedOpts = '';
        for (final other in lib.entries) {
          if (other.id == keep.id || other.manual || other.iconFile.isNotEmpty || lib.isRenamed(other.id)) continue;
          if (other.title.endsWith(' (copy)')) continue;
          if (!isXash3DExe(other.exePath) || _exactExeKey(other.exePath) != exeKey) continue;
          final otherMod = lib.modOf(other).toLowerCase();
          final isDupAutoMod = other.gameKey == 'halflife_xash3d' && otherMod == 'cstrike';
          if (isDupAutoMod) {
            if (droppedOpts.isEmpty && other.launchOptions.trim().isNotEmpty) {
              droppedOpts = other.launchOptions.trim();
            }
            dropIds.add(other.id);
            dropped = true;
          }
        }
        if (dropped) {
          final curOpts = keep.launchOptions.trim();
          if (curOpts.isEmpty) {
            keep.launchOptions = droppedOpts.isNotEmpty ? droppedOpts : _xashCs16DefaultOptions();
          } else if (lib.modOf(keep).isEmpty) {
            keep.launchOptions = '-game cstrike $curOpts';
          }
          keep.clientName = 'Xash3D FWGS';
        }
      }
      if (dropIds.isNotEmpty) {
        lib.entries.removeWhere((e) => dropIds.contains(e.id));
        noteRepair('dupXashCs16:${dropIds.length}');
        changed = true;
      }
    }
    for (final (once, path) in [(first, marker), (qwFirst, qwMarker), (joinFirst, joinMarker)]) {
      if (!once) {
        continue;
      }
      try {
        fs.mkdirs(lib.folder);
        fs.writeAtomic(path, const <int>[]);
      } on Object {
        // asked again at the next start
      }
    }
    _pruneDismissedModsForAbsentExes();
    if (changed) {
      if (repairedLog != null && repairedLog.isEmpty) {
        repairedLog.add('entries');
      }
      _invalidateDerived();
      lib.save();
    }
  }

  /// Program icons of installed entries (08 G19c): GameIcon names ("file:...") by entry id.
  final Map<String, String> programIcons = {};
  bool _readingIcons = false;
  bool _readAgain = false;

  /// Programs read without a usable icon (id and stamp): not read again until they change.
  final Set<String> _noProgramIcon = <String>{};

  /// How many program files were read for an icon (checks).
  int programIconReads = 0;

  /// The program icon of [game] (by name): its base entry's, else any entry's; '' when none was read.
  String programIcon(String game, {String entry = ''}) {
    final d = catalog.byName(game);
    if (d == null) {
      return '';
    }
    // 08 G19e: one install's program only
    if (entry.isNotEmpty) {
      return programIcons[entry] ?? '';
    }
    var any = '';
    for (final e in lib.entries) {
      final n = e.gameKey == d.key ? programIcons[e.id] ?? '' : '';
      if (n.isNotEmpty && lib.modOf(e).isEmpty) {
        return n;
      }
      if (any.isEmpty) {
        any = n;
      }
    }
    return any;
  }

  /// Reads the icon of every installed Windows program whose game ships no own picture ([shipped] by game name) and that
  /// has no picture of the user's (08 G19c): PE icon resources only, bounded (`peIconOf`, 256 MB), off the UI thread;
  /// kept as `exe-ID-STAMP-32.png` and `-16.png` in [dir], read again only when the program changes. An entry whose
  /// program changed to one without an icon, is gone or no longer qualifies loses the icon it had (G19d). The number of
  /// new ones.
  Future<int> readProgramIcons(String dir, bool Function(String game) shipped, {Future<RgbaImage?> Function(Uint8List bytes) decode = decodeIcon}) async {
    if (_readingIcons) {
      // a library change during a read: read once more after it (G19d)
      _readAgain = true;
      return 0;
    }
    _readingIcons = true;
    var n = 0;
    var shown = false;
    void drop(String id) => shown = programIcons.remove(id) != null || shown;
    try {
      for (final e in List<LibraryEntry>.of(lib.entries)) {
        final d = catalog.byKey(e.gameKey);
        // a picture of the user's wins (G19): the program icon stays for a Reset
        if (e.iconFile.isNotEmpty) {
          continue;
        }
        if (d == null || e.incomplete || !e.exePath.toLowerCase().endsWith('.exe') || shipped(d.name)) {
          drop(e.id);
          continue;
        }
        // a program on another computer is not read for a picture (S-44)
        if (e.exePath.startsWith(r'\\') || e.exePath.startsWith('//')) {
          drop(e.id);
          continue;
        }
        final stamp = _programStamp(e.exePath);
        if (stamp == null) {
          drop(e.id);
          continue;
        }
        final id = 'exe-${e.id.replaceAll(RegExp('[^A-Za-z0-9-]'), '').toLowerCase()}-$stamp';
        final base = '$dir${Platform.pathSeparator}$id';
        if (File('$base-16.png').existsSync() && File('$base-32.png').existsSync()) {
          shown = programIcons[e.id] != 'file:$base' || shown;
          programIcons[e.id] = 'file:$base';
          continue;
        }
        if (_noProgramIcon.contains(id)) {
          drop(e.id);
          continue;
        }
        final exe = e.exePath;
        programIconReads++;
        final icon = await Isolate.run(() => peIconOf(const IoLibFs(), exe));
        final img = icon == null ? null : await decode(icon.png);
        if (img == null) {
          if (_noProgramIcon.length < 5000) {
            _noProgramIcon.add(id);
          }
          drop(e.id);
          continue;
        }
        final pngs = await scaledIcon(img);
        final (path, _) = saveIcon(pngs, dir, id, write: (p, b) {
          Directory(dir).createSync(recursive: true);
          File(p).writeAsBytesSync(b, flush: true);
        });
        if (path != null) {
          programIcons[e.id] = userIconName(path);
          n++;
        }
      }
    } on Object {
      // no program icon this time
    } finally {
      _readingIcons = false;
    }
    if (n > 0 || shown) {
      touched();
    }
    if (_readAgain) {
      _readAgain = false;
      unawaited(readProgramIcons(dir, shipped, decode: decode));
    }
    return n;
  }

  /// Size and change time of a program as a short stamp; null when it is not there.
  static String? _programStamp(String exe) {
    try {
      final st = File(exe).statSync();
      if (st.type != FileSystemEntityType.file) {
        return null;
      }
      var h = 0x811c9dc5;
      for (final c in '${st.size}:${st.modified.millisecondsSinceEpoch}'.codeUnits) {
        h = ((h ^ c) * 0x01000193) & 0xFFFFFFFF;
      }
      return h.toRadixString(16).padLeft(8, '0');
    } on Object {
      return null;
    }
  }
}

class _FoundCount {
  int n = 0;
}

/// Extracts `-rodir <path>` from a base Xash3D entry's launch options so newly discovered
/// Xash3D mod folders inherit the shared read-only Half-Life asset directory.
String _inheritedXashRodirOption(String baseLaunchOptions) {
  final tokens = splitOptions(baseLaunchOptions);
  for (var i = 0; i + 1 < tokens.length; i++) {
    if (tokens[i].toLowerCase() == '-rodir') {
      final dir = tokens[i + 1].trim();
      if (dir.isNotEmpty && !dir.startsWith('-') && !dir.startsWith('+')) {
        return quoteArgs(<String>['-rodir', dir]);
      }
    }
  }
  return '';
}
