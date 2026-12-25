import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:rehlsw_core/io.dart' as cio;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'check_run.dart';

export 'version.dart';

/// The arguments the program reads: a start with a rehlsw: link takes the link only (16 X74), so a link a launcher hands over
/// without quoting adds no switch (`--shot=PATH`, `--bright` ...). The runner does the same before the app starts.
List<String> startArgs(List<String> args) {
  final link = args.where(DeepLink.looks).firstOrNull;
  return link == null ? args : <String>[link];
}

/// Where the program finds its shipped data and keeps the user's files.
class AppPaths {
  const AppPaths({required this.shipped, required this.icons, required this.data, required this.user});

  /// Shipped `data/` (games, blacklists, lang).
  final String shipped;

  /// Folder of the 16 px game icons.
  final String icons;

  /// Data folder of 13 S1 to S6 (old files, usergames).
  final String data;

  /// The program's files: settings.json, favorites.json, history.json, servers.cache.json.
  final String user;

  /// Release build: `data/shipped` next to the program (copied by the CMake install step);
  /// developer run: the repository's `data/` and `assets/icons/games` above the program or the working folder.
  static AppPaths resolve() {
    final exe = File(Platform.resolvedExecutable).parent.path;
    String? root;
    final bundled = '$exe/data/shipped';
    if (File('$bundled/games/index.yml').existsSync()) {
      root = bundled;
    }
    String? icons = root == null ? null : '$root/icons/games';
    if (root == null && !kReleaseMode) {
      for (final start in <String>[exe, Directory.current.path]) {
        var d = Directory(start);
        for (var i = 0; i < 10; i++) {
          if (File('${d.path}/data/games/index.yml').existsSync()) {
            root = '${d.path}/data';
            icons = '${d.path}/assets/icons/games';
            break;
          }
          final up = d.parent;
          if (up.path == d.path) {
            break;
          }
          d = up;
        }
        if (root != null) {
          break;
        }
      }
    }
    final xdg = (Platform.environment['XDG_CONFIG_HOME'] ?? '').trim();
    final linuxProfile = xdg.isNotEmpty && xdg.startsWith('/')
        ? '$xdg/rehlsw'
        : '${Platform.environment['HOME'] ?? exe}/.config/rehlsw';
    final profile = Platform.isWindows
        ? '${Platform.environment['APPDATA'] ?? exe}\\reHLSW'
        : linuxProfile;
    final folders = plat.DataFolders.resolve(
      dataOverride: plat.envVar(Platform.environment, 'DATA'),
      program: Platform.resolvedExecutable,
      profile: profile,
      fs: const plat.IoFs(),
      pid: pid,
    );
    return AppPaths(shipped: root ?? '$exe/data/shipped', icons: icons ?? '$exe/data/shipped/icons/games', data: folders.data, user: folders.user);
  }
}

const String _copyNote = '# A COPY of a games file that ships with reHLSW, for reading. reHLSW does not read it and overwrites it at every start.\n'
    '# Your own games: ../usergames/ (see index.yml there).\n\n';

