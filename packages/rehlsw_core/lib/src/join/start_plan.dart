/// The one planned start (07-join-launch J10b to J10e): Launch, a join, the desktop shortcut and the example of the
/// Options window ask [planStart]; nothing else decides between the program and Steam or builds a command line.
library;

import '../catalog/game_def.dart';
import '../library/library_fs.dart' show inSteamApps;
import '../library/library_steam.dart' show goldSrcApps;
import '../masters/quake_masters.dart' show goldSrcEngineApps;
import '../query/goldsrc.dart' show isRehldsWonVersion;
import '../query/rehldswon.dart';
import 'join_args.dart';
import 'join_flow.dart' show ProcessLauncher;
import 'join_templates.dart';
import 'vrising_connect.dart';

/// The server side of a planned join: the join arguments (07 J1) and what a Steam link needs.
class JoinTarget {
  const JoinTarget(
    this.args, {
    this.ipv4,
    this.port = 0,
    this.gamePort = 0,
    this.queryPort = 0,
    this.password = '',
    this.locked = false,
    this.persistenceVersion = vrisingDefaultPersistenceVersion,
    this.folder = '',
    this.game = '',
  });
  final List<String> args;

  /// The server's IPv4 for steam://connect (a name resolved by the caller); null = not known.
  final String? ipv4;

  /// The port Steam asks: the query port when known (J16).
  final int port;

  /// The server's game port for URI encoders that separate game and query ports (falls back to [port] when 0).
  final int gamePort;

  /// The server's query port (0 when unknown).
  final int queryPort;

  final String password, folder, game;

  /// True when the server is password-protected.
  final bool locked;

  /// V Rising PersistenceVersion (default 4).
  final int persistenceVersion;
}

enum StartKind { program, steam, none }

/// What starts: a program with its arguments and folder, a Steam link, or nothing with the reason.
class StartPlan {
  const StartPlan.program(LaunchSpec this.spec, {this.joinArgs = const []})
      : kind = StartKind.program,
        url = '',
        steamApp = 0,
        steamExe = '',
        steamArgs = const [],
        reason = '',
        note = '';
  const StartPlan.steam(
    this.url,
    this.steamApp, {
    this.spec,
    this.joinArgs = const [],
    this.note = '',
    this.steamExe = '',
    this.steamArgs = const [],
  })  : kind = StartKind.steam,
        reason = '';
  const StartPlan.none(this.reason)
      : kind = StartKind.none,
        spec = null,
        url = '',
        steamApp = 0,
        steamExe = '',
        steamArgs = const [],
        note = '',
        joinArgs = const [];

  final StartKind kind;
  final LaunchSpec? spec;
  final String url, reason;
  final int steamApp;

  /// Local executable and effective launch arguments associated with a [StartKind.steam] plan.
  final String steamExe;
  final List<String> steamArgs;

  /// Said after the start when something of the entry could not go along (J10d: the launch options did not fit the
  /// Steam link); '' = nothing to say.
  final String note;

  /// The join arguments inside this start (empty for Launch): the tail of the program's arguments or of a run link.
  final List<String> joinArgs;

  bool get canStart => kind != StartKind.none;
  bool get bySteam => kind == StartKind.steam;

  /// The start as one line for a log or a table: program, arguments and folder, the link, or the reason.
  String get line => switch (kind) {
        StartKind.program => '${spec!.file} ${quoteArgs(spec!.args)}'.trim(),
        StartKind.steam => spec != null ? '${spec!.file} ${quoteArgs(spec!.args)}'.trim() : url,
        StartKind.none => reason,
      };

  /// The join part as the Options window shows it (07 J1h): the arguments after the launch options; a steam://connect
  /// link whole (no argument is passed then); the arguments of a run link or `-applaunch` command.
  String get joinShown {
    String shown(List<String> a) => a.map((x) => x.contains(' ') ? '"$x"' : x).join(' ');
    if (kind == StartKind.steam) return (spec != null || (url.startsWith('steam://run/') && joinArgs.isNotEmpty)) ? shown(joinArgs) : url;
    return kind == StartKind.program ? shown(joinArgs) : '';
  }
}

const String noProgramText = 'No program to start. Choose it in Options.';
const String incompleteText = 'The install is not finished.';
const String steamNotOpenText = 'Steam could not be opened. Is Steam installed?';
const String steamModsTooLongText =
    'Too many mods for a Steam URL. Open the game through its launcher or make sure Steam is installed locally.';
const String steamManualModReplacedText = 'Launch options already set -mod=. Server mods will be used instead.';
const String optionsDroppedText = 'Started without the launch options: they do not fit a Steam link.';
const String warmPasswordNotSentText = 'Password could not be sent to the running game. Enter it in-game.';