/// 01 rule 47: a readable copy of the shipped game files in `games/` of the data folder (never read back), written when it
/// differs, copies of files no longer shipped removed; the `usergames/` templates once (never overwritten).
void writeCatalogCopies(plat.Fs fs, String shipped, String data) {
  const max = 4 * 1024 * 1024;
  final idx = fs.read('$shipped/games/index.yml', max: max);
  if (idx == null) {
    return;
  }
  final names = ['index.yml', ...indexNames(utf8.decode(idx, allowMalformed: true), 'games/index.yml', null)];
  final dir = '$data/games';
  try {
    fs.mkdirs(dir);
    for (final n in names) {
      final b = n == 'index.yml' ? idx : fs.read('$shipped/games/$n', max: max);
      if (b == null) {
        continue;
      }
      final want = [...utf8.encode(_copyNote), ...b];
      final have = fs.read('$dir/$n', max: max + 4096);
      if (have == null || have.length != want.length || utf8.decode(have, allowMalformed: true) != utf8.decode(want, allowMalformed: true)) {
        fs.writeAtomic('$dir/$n', want);
      }
    }
    final keep = {for (final n in names) n.toLowerCase()};
    for (final f in fs.list(dir).take(1000)) {
      if (f.toLowerCase().endsWith('.yml') && !keep.contains(f.toLowerCase())) {
        fs.delete('$dir/$f');
      }
    }
    for (final rel in const ['index.yml', 'example_quake.yml', 'usericons/README.txt']) {
      final to = '$data/usergames/$rel';
      final b = fs.exists(to) ? null : fs.read('$shipped/usergames/$rel', max: 65536);
      if (b != null) {
        fs.mkdirs(plat.parentOf(to));
        fs.writeAtomic(to, b);
      }
    }
  } on Object {
    // a read only data folder: no copies (13 S6)
  }
}

/// 03 rule 35: the user's `trusted-certs.txt` of the data folder (read at each use, 100 KB at most); '' when missing.
String _trusted(String data) {
  try {
    final f = File('$data/trusted-certs.txt');
    return f.existsSync() && f.lengthSync() <= 100000 ? f.readAsStringSync() : '';
  } on Object {
    return '';
  }
}

/// Catalog, settings and the network of one program run.
class AppEnv {
  AppEnv({
    required this.paths,
    required this.catalog,
    required this.store,
    required this.query,
    this.blacklists,
    this.portHints = const {},
    this.gameSpyNames = const {},
    this.onCloseNetwork,
  });

  final AppPaths paths;
  final Catalog catalog;
  final plat.SettingsStore store;
  final QueryEnv query;
  final Blacklists? blacklists;
  final void Function()? onCloseNetwork;

  /// Detection by address (02 rules 79, 80): `port-hints.json` and `gamespy-names.json` of the shipped data.
  final Map<String, String> portHints, gameSpyNames;

  plat.Settings get settings => store.current;

  /// Closes the pooled network HTTP client on exit.
  void closeNetwork() => onCloseNetwork?.call();

  /// Real files and the real network. [errorLine]: where a settings file that cannot be read or written is told
  /// (main: errors.log; a window program has no stderr, a line written there throws).
  static AppEnv load(AppPaths paths, {void Function(String)? errorLine}) {
    final catalog = Catalog.build(cio.DirCatalogFiles(paths.shipped, userDir: paths.data));
    final store = plat.SettingsStore(fs: const plat.IoFs(), dir: paths.user, errorLine: errorLine)..load();
    final clock = cio.SystemClock();
    final ioNet = cio.IoNetwork(clock, allowOwnHttp: false);
    final texts = <String, String>{};
    for (final (file, _, _) in knownBlacklists) {
      final f = File('${paths.shipped}/$file');
      if (f.existsSync() && f.lengthSync() <= blacklistMaxText) {
        texts[file] = f.readAsStringSync();
      }
    }
    // a broken or held table is left out: bytes that are no UTF-8 must not stop the start
    String? shipped(String file) {
      try {
        final f = File('${paths.shipped}/$file');
        return f.existsSync() && f.lengthSync() <= 4 << 20 ? utf8.decode(f.readAsBytesSync(), allowMalformed: true) : null;
      } on FileSystemException {
        return null;
      }
    }

    return AppEnv(
      paths: paths,
      portHints: detectTable(shipped('port-hints.json')),
      gameSpyNames: detectTable(shipped('gamespy-names.json')),
      catalog: catalog,
      store: store,
      query: QueryEnv(catalog: catalog, net: CheckRun.current.network(ioNet), clock: clock, trustedPins: (host) => trustedPinsOf(_trusted(paths.data), host)),
      blacklists: Blacklists.fromTexts(texts),
      onCloseNetwork: () => ioNet.close(force: true),
    );
  }
}