/// hl.exe or hl_linux inside a Steam library: its mods are Steam apps of their own (08 G13).
bool isSteamGoldSrcExe(String exe) {
  final p = exe.replaceAll('/', r'\').toLowerCase();
  return p.contains(r'\steamapps\common\') && (p.endsWith(r'\hl.exe') || p.endsWith(r'\hl_linux'));
}

/// Steam Half-Life and its hl.exe mods (excluding standalone Sven Co-op 5).
const Set<String> hlExeSteamModKeys = {'halflife_steam', 'counterstrike16', 'cs_cz', 'dod_13', 'tfc'};

/// Steam Half-Life and its official GoldSrc mods (including CS 1.6, CZ, DoD, TFC, Sven Co-op).
const Set<String> steamGoldSrcDirectKeys = {'halflife_steam', 'counterstrike16', 'cs_cz', 'dod_13', 'tfc', 'svencoop'};

/// Resolves an exe-less Steam GoldSrc mod stub (e.g. `counterstrike16`, `steamAppId: 10`, `exe: ''`) to a local
/// Steam `hl.exe` with `-game <mod>` when one is available in [allEntries] or via [findSteamHlExe], preserving any
/// user launch options. Returns [e] unchanged when it already has an executable, is not a Steam GoldSrc mod, or no
/// local Steam `hl.exe` is found (allowing `planStart` to fall back to `steam://run/<appId>//...`).
JoinEntry resolveSteamGoldSrcEntry(
  JoinEntry e,
  List<JoinEntry> allEntries, {
  String Function()? findSteamHlExe,
}) {
  final isSteamGoldMod = hlExeSteamModKeys.contains(e.gameKey) || goldSrcEngineApps.contains(e.steamAppId);
  if (e.exe.trim().isNotEmpty || !isSteamGoldMod) return e;
  final hlEntry = allEntries.where((x) => isSteamGoldSrcExe(x.exe) && x.gameKey == 'halflife_steam').firstOrNull ??
      allEntries.where((x) => isSteamGoldSrcExe(x.exe)).firstOrNull;
  var resolvedExe = hlEntry?.exe.trim() ?? '';
  if (resolvedExe.isEmpty) resolvedExe = findSteamHlExe?.call().trim() ?? '';
  if (resolvedExe.isEmpty) return e;
  var resolvedOpts = e.launchOptions.trim();
  if (resolvedOpts.isEmpty && hlEntry != null && isGenericHalfLifeEntry(hlEntry) && hlEntry.launchOptions.trim().isNotEmpty) {
    final inherited = splitOptions(hlEntry.launchOptions);
    for (var i = inherited.length - 2; i >= 0; i--) {
      if (inherited[i] == '-game') inherited.removeRange(i, i + 2);
    }
    resolvedOpts = quoteArgs(inherited);
  }
  if (modOfLaunch(resolvedOpts).isEmpty) {
    final mod = switch (e.gameKey) {
      'counterstrike16' => 'cstrike',
      'cs_cz' => 'czero',
      'dod_13' => 'dod',
      'tfc' => 'tfc',
      _ => goldSrcApps.entries
              .where((kv) => kv.value == e.steamAppId && goldSrcEngineApps.contains(kv.value) && kv.key != 'valve')
              .firstOrNull
              ?.key ??
          '',
    };
    if (mod.isNotEmpty) {
      resolvedOpts = resolvedOpts.isEmpty ? '-game $mod' : '-game $mod $resolvedOpts';
    }
  }
  return e.copyWith(exe: resolvedExe, launchOptions: resolvedOpts, useSteam: false, direct: true);
}

/// Steam Half-Life and its mods (incl. CS 1.6) with a local executable default to joining servers directly via the
/// executable on cold start (unless the user explicitly chose Steam in Game Options).
bool joinsDirectGoldSrc(JoinEntry e, [GameDef? def]) =>
    e.exe.trim().isNotEmpty &&
    (isSteamGoldSrcExe(e.exe) ||
        steamGoldSrcDirectKeys.contains(e.gameKey) ||
        goldSrcEngineApps.contains(e.steamAppId) ||
        (def != null && steamGoldSrcDirectKeys.contains(def.key)));

/// True when [e] is a Steam GoldSrc installation with a local executable (never WON, Xash3D, or standalone non-Steam).
bool isSteamGoldSrcEntry(JoinEntry e) {
  if (e.exe.trim().isEmpty || isXash3dEntry(e) || e.gameKey == 'halflife_won') return false;
  if (isSteamGoldSrcExe(e.exe)) return true;
  return isSteamInstallEntry(e) &&
      (steamGoldSrcDirectKeys.contains(e.gameKey) || goldSrcEngineApps.contains(e.steamAppId));
}

/// Shared or wrapper process names that must never match a specific Steam AppID by bare name alone.
const Set<String> sharedSteamProcessNames = {
  'hl',
  'hl.exe',
  'hl_linux',
  'hl2',
  'hl2.exe',
  'hl2_linux',
  'hl2_win64',
  'hl2_win64.exe',
  'hl2_osx',
  'cstrike.exe',
  'steam',
  'steam.exe',
  'steamwebhelper',
  'steamwebhelper.exe',
  'wine',
  'wine64',
  'wineserver',
  'reaper',
  'bwrap',
};

/// Standalone GoldSrc, Source 1, and Source 2 Steam AppIDs whose own base mod folder is implied by the AppID.
const Map<int, String> ownBaseModBySteamApp = {
  10: 'cstrike',
  20: 'tfc',
  30: 'dod',
  40: 'dmc',
  50: 'gearbox',
  60: 'ricochet',
  70: 'valve',
  80: 'czero',
  100: 'czeror',
  130: 'bshift',
  225840: 'svencoop',
  240: 'cstrike',
  300: 'dod',
  320: 'hl2mp',
  440: 'tf',
  500: 'left4dead',
  550: 'left4dead2',
  730: 'csgo',
  4465480: 'csgo',
  4000: 'garrysmod',
  17500: 'zps',
  17510: 'ageofchivalry',
  17520: 'synergy',
  17570: 'pvkii',
  17580: 'dystopia',
  17710: 'nucleardawn',
  17740: 'empires',
  70000: 'dinodday',
  222880: 'insurgency',
  224260: 'nmrih',
  253530: 'fortressforever',
  265630: 'fof',
  362890: 'bms',
};

/// Matches [procName] (Windows process name or 15-char Linux `/proc/<pid>/comm`) against [exeName] case-insensitively.
bool matchesProcessName(String procName, String exeName) {
  final p = procName.trim().toLowerCase();
  final base = exeName.trim().replaceAll(r'\', '/').split('/').last.toLowerCase();
  if (p.isEmpty || base.isEmpty) return false;
  final pStem = p.endsWith('.exe') ? p.substring(0, p.length - 4) : p;
  final stem = base.endsWith('.exe') ? base.substring(0, base.length - 4) : base;
  if (p == base || p == stem || pStem == stem) return true;
  if (p.length == 15) {
    if (base.length > 15 && p == base.substring(0, 15)) return true;
    if (stem.length > 15 && p == stem.substring(0, 15)) return true;
  }
  return false;
}

/// True when [exe] names a unique (non-shared) game executable currently present in [running].
bool isUniqueSteamExeRunning(String exe, Set<String> running) {
  if (running.isEmpty) return false;
  final base = exe.trim().replaceAll(r'\', '/').split('/').last.toLowerCase();
  if (base.isEmpty) return false;
  final stem = base.endsWith('.exe') ? base.substring(0, base.length - 4) : base;
  if (sharedSteamProcessNames.contains(base) || sharedSteamProcessNames.contains(stem)) return false;
  for (final raw in running) {
    if (matchesProcessName(raw, base)) return true;
  }
  return false;
}

/// True when [running] reports the target GoldSrc executable of [exe] as already running (case-insensitive,
/// matching both full filenames like `hl.exe` / `hl_linux` and Windows extension-stripped names like `hl` / `svencoop`).
bool isGoldSrcExeRunning(String exe, Set<String> running) {
  if (running.isEmpty) return false;
  final base = exe.trim().replaceAll(r'\', '/').split('/').last.toLowerCase();
  if (base.isEmpty) return false;
  final stem = base.endsWith('.exe') ? base.substring(0, base.length - 4) : base;
  final isHl = base == 'hl.exe' || base == 'hl_linux';
  final isSven = base == 'svencoop.exe' || base == 'svencoop_linux';
  for (final raw in running) {
    final p = raw.trim().toLowerCase();
    if (p.isEmpty) continue;
    final pStem = p.endsWith('.exe') ? p.substring(0, p.length - 4) : p;
    if (p == base || pStem == stem) return true;
    if (isHl && (p == 'hl_linux' || pStem == 'hl')) return true;
    if (isSven && (p == 'svencoop_linux' || pStem == 'svencoop')) return true;
  }
  return false;
}

final RegExp _appId = RegExp(r'^[1-9]\d{0,9}$');

/// The Steam app typed as "Steam app ID" (08 G23d: 1 to 10 digits); 0 = none.
int typedSteamApp(String id) => _appId.hasMatch(id.trim()) ? int.parse(id.trim()) : 0;

/// True when [e] represents a Steam installation (app ID, Steam launch flag, or executable below `steamapps`).
bool isSteamInstallEntry(JoinEntry e) =>
    e.steamAppId > 0 || e.useSteam || e.startSteam || typedSteamApp(e.launcherId) > 0 || inSteamApps(e.exe);

/// True when [def] requires Steam to start its anti-cheat (BattlEye / EAC) for Steam installs, so launching the bare
/// game binary directly must be blocked.
bool requiresSteamAntiCheat(JoinEntry e, GameDef? def) =>
    def != null && def.antiCheat && def.steamApp > 0 && isSteamInstallEntry(e);

/// Builds a `steam.exe -applaunch <app> <args...>` process launch spec.
LaunchSpec steamAppLaunchSpec(String steamExe, int app, List<String> args) {
  final i = steamExe.replaceAll(r'\', '/').lastIndexOf('/');
  final dir = i > 0 ? steamExe.substring(0, i) : '';
  return LaunchSpec(steamExe, ['-applaunch', '$app', ...args], dir);
}

/// The Steam app of an entry (J10c): for a Steam hl.exe/hl_linux, resolves strictly within [goldSrcEngineApps]
/// using the effective local mod folder (else 70, never routing hl.exe mods to standalone apps like 225840);
/// otherwise its own app id, the id typed in the options, or (when Steam was chosen or required by anti-cheat)
/// the game's; 0 = none known.
int steamAppOf(JoinEntry e, GameDef? def, {String folder = '', bool chosen = false}) {
  if (isSteamGoldSrcExe(e.exe)) {
    final rawEntryMod = modOfLaunch(e.launchOptions).trim().toLowerCase();
    final serverMod = folder.trim().toLowerCase();
    final entryMod = (rawEntryMod == 'valve' && serverMod.isNotEmpty && serverMod != 'valve') ? '' : rawEntryMod;
    final effectiveMod = (entryMod.isNotEmpty &&
            (serverMod.isEmpty || entryMod == serverMod || isRenamedGoldSrcModFolder(entryMod, serverMod)))
        ? entryMod
        : (serverMod.isNotEmpty ? serverMod : entryMod);
    final modApp = goldSrcApps[effectiveMod];
    if (modApp != null && goldSrcEngineApps.contains(modApp)) return modApp;
    if (effectiveMod.isEmpty) {
      if (goldSrcEngineApps.contains(e.steamAppId)) return e.steamAppId;
      final typed = typedSteamApp(e.launcherId);
      if (goldSrcEngineApps.contains(typed)) return typed;
      if (def != null && goldSrcEngineApps.contains(def.steamApp)) return def.steamApp;
    }
    return 70;
  }
  if (e.steamAppId > 0) return e.steamAppId;
  if (typedSteamApp(e.launcherId) > 0) return typedSteamApp(e.launcherId);
  if (requiresSteamAntiCheat(e, def)) return def!.steamApp;
  return chosen && def != null ? def.steamApp : 0;
}

/// Strips redundant `-game <mod>` pairs when [app] is a standalone Steam app whose own base mod is `<mod>`.
List<String> stripOwnSteamGameArg(int app, List<String> args) {
  final ownMod = ownBaseModBySteamApp[app];
  if (ownMod == null || args.length < 2) return List<String>.of(args);
  final out = <String>[];
  for (var i = 0; i < args.length; i++) {
    if (args[i].toLowerCase() == '-game' && i + 1 < args.length && args[i + 1].toLowerCase() == ownMod) {
      i++;
      continue;
    }
    out.add(args[i]);
  }
  return out;
}

/// The launch options as a Steam launch carries them (J10d): strips `-game <mod>` only when [app] is a standalone
/// Steam app whose own base mod is `<mod>`, preserving `-game <mod>` for base apps (HL 70, CS:S 240 cspromod,
/// Source SDK Base 243750/218/215/220).
List<String> steamOptions(int app, String options) => stripOwnSteamGameArg(app, splitOptions(options));

/// The link Launch opens: `steam://rungameid/N`, with options `steam://run/N//OPTIONS/`; options that do not fit a link
/// (over its limit) are left out.
String steamStartUrl(int app, String options) {
  final t = steamOptions(app, options);
  return (t.isEmpty ? null : steamRunUrl(app, t)) ?? 'steam://rungameid/$app';
}

/// Does a join of [e] go by Steam (08 G13c)? No program: always. Anti-cheat Steam installs: always. A launcher game set
/// to direct starts its program (unless anti-cheat requires Steam). Explicit `useSteam` on GoldSrc entries is respected.
bool joinsBySteam(JoinEntry e, {bool launcherDirect = false, GameDef? def}) =>
    e.exe.trim().isEmpty ||
    requiresSteamAntiCheat(e, def) ||
    def?.key == 'vrising' ||
    (e.useSteam && !launcherDirect);

/// Plans the start of [e] (J10b): Launch when [join] is null, else a join with its arguments. [def] is the game started
/// (the server's game for a join). [launcherDirect]: a launcher game set to Start the game directly (J7).
/// [steamClientExe]: local Steam binary (`steam.exe` / `steam`) used to run `-applaunch <app> <args...>` directly
/// without the 1500-char URL limit or Steam confirmation prompt; null falls back to `steam://run/...`.
/// [warmRunning]: true when the target Steam app is already running, so Steam-connect games use `steam://connect`.
StartPlan planStart(
  JoinEntry e, {
  GameDef? def,
  JoinTarget? join,
  bool launcherDirect = false,
  required bool windows,
  String? steamClientExe,
  bool warmRunning = false,
  bool isCod4x = false,
}) {
  if (e.incomplete) return const StartPlan.none(incompleteText);
  if (def != null && def.key == 'vrising' && join != null) {
    final app = steamAppOf(e, def, chosen: true);
    final gp = join.gamePort > 0 ? join.gamePort : join.port;
    final url = (app > 0 && join.ipv4 != null)
        ? vrisingConnectUrl(
            ipv4: join.ipv4!,
            gamePort: gp,
            queryPort: join.queryPort,
            expectPassword: join.locked,
            persistenceVersion: join.persistenceVersion,
            appId: app,
          )
        : null;
    if (url == null) return const StartPlan.none('Not a valid address.');
    return StartPlan.steam(
      url,
      app,
      joinArgs: const [],
      steamExe: e.exe,
    );
  }
  final hasExe = e.exe.trim().isNotEmpty;
  final antiCheatSteam = requiresSteamAntiCheat(e, def);
  final chosen = join == null ? e.startSteam : e.useSteam;
  final steam = join == null
      ? (!hasExe || e.startSteam || antiCheatSteam)
      : joinsBySteam(e, launcherDirect: launcherDirect, def: def);
  final isCod4 = def?.key == 'callofduty4' || e.gameKey == 'callofduty4';
  final stripCodFs = def?.key.startsWith('callofduty') == true || e.gameKey.startsWith('callofduty');
  if (steam) {
    final joinMod = join == null ? '' : modOfArgs(join.args);
    final folderHint = join == null
        ? modOfLaunch(e.launchOptions)
        : (joinMod.isNotEmpty ? joinMod : (join.folder.isNotEmpty ? join.folder : modOfLaunch(e.launchOptions)));
    final app = steamAppOf(e, def, folder: folderHint, chosen: chosen);
    if (app > 0) {
      final steamArgs = join == null
          ? splitOptions(e.launchOptions)
          : launchSpec(
              e,
              join.args,
              windows: true,
              stripFsGame: stripCodFs,
            ).args;
      if (join == null) {
        final opts = steamOptions(app, e.launchOptions);
        if (isCod4) {
          final err = cod4CommandLineError(opts, isCod4x: isCod4x);
          if (err != null) return StartPlan.none(err);
        }
        final steamBin = steamClientExe?.trim() ?? '';
        if (opts.isNotEmpty && steamBin.isNotEmpty) {
          return StartPlan.steam(
            '',
            app,
            spec: steamAppLaunchSpec(steamBin, app, opts),
            joinArgs: const [],
            steamExe: e.exe,
            steamArgs: opts,
          );
        }
        final (url, dropped) = _steamLaunchUrl(app, e.launchOptions);
        return StartPlan.steam(
          url,
          app,
          joinArgs: const [],
          note: dropped ? optionsDroppedText : '',
          steamExe: e.exe,
          steamArgs: dropped ? const [] : opts,
        );
      }
      final res = _steamJoin(
        e,
        def,
        app,
        join,
        steamClientExe: steamClientExe,
        warmRunning: warmRunning,
      );
      if (isCod4) {
        final effectiveArgs = res.steamArgs ?? steamArgs;
        final err = cod4CommandLineError(effectiveArgs, isCod4x: isCod4x);
        if (err != null) return StartPlan.none(err);
      }
      if (res.spec != null || res.url != null) {
        return StartPlan.steam(
          res.url ?? '',
          app,
          spec: res.spec,
          joinArgs: res.joinArgs,
          note: res.note,
          steamExe: e.exe,
          steamArgs: res.steamArgs ?? steamArgs,
        );
      }
      if (res.tooLongForUrl) {
        return const StartPlan.none(steamModsTooLongText);
      }
      return const StartPlan.none(steamNotOpenText);
    }
    if (antiCheatSteam) return const StartPlan.none(steamNotOpenText);
    if (!hasExe) return const StartPlan.none(noProgramText);
  }
  final spec = launchSpec(
    e,
    join?.args,
    windows: windows,
    stripFsGame: stripCodFs,
  );
  if (isCod4) {
    final gameArgs = (spec.file == 'wine' && spec.args.isNotEmpty) ? spec.args.sublist(1) : spec.args;
    final err = cod4CommandLineError(gameArgs, isCod4x: isCod4x);
    if (err != null) return StartPlan.none(err);
  }
  return StartPlan.program(
    spec,
    joinArgs: join?.args ?? const [],
  );
}

/// The link of Launch and whether the launch options had to stay behind (they did not fit the link).
(String, bool) _steamLaunchUrl(int app, String options) {
  final t = steamOptions(app, options);
  final run = t.isEmpty ? null : steamRunUrl(app, t);
  return (run ?? 'steam://rungameid/$app', t.isNotEmpty && run == null);
}

/// The Steam join transport: `steam.exe -applaunch` when available for run-joins and cold joins with options or
/// passwords (no 1500-char limit or Steam dialog), else `steam://run/<app>//<args>/` fallback; warm starts and
/// optionless passwordless Source/GoldSrc joins use `steam://connect/<ip>:<port>`.
({String? url, LaunchSpec? spec, String note, bool tooLongForUrl, List<String> joinArgs, List<String>? steamArgs}) _steamJoin(
  JoinEntry e,
  GameDef? def,
  int app,
  JoinTarget j, {
  String? steamClientExe,
  bool warmRunning = false,
}) {
  // Resolve -game precedence against the raw options and join args first, then strip redundant own base -game.
  ({String? url, LaunchSpec? spec, String note, bool tooLongForUrl, List<String> joinArgs, List<String>? steamArgs}) run() {
    var o = splitOptions(e.launchOptions);
    var jArgs = List<String>.of(j.args);
    if (jArgs.any((a) => a.toLowerCase() == '-game')) {
      final entryMod = modOfArgs(o);
      final joinMod = modOfArgs(jArgs);
      final keep = entryMod.isNotEmpty &&
          joinMod.isNotEmpty &&
          isRenamedGoldSrcModFolder(entryMod, joinMod);
      if (keep) {
        jArgs = withoutGameArg(jArgs);
      } else {
        o = withoutGameArg(o);
      }
    }
    o = stripOwnSteamGameArg(app, o);
    jArgs = stripOwnSteamGameArg(app, jArgs);
    if (jArgs.any((a) => a.toLowerCase().startsWith('-mod='))) {
      o.removeWhere((a) => a.toLowerCase().startsWith('-mod='));
    }
    if (hasFsGameArg(jArgs) || def?.key.startsWith('callofduty') == true || e.gameKey.startsWith('callofduty')) {
      o = withoutFsGameArg(o);
    }
    final effectiveArgs = [...o, ...jArgs];
    final steamBin = steamClientExe?.trim() ?? '';
    if (steamBin.isNotEmpty) {
      return (
        url: null,
        spec: steamAppLaunchSpec(steamBin, app, effectiveArgs),
        note: '',
        tooLongForUrl: false,
        joinArgs: jArgs,
        steamArgs: effectiveArgs,
      );
    }
    final all = o.isEmpty ? null : steamRunUrl(app, effectiveArgs);
    if (all != null) {
      return (url: all, spec: null, note: '', tooLongForUrl: false, joinArgs: jArgs, steamArgs: effectiveArgs);
    }
    final fallback = jArgs.isEmpty ? 'steam://rungameid/$app' : steamRunUrl(app, jArgs);
    final tooLong = fallback == null && jArgs.any((a) => a.toLowerCase().startsWith('-mod='));
    return (
      url: fallback,
      spec: null,
      note: o.isNotEmpty ? optionsDroppedText : '',
      tooLongForUrl: tooLong,
      joinArgs: jArgs,
      steamArgs: o.isNotEmpty ? jArgs : effectiveArgs,
    );
  }

  if (def != null && (steamRuns(def) || steamNoConnect.contains(def.key))) {
    return run();
  }
  final hasSteamOpts = steamOptions(app, e.launchOptions).isNotEmpty;
  final strippedJoin = stripOwnSteamGameArg(app, j.args);
  final hasExtraJoinArgs = strippedJoin.any((a) => a.toLowerCase() == '-game') ||
      strippedJoin.length > 2 ||
      (strippedJoin.isNotEmpty && strippedJoin.first.toLowerCase() != '+connect');
  if (!warmRunning && j.args.isNotEmpty && def?.passwordMode != 'none' && (j.password.isNotEmpty || hasSteamOpts || hasExtraJoinArgs)) {
    return run();
  }
  final c = steamUrl(def, def?.name ?? j.game, j.ipv4, j.port, password: j.password);
  if (c != null) {
    final pwDropped = warmRunning &&
        j.password.isNotEmpty &&
        def?.passwordMode != 'none' &&
        !plainPasswordRx.hasMatch(j.password);
    return (
      url: c,
      spec: null,
      note: pwDropped ? warmPasswordNotSentText : '',
      tooLongForUrl: false,
      joinArgs: j.args,
      steamArgs: null,
    );
  }
  return run();
}

/// Runs a planned start through [launcher]: a program that needs administrator rights goes through the shell (J10e).
/// null = started, else the reason.
Future<String?> runPlan(ProcessLauncher launcher, StartPlan plan, {required bool windows}) async {
  switch (plan.kind) {
    case StartKind.none:
      return plan.reason;
    case StartKind.steam:
      if (plan.spec != null) {
        var err = await launcher.start(plan.spec!);
        if (err == 'elevation') err = windows ? await launcher.start(elevated(plan.spec!)) : 'Administrator rights are needed.';
        return err;
      }
      return launcher.open(plan.url);
    case StartKind.program:
      var err = await launcher.start(plan.spec!);
      if (err == 'elevation') err = windows ? await launcher.start(elevated(plan.spec!)) : 'Administrator rights are needed.';
      return err;
  }
}

/// The sample server of the Options example (J1d).
const String exampleHost = '192.168.1.10';
const int examplePort = 27015;

/// Ensures Steam Half-Life / GoldSrc mod joins (e.g. czero, dod, tfc, cstrike) carry `-game <mod>` when launching
/// `hl.exe` directly and neither [args] nor the entry's launch options already specify `-game`.
List<String> withGoldSrcMod(GameDef d, JoinEntry e, List<String> args, {String mod = ''}) {
  if (args.isEmpty ||
      d.key == 'svencoop' ||
      !joinsDirectGoldSrc(e, d) ||
      args.any((a) => a.toLowerCase() == '-game') ||
      splitOptions(e.launchOptions).any((a) => a.toLowerCase() == '-game')) {
    return args;
  }
  final m = mod.isNotEmpty ? mod : (d.folders?.length == 1 ? d.folders!.single : '');
  if (m.isNotEmpty && m.toLowerCase() != 'valve' && templateModRx.hasMatch(m)) {
    if (e.useSteam) {
      final app = steamAppOf(e, d, folder: m, chosen: true);
      if (ownBaseModBySteamApp[app] == m.toLowerCase()) return args;
    }
    return ['-game', m, ...args];
  }
  return args;
}

/// Returns the effective GoldSrc mod folder that `launchSpec(e, joinArgs)` will launch (`'valve'` when unmodded).
String effectiveGoldSrcLaunchMod(
  JoinEntry e,
  List<String> joinArgs, {
  bool Function(String entryMod, String serverMod)? keepEntryMod,
}) {
  final em = modOfLaunch(e.launchOptions).trim().toLowerCase();
  final jm = modOfArgs(joinArgs).trim().toLowerCase();
  if (jm.isNotEmpty) {
    final keep = em.isNotEmpty &&
        (isRenamedGoldSrcModFolder(em, jm) || (keepEntryMod?.call(em, jm) ?? false));
    return keep ? em : jm;
  }
  return em.isNotEmpty ? em : 'valve';
}

/// Adjusts GoldSrc launch arguments for reHLDSWON crossplay and mismatched local mod folder joins:
/// - Resolves the actual local mod folder under `<exeDir>` (verified via [dirExists] when provided).
/// - Keeps `-game` synchronized with the verified local mod folder (rewriting server `-game <sf>` or stripping it
///   when `e.launchOptions` already sets `-game <resolvedMod>`).
/// - Passes `+setinfo _gd <localMod>` before `+connect` on reHLDSWON servers (and CS Beta / alt CS folder crossplay)
///   only when `<localMod>` is verified and strictly matches the effective `-game` launched.
List<String> withRehldsWonArgs(
  GameDef d,
  JoinEntry e,
  List<String> args, {
  String serverFolder = '',
  String serverVersion = '',
  RehldsWonInfo? rehldsWon,
  bool Function(String dirPath)? dirExists,
  bool Function(String entryMod, String serverMod)? keepEntryMod,
}) {
  if (d.family != 'goldsrc' || args.isEmpty) return args;
  final outMod = modOfArgs(args).trim().toLowerCase();
  final rawSf = serverFolder.trim().toLowerCase();
  final sf = rawSf.isNotEmpty ? rawSf : outMod;
  final betaDir = csBetaGameDirForEntry(e);
  final isRwon = (rehldsWon != null && rehldsWon.isNotEmpty) || isRehldsWonVersion(serverVersion);
  final betaToCstrike = betaDir.isNotEmpty && sf == 'cstrike';
  final rawEntryMod = modOfLaunch(e.launchOptions).trim().toLowerCase();
  final entryMod = (rawEntryMod == 'valve' && sf.isNotEmpty && sf != 'valve') ? '' : rawEntryMod;

  final resolvedMod = resolveLocalGoldSrcMod(
    e,
    serverFolder: sf,
    dirExists: dirExists,
  );
  final entryMatchesFamily = entryMod.isNotEmpty &&
      (sf.isEmpty ||
          entryMod == sf ||
          isGoldSrcModFamilyMatch(entryMod, sf, isSameModFamily: keepEntryMod));
  final csAltMismatch = isCsModFolder(sf) && sf != 'cstrike' && resolvedMod.isNotEmpty && resolvedMod != sf;
  final needsGd = isRwon || betaToCstrike || csAltMismatch;
  final canAdjustGame = resolvedMod.isNotEmpty &&
      (isRwon ||
          betaToCstrike ||
          csAltMismatch ||
          (entryMod == resolvedMod && entryMatchesFamily) ||
          (entryMod.isEmpty && outMod.isNotEmpty && outMod != resolvedMod));

  if (!needsGd && !canAdjustGame) {
    return args;
  }

  final out = List<String>.of(args);
  // 1. Keep `-game` in `out` synchronized with the verified local mod folder.
  if (canAdjustGame) {
    final gi = out.indexWhere((t) => t.toLowerCase() == '-game');
    final hasGameInOut = gi >= 0 && gi + 1 < out.length;
    if (entryMod.isNotEmpty && entryMod == resolvedMod) {
      if (hasGameInOut && out[gi + 1].trim().toLowerCase() != resolvedMod) {
        out.removeRange(gi, gi + 2);
      }
    } else if (hasGameInOut) {
      final cur = out[gi + 1].trim().toLowerCase();
      if (cur != resolvedMod) {
        if (resolvedMod == 'valve') {
          out.removeRange(gi, gi + 2);
        } else if (templateModRx.hasMatch(resolvedMod)) {
          out[gi + 1] = resolvedMod;
        }
      }
    } else if (resolvedMod != 'valve' && templateModRx.hasMatch(resolvedMod)) {
      out.insertAll(0, ['-game', resolvedMod]);
    }
  }

  // 2. Inject `+setinfo _gd <localMod>` before `+connect` only when verified and strictly matching effective `-game`.
  if (needsGd && resolvedMod.isNotEmpty && templateModRx.hasMatch(resolvedMod)) {
    final effectiveMod = effectiveGoldSrcLaunchMod(e, out, keepEntryMod: keepEntryMod);
    if (effectiveMod == resolvedMod) {
      final hasGd = out.any((t) => t.toLowerCase() == '_gd') ||
          splitOptions(e.launchOptions).any((t) => t.toLowerCase() == '_gd');
      if (!hasGd) {
        final connectIdx = out.indexWhere((t) => t.toLowerCase() == '+connect');
        final insertAt = connectIdx >= 0 ? connectIdx : out.length;
        out.insertAll(insertAt, ['+setinfo', '_gd', resolvedMod]);
      }
    }
  }
  return out;
}

/// The example of the Options window (J1h): the join part of the planned start of a join of [e] to the sample server,
/// with `<PASSWORD>` and `<MOD>`; '' when the game has no join.
String startExample(JoinTemplates templates, GameDef d, JoinEntry e, {bool launcherDirect = false, bool windows = true}) {
  const pw = 'QApw7x';
  final m = (d.key == 'callofduty4' || d.key == 'callofduty_waw') ? 'mods/QAmod7x' : 'QAmod7x';
  final hasMod = templates.build(d, exampleHost, examplePort, mod: m)?.any((a) => a.contains(m)) == true;
  final args = withGoldSrcMod(
    d,
    e,
    joinArgsFor(templates, d, exampleHost, examplePort,
        password: pw, mod: hasMod ? m : templates.defaultMod(d), extra: e.joinExtra, connectArgs: e.connectArgs),
  );
  final plan = planStart(e,
      def: d,
      join: JoinTarget(args, ipv4: exampleHost, port: examplePort, gamePort: examplePort, password: pw, game: d.name),
      launcherDirect: launcherDirect,
      windows: windows);
  // an entry that cannot start yet (no program, an install not finished) shows what a join of its game will pass
  final shown = plan.canStart ? plan.joinShown : args.map((x) => x.contains(' ') ? '"$x"' : x).join(' ');
  return shown.replaceAll(pw, '<PASSWORD>').replaceAll(m, '<MOD>');
}
