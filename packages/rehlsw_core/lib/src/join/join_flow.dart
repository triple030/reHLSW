/// The join flow (07-join-launch J13 to J17): questions in order, saved passwords in a protected store, the start through an injected launcher.
/// No window here: the questions go to [JoinUi], the program start to [ProcessLauncher], the secrets to [ProtectedStore].
library;

import '../catalog/catalog.dart';
import '../catalog/game_def.dart';
import '../library/cod2_detection.dart';
import '../library/cod4_detection.dart';
import '../library/library_fs.dart' show inSteamApps, pdir;
import '../query/arma3.dart' show Arma3JoinAction, Arma3JoinDecision;
import '../query/rehldswon.dart';
import '../query/transport.dart';
import '../servers/server_lists.dart';
import 'join_args.dart';
import 'join_templates.dart';
import 'start_plan.dart';
import 'vrising_connect.dart';

/// The protected store of the system (Windows DPAPI of the user, else AES-256-GCM in a file of mode 600), owned by the platform.
abstract class ProtectedStore {
  String? read(String name);

  /// False when the secret could not be kept (then nothing is remembered).
  bool write(String name, String value);
  void remove(String name);
}

/// The store key of a saved join password.
String joinPasswordKey(String host, int port) => 'join.pw.$host:$port';

/// Saved join passwords (J17): opt in, one per server; a refused one asks once to re-enter, it is never deleted silently.
class SavedPasswords {
  SavedPasswords(this.store);
  final ProtectedStore store;
  final Set<String> _refused = {};

  /// The saved password for the next join without a dialog; null when none or when the game refused it.
  String? use(String host, int port) {
    final k = joinPasswordKey(host, port);
    if (_refused.contains(k)) return null;
    final v = store.read(k);
    return v == null || v.isEmpty ? null : v;
  }

  bool has(String host, int port) => (store.read(joinPasswordKey(host, port)) ?? '').isNotEmpty;

  /// The game refused the password (it reports so, or the user says so): the next join asks once.
  void refused(String host, int port) => _refused.add(joinPasswordKey(host, port));
  bool asksAgain(String host, int port) => _refused.contains(joinPasswordKey(host, port));

  /// The dialog's answer: ticked keeps the new password, unticked removes a saved one.
  void answered(String host, int port, String password, bool save) {
    final k = joinPasswordKey(host, port);
    _refused.remove(k);
    if (save && password.isNotEmpty) {
      store.write(k, password);
    } else if (!save) {
      store.remove(k);
    }
  }

  /// "Forget saved password" in the row menu.
  void forget(String host, int port) {
    final k = joinPasswordKey(host, port);
    _refused.remove(k);
    store.remove(k);
  }
}

/// A log that never shows a registered secret (J4, 16 X40): raw, URI escaped, form encoded and double escaped forms, longest first.
class JoinLog {
  JoinLog({this.maxSecrets = 1000});
  final int maxSecrets;
  final List<String> lines = [];
  final List<String> _forms = [];
  bool warned = false;

  static final RegExp _urlQueryStrip = RegExp(r'[&?#\s\x00-\x1F\x7F-\x9F]');

  void hide(String? secret) {
    if (secret == null || secret.isEmpty) return;
    final e = escapeDataString(secret);
    // also the forms join arguments carry (; stripped for CLI, plus URL-query delimiters stripped for Unreal/KF2)
    final bare = secret.replaceAll(';', '');
    final urlBare = bare.replaceAll(_urlQueryStrip, '');
    final eBare = escapeDataString(bare);
    final eUrlBare = escapeDataString(urlBare);
    final eTilde = e.replaceAll('~', '%7E');
    final eBareTilde = eBare.replaceAll('~', '%7E');
    final eUrlBareTilde = eUrlBare.replaceAll('~', '%7E');
    for (final f in {
      secret,
      secret.replaceAll('~', '%7E'),
      e,
      eTilde,
      e.replaceAll('%20', '+'),
      eTilde.replaceAll('%20', '+'),
      escapeDataString(e),
      escapeDataString(eTilde),
      bare,
      bare.replaceAll('~', '%7E'),
      eBare,
      eBareTilde,
      urlBare,
      urlBare.replaceAll('~', '%7E'),
      eUrlBare,
      eUrlBareTilde,
    }) {
      if (f.isEmpty || _forms.contains(f)) continue;
      if (_forms.length >= maxSecrets) {
        warned = true;
        return;
      }
      _forms.add(f);
    }
    _forms.sort((a, b) => b.length.compareTo(a.length));
  }

  String redact(String line) {
    var s = line;
    for (final f in _forms) {
      s = s.replaceAll(f, '****');
    }
    return s;
  }

  void log(String line) => lines.add(redact(line));
}

/// Starts programs and opens URLs of known schemes; null = done, else the reason. "elevation" = the program needs administrator rights.
abstract class ProcessLauncher {
  Future<String?> start(LaunchSpec spec);
  Future<String?> open(String url);
}

/// A server row as the join sees it.
class JoinRow {
  const JoinRow(
      {required this.host,
      required this.port,
      this.qport = 0,
      this.game = '',
      this.title = '',
      this.online = true,
      this.locked = false,
      this.players = 0,
      this.max = 0,
      this.humans,
      this.bots = 0,
      this.botsByServer = false,
      this.invite = '',
      this.joinCode = '',
      this.folder = '',
      this.proto = 0,
      this.cod2Proto = 0,
      this.cod4Proto = 0,
      this.version = '',
      this.entryId = '',
      this.rehldsWon,
      this.punkBuster});
  final String host, game, title, invite, joinCode, folder, version;
  final int port, qport, players, max, proto, cod2Proto, cod4Proto, bots;
  final int? humans;
  final bool online, locked, botsByServer;

  /// The library entry of a row without a game definition (title profiles, J9).
  final String entryId;

  /// reHLDSWON accepted protocols and clients from `A2S_RULES` / legacy `rules`.
  final RehldsWonInfo? rehldsWon;

  /// Explicit PunkBuster state (`true` = enabled, `false` = disabled, `null` = unknown).
  final bool? punkBuster;

  int get effectiveHumans => humans ?? players;

  bool get full {
    if (max <= 0 || players < max) return false;
    final h = effectiveHumans;
    final b = bots > 0 ? bots : (players > h ? players - h : 0);
    if (b > 0 && h < max && (players > max || (h == 0 && (botsByServer || players > h)))) return false;
    return true;
  }

  String get playersText => '$players / $max';
  String get at => '$host:$port';

  JoinRow withLive(
    int players,
    int max,
    bool locked, {
    int? humans,
    int bots = 0,
    bool botsByServer = false,
    bool? punkBuster,
    String? version,
    int? cod2Proto,
    int? cod4Proto,
  }) =>
      JoinRow(
        host: host,
        port: port,
        qport: qport,
        game: game,
        title: title,
        online: true,
        locked: locked,
        players: players,
        max: max,
        humans: humans,
        bots: bots,
        botsByServer: botsByServer,
        invite: invite,
        joinCode: joinCode,
        folder: folder,
        proto: proto,
        cod2Proto: (cod2Proto != null && cod2Proto > 0) ? cod2Proto : this.cod2Proto,
        cod4Proto: (cod4Proto != null && cod4Proto > 0) ? cod4Proto : this.cod4Proto,
        version: (version != null && version.isNotEmpty) ? version : this.version,
        entryId: entryId,
        rehldsWon: rehldsWon,
        punkBuster: punkBuster ?? this.punkBuster,
      );
}

/// Dedicated CoD2-only protocol helper (never populates `ServerRecord.proto`).
int cod2ProtocolOf(JoinRow r, {Map<String, String>? raw}) {
  if (raw != null) {
    final fromRaw = cod2ProtocolFromVersion('', raw: raw);
    if (fromRaw > 0) return fromRaw;
  }
  if (r.cod2Proto > 0) return r.cod2Proto;
  return cod2ProtocolFromVersion(r.version);
}

/// Dedicated CoD4-only protocol helper (never populates `ServerRecord.proto`).
int cod4ProtocolOf(JoinRow r, {Map<String, String>? raw}) {
  if (raw != null) {
    final fromRaw = cod4ProtocolFromVersion('', raw: raw);
    if (fromRaw > 0) return fromRaw;
  }
  if (r.cod4Proto > 0) return r.cod4Proto;
  return cod4ProtocolFromVersion(r.version);
}

/// What the quick query before a join found (1.5 s); null = no answer.
class QuickAnswer {
  const QuickAnswer(
    this.players,
    this.max,
    this.password, {
    this.humans,
    this.bots = 0,
    this.botsByServer = false,
    this.punkBuster,
    this.version,
    this.cod2Proto = 0,
    this.cod4Proto = 0,
  });
  final int players, max;
  final bool password;
  final int? humans;
  final int bots;
  final bool botsByServer;
  final bool? punkBuster;
  final String? version;
  final int cod2Proto;
  final int cod4Proto;
}

class PasswordReply {
  const PasswordReply(this.password, this.save);
  final String password;
  final bool save;
}

/// The questions of a join; a test answers them by script.
abstract class JoinUi {
  /// A question with buttons; the pressed button (Cancel when closed).
  Future<String> ask(String title, String text, List<String> buttons);

  /// Window 07: the password field and Save password ([saveTicked] checked when it opens); null = Cancel.
  Future<PasswordReply?> password(JoinRow row, {required bool saveTicked});

  /// Window 06: the picked row and Remember my choice; null = Cancel.
  Future<(JoinEntry, bool)?> choose(String game, List<JoinEntry?> rows);

  /// A note; the button pressed (null = closed).
  Future<String?> note(String title, List<String> lines, {String? button});

  /// A question with buttons and Remember my choice; the pressed button (Cancel when closed) and the tick.
  Future<(String, bool)> askRemember(String title, String text, List<String> buttons);

  void clipboard(String text);
}

/// The result of one join.
class JoinOutcome {
  const JoinOutcome(this.kind, [this.detail = '', this.exe = '', this.entryId = '']);

  /// nothing, refused, ignored, cancel, autoRetry, started, steam, url, launcher, note, failed, missing.
  final String kind;
  final String detail;

  /// The program file of the entry a join started, '' when none is known.
  final String exe;

  /// The library entry id that a join started, '' when none is known.
  final String entryId;
  @override
  String toString() => detail.isEmpty ? kind : '$kind: $detail';
}

const int quickQueryMs = 1500, steamDnsMs = 3000;
const String fullTitle = 'Server is full';

/// The button of the protocol note (J13): the window asks for a program file and joins with it (J14a).
const String chooseExecutable = 'Choose executable...';

/// J13f: a chosen version that does not speak the server's protocol.
const String versionTitle = 'Version not supported', startAnyway = 'Start anyway', chooseOtherVersion = 'Choose other version';
String versionText(String version, String server) => 'This version ($version) does not support $server servers.';
String fullText(JoinRow r) => 'This server is full (${r.playersText}). reHLSW can watch it and join as soon as a slot is free.';

class JoinFlow {
  JoinFlow({
    required this.catalog,
    required this.clock,
    required this.ui,
    required this.launcher,
    required this.passwords,
    required this.settings,
    required this.history,
    required this.log,
    this.entries = const [],
    this.quick,
    this.resolve,
    this.steamInstalled,
    this.hasSteamClient,
    this.armaMods,
    this.armaJoin,
    this.exeVersion,
    this.findSteamHlExe,
    this.findSteamExe,
    this.runningProcesses,
    this.isSteamAppRunning,
    this.vrisingPersistenceVersion,
    this.dirExists,
    this.inspectCod2,
    this.installCod2x,
    this.inspectCod4,
    this.installCod4x,
    this.windows = true,
  }) : templates = JoinTemplates(catalog);

  final Catalog catalog;
  final Clock clock;
  final JoinUi ui;
  final ProcessLauncher launcher;
  final SavedPasswords passwords;
  final Map<String, String> settings;
  final History history;
  final JoinLog log;
  final JoinTemplates templates;
  List<JoinEntry> entries;
  final Future<QuickAnswer?> Function(JoinRow r)? quick;

  /// A host name to its IPv4 (3 s); null = not resolved.
  final Future<String?> Function(String host, int timeoutMs)? resolve;

  /// Is this Steam app installed in Steam? null = no Steam library known.
  final bool Function(int app)? steamInstalled;

  /// True when a local Steam client installation is present on this computer.
  final bool Function()? hasSteamClient;

  /// The `-mod=` argument of an Arma 3 server's installed mods ("" = none, null = Cancel, J7b).
  final Future<String?> Function(JoinRow r)? armaMods;

  /// Structured Smart Join mod check for Arma 3 and DayZ (returns direct, launcher, retry, or cancel).
  final Future<Arma3JoinDecision> Function(JoinRow r, {required bool isDayz})? armaJoin;
  final String Function(String exe)? exeVersion;
  final String Function()? findSteamHlExe;

  /// Local Steam client binary (`steam.exe` / `steam`) for `-applaunch` process starts; null falls back to `steam://run`.
  final String? Function()? findSteamExe;

  /// Optional callback returning currently running process names (safe no-op when null, e.g. on Web Lite).
  final Set<String> Function()? runningProcesses;

  /// Optional exact per-AppID running check for Steam games (e.g. Windows Steam registry or Linux `/proc` inspection).
  /// Returns null when exact detection is unavailable.
  final bool? Function(int steamApp, JoinEntry e, GameDef? d)? isSteamAppRunning;

  /// Reads V Rising PersistenceVersion (default 4) for an optional local install dir.
  final int Function(String? entryDir)? vrisingPersistenceVersion;

  final bool Function(String dirPath)? dirExists;

  /// Live local CoD2 binary and CoD2x proxy detector (null on Web Lite).
  final Cod2InstallInfo? Function(JoinEntry e)? inspectCod2;

  /// Optional Windows 1-click CoD2x overlay installer hook invoked from the CoD2x pre-launch prompt.
  /// Returns true when CoD2x was installed and the join should proceed after re-detection.
  Future<bool> Function(JoinEntry e, Cod2InstallInfo info)? installCod2x;

  /// Live local CoD4 binary, CoD4X shim, and PunkBuster detector (null on Web Lite).
  final Cod4InstallInfo? Function(JoinEntry e)? inspectCod4;

  /// Optional Stage 5 1-click CoD4X overlay installer hook invoked from the CoD4X pre-launch prompt.
  /// Returns true when CoD4X was installed and the join should proceed after re-detection.
  Future<bool> Function(JoinEntry e, Cod4InstallInfo info)? installCod4x;

  final bool windows;

  int _vrisingPersistenceVersion([JoinEntry? entry]) {
    final dir = (entry != null && entry.exe.trim().isNotEmpty) ? pdir(entry.exe) : null;
    return vrisingPersistenceVersion?.call(dir) ?? vrisingDefaultPersistenceVersion;
  }

  final Set<String> _asking = {};

  /// True while a pre-join quick query is currently in flight for [at].
  bool isAsking(String at) => _asking.contains(at);

  /// The answers of a join that stopped for a program file (J14a): address and password, used once by the join with [connect]'s pick.
  (String, String)? _answered;
  JoinOutcome _pickExe(JoinRow r, String pw) {
    _answered = (r.at, pw);
    return const JoinOutcome('missing', 'pickExe');
  }

  GameDef? _def(String name) => name.isEmpty ? null : catalog.byName(name) ?? _byTitle(name);
  GameDef? _byTitle(String title) {
    GameDef? best;
    var len = 0;
    for (final g in catalog.games) {
      for (final k in g.titles) {
        if (k.isNotEmpty && title.toLowerCase().contains(k.toLowerCase()) && k.length > len) {
          best = g;
          len = k.length;
        }
      }
    }
    return best;
  }

  /// The library entries of a game (J13): by game key, else client manifest, else other Half-Life / Counter-Strike clients.
  /// For Steam Half-Life / GoldSrc mods, prefer entries with a local executable over exe-less Steam app stubs so joins run hl.exe directly.
  List<JoinEntry> entriesFor(GameDef d) {
    final own = [for (final e in entries) if (!e.incompatible && e.gameKey == d.key) e];
    if (own.isNotEmpty) {
      if (hlExeSteamModKeys.contains(d.key) && own.every((e) => e.exe.trim().isEmpty)) {
        final hlExe = [for (final e in entries) if (!e.incompatible && isSteamGoldSrcExe(e.exe)) e];
        if (hlExe.isNotEmpty) return hlExe;
      }
      return own;
    }
    final also = [for (final e in entries) if (!e.incompatible && e.also.contains(d.key)) e];
    if (also.isNotEmpty) return also;
    return isHalfLifeFamily(d) ? [for (final e in entries) if (!e.incompatible && isHalfLifeClientEntry(e)) e] : const [];
  }

  /// Join a server (J16). [password] null = not asked yet; [force] = after a question; [pick] = the id of the entry
  /// of a program file chosen for this join (J14a): it starts, whatever its version, and what was answered stays.
  /// [chosen] = the id of an entry picked from a list (Connect using other client): it starts when it speaks the
  /// server's protocol, else the version question (J13f).
  Future<JoinOutcome> connect(
    JoinRow r, {
    String? password,
    bool force = false,
    bool asked = false,
    String pick = '',
    String chosen = '',
    bool Function()? isStale,
  }) async {
    bool stale() => isStale?.call() == true;
    if (stale()) return const JoinOutcome('cancel');
    final kept = _answered;
    _answered = null;
    if (pick.isNotEmpty && password == null && kept != null && kept.$1 == r.at) {
      password = kept.$2;
      force = asked = true;
    }
    if (r.invite.isNotEmpty) return _invite(r, isStale: isStale);
    if (!safeJoinAddress(r.host, r.port)) {
      log.log('Join refused: not a plain address');
      return const JoinOutcome('refused');
    }
    if (password == null && !force && !asked) {
      if (!_asking.add(r.at)) return const JoinOutcome('ignored');
      QuickAnswer? a;
      try {
        final q = quick;
        if (q != null) a = await withTimeout<QuickAnswer?>(clock, q(r), quickQueryMs);
      } finally {
        _asking.remove(r.at);
      }
      if (stale()) return const JoinOutcome('cancel');
      if (a != null) {
        r = r.withLive(
          a.players,
          a.max,
          a.password,
          humans: a.humans,
          bots: a.bots,
          botsByServer: a.botsByServer,
          punkBuster: a.punkBuster,
          version: a.version,
          cod2Proto: a.cod2Proto,
          cod4Proto: a.cod4Proto,
        );
      }
      log.log('Join: asked ${r.at} first -> ${a == null ? 'no answer, list values kept' : r.playersText + (r.locked ? ', password' : '')}');
      return connect(r, asked: true, pick: pick, chosen: chosen, isStale: isStale);
    }
    if (password != null) password = cleanTypedPassword(password);
    log.hide(password);
    if (!force && r.online && r.full) {
      final b = await ui.ask(fullTitle, fullText(r), const ['Auto-retry', 'Join anyway', 'Cancel']);
      if (stale()) return const JoinOutcome('cancel');
      if (b == 'Auto-retry') return const JoinOutcome('autoRetry');
      if (b != 'Join anyway') return const JoinOutcome('cancel');
      return connect(r, password: password, force: true, asked: true, pick: pick, chosen: chosen, isStale: isStale);
    }
    final def = _def(r.game.isNotEmpty ? r.game : r.title);
    Future<String?> resolvePassword() async {
      if (password != null || !r.locked) return password ?? '';
      if (def != null && def.passwordMode == 'none') return '';
      final saved = passwords.use(r.host, r.port);
      if (saved != null) {
        log.hide(saved);
        return saved;
      }
      final again = passwords.asksAgain(r.host, r.port);
      final reply = await ui.password(r, saveTicked: again);
      if (reply == null || stale()) return null;
      final pw = cleanTypedPassword(reply.password);
      log.hide(pw);
      passwords.answered(r.host, r.port, pw, reply.save);
      return pw;
    }

    var armaArg = '';
    var launcherDirect = false;
    if (def != null && (def.key == 'arma3' || def.key == 'dayz')) {
      final isDayz = def.key == 'dayz';
      final mode = settings['join.mode.${def.key}'] ?? '';
      if (mode == 'launcher') {
        return _arma3Launcher(r, def, isStale: isStale);
      }
      launcherDirect = true;
      if (armaJoin != null) {
        while (true) {
          if (stale()) return const JoinOutcome('cancel');
          final decision = await armaJoin!(r, isDayz: isDayz);
          if (stale()) return const JoinOutcome('cancel');
          switch (decision.action) {
            case Arma3JoinAction.retry:
              continue;
            case Arma3JoinAction.launcher:
              return _arma3Launcher(r, def, isStale: isStale);
            case Arma3JoinAction.cancel:
              return const JoinOutcome('cancel');
            case Arma3JoinAction.direct:
              armaArg = decision.modArg;
          }
          break;
        }
      } else if (armaMods != null) {
        final a = await armaMods!(r);
        if (a == null || stale()) return const JoinOutcome('cancel');
        armaArg = a;
      }
    } else if (isLauncherGame(def)) {
      var mode = isLauncherOnlyGame(def) ? 'launcher' : (settings['join.mode.${def!.key}'] ?? '');
      if (mode != 'direct' && mode != 'launcher') {
        final b = await ui.ask('How to start ${def!.name}?', 'Start ${def.name} directly or open its launcher?', const ['Directly', 'Launcher', 'Cancel']);
        if (b == 'Cancel' || stale()) return const JoinOutcome('cancel');
        mode = b == 'Launcher' ? 'launcher' : 'direct';
      }
      if (mode == 'launcher') {
        final url = launcherOnlyUrl(def!);
        if (stale()) return const JoinOutcome('cancel');
        final e = await launcher.open(url);
        log.log('Join (launcher only): ${def.key} $url -> ${e ?? 'started'}');
        if (e != null) return JoinOutcome('failed', e);
        ui.clipboard(r.at);
        history.record(r.game, r.host, r.port, r.qport, r.title);
        return JoinOutcome('launcher', url);
      }
      launcherDirect = mode == 'direct';
    }
    final resolvedPw = await resolvePassword();
    if (resolvedPw == null || stale()) return const JoinOutcome('cancel');
    password = resolvedPw;
    // J16: History and Recent hold the servers a start was made for, never a join that ended at a question
    final out = await _start(r, password, armaArg, pick, chosen, launcherDirect: launcherDirect, isStale: isStale);
    final started = const {'started', 'launcher'}.contains(out.kind) ||
        (out.kind == 'url' && out.detail != cod4xDownloadUrl && out.detail != cod2xReleasePageUrl) ||
        (out.kind == 'steam' &&
            out.detail != 'store' &&
            out.detail != 'steam_store' &&
            out.detail != 'install' &&
            !out.detail.startsWith('steam://store/') &&
            !out.detail.startsWith('steam://install/'));
    if (started) history.record(r.game, r.host, r.port, r.qport, r.title);
    return out;
  }

  /// The start of a join after its questions: by Steam, by the game's link, by a library entry.
  Future<JoinOutcome> _start(
    JoinRow r,
    String password,
    String armaArg,
    String pick,
    String chosen, {
    bool launcherDirect = false,
    bool Function()? isStale,
  }) async {
    bool stale() => isStale?.call() == true;
    final game = r.game.isNotEmpty ? r.game : r.title.isNotEmpty ? r.title : 'this game';
    final sport = r.qport > 0 ? r.qport : r.port;
    final gdef = _def(game);
    final ip = await _ipv4(r.host);
    if (stale()) return const JoinOutcome('cancel');
    var steam = steamUrl(gdef, game, ip, sport, password: password);
    final goldSteam = steam != null || (gdef != null && gdef.onlineSource.startsWith('valve:'));
    final picked = pick.isEmpty ? null : entries.where((e) => e.id == pick).firstOrNull;
    final chose = chosen.isEmpty ? null : entries.where((e) => e.id == chosen).firstOrNull;
    if (goldSteam &&
        picked == null &&
        chose == null &&
        (gdef == null || (entriesFor(gdef).isEmpty && _matchingIncompatible(gdef, r).isEmpty))) {
      return _steamOrExe(r, gdef, game, steam, ip, sport, password, armaArg, isStale: isStale);
    }
    if (goldSteam) steam = null;
    final bdef = catalog.byName(r.game) ?? (goldSteam ? gdef : null);
    final mta = mta05Note(bdef, r.version, r.host, r.port);
    if (mta != null) {
      await ui.note('Connect', mta);
      return const JoinOutcome('note', 'mta05');
    }
    final gurl = bdef == null ? null : gameUrl(bdef.joinArgs, r.host, r.port);
    final preferLocalTmtp = gurl != null &&
        gurl.startsWith('tmtp://') &&
        (picked != null || chose != null || (bdef != null && entriesFor(bdef).any((e) => e.exe.trim().isNotEmpty)));
    if (gurl != null && !preferLocalTmtp) {
      if (stale()) return const JoinOutcome('cancel');
      final e = await launcher.open(gurl);
      log.log('Join (URL): $gurl -> ${e ?? 'started'}');
      return e == null ? JoinOutcome('url', gurl) : JoinOutcome('failed', e);
    }
    if (bdef != null) {
      return _library(
        r,
        bdef,
        game,
        password,
        armaArg,
        picked: picked,
        chose: chose,
        launcherDirect: launcherDirect,
        resolvedIp: ip,
        forceLocalExe: preferLocalTmtp,
        isStale: isStale,
      );
    }
    final entry = entries.where((e) => e.id == r.entryId).firstOrNull;
    if (entry == null) return const JoinOutcome('missing');
    final targs = titleArgs(entry.title.isNotEmpty ? entry.title : game, r.host, r.port);
    if (targs == null) {
      await ui.note('Connect', noJoinKnown(game, r.host, r.port));
      return const JoinOutcome('note', 'no join known');
    }
    return _go(entry, withPassword(catalog.byName(game), targs, cmdSafePassword(password) ? password : '')!, password, r, launcherDirect: launcherDirect, isStale: isStale);
  }

  Future<String?> _ipv4(String host) async {
    if (RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(host)) return host;
    final f = resolve;
    return f == null ? null : await withTimeout<String?>(clock, f(host, steamDnsMs), steamDnsMs);
  }

  Future<JoinOutcome> _invite(JoinRow r, {bool Function()? isStale}) async {
    if (isStale?.call() == true) return const JoinOutcome('cancel');
    if (validWardogsJoinUrl(r.invite)) {
      final err = await launcher.open(r.invite);
      log.log('Join (invite URL): ${r.invite} -> ${err ?? 'started'}');
      if (err == null) {
        history.record(r.game, '', 0, 0, r.title, invite: r.invite, joinCode: r.joinCode);
        return JoinOutcome('url', r.invite);
      }
      return JoinOutcome('failed', err);
    }
    if (validSs14JoinUrl(r.invite)) {
      final d = catalog.byName(r.game);
      final withExe = d == null ? const <JoinEntry>[] : [for (final e in entriesFor(d)) if (e.exe.trim().isNotEmpty) e];
      if (withExe.isNotEmpty) {
        final e = withExe.length == 1
            ? withExe[0]
            : (preferredEntry(catalog, withExe, folder: r.folder, proto: r.proto, exeVersion: exeVersion) ?? withExe[0]);
        return _go(e, <String>[r.invite], '', r, def: d, isStale: isStale);
      }
      final err = await launcher.open(r.invite);
      log.log('Join (invite URL): ${r.invite} -> ${err ?? 'started'}');
      return err == null ? JoinOutcome('url', r.invite) : JoinOutcome('failed', err);
    }
    final d = catalog.byName(r.game);
    final args = d == null ? null : templates.buildInvite(d, r.invite);
    if (args == null) {
      log.log('Join refused: invite code');
      return const JoinOutcome('refused');
    }
    final c = entriesFor(d!);
    if (c.isEmpty) return const JoinOutcome('missing');
    final e = c.length == 1
        ? c[0]
        : preferredEntry(catalog, c, folder: r.folder, proto: r.proto, exeVersion: exeVersion) ?? c[0];
    return _go(e, args, '', r, isStale: isStale);
  }

  Future<JoinOutcome> _arma3Launcher(JoinRow r, GameDef def, {bool Function()? isStale}) async {
    bool stale() => isStale?.call() == true;
    final app = def.steamApp > 0 ? def.steamApp : (def.key == 'dayz' ? 221100 : 107410);
    final nonStandardQport = def.key == 'arma3' && isNonStandardArma3QueryPort(r.port, r.qport);
    final ip = nonStandardQport ? null : await _ipv4(r.host);
    if (stale()) return const JoinOutcome('cancel');
    final args = nonStandardQport ? const <String>[] : arma3LauncherArgs(ip ?? r.host, r.port);
    final steamBin = findSteamExe?.call()?.trim() ?? '';
    String? err;
    String detail;
    if (steamBin.isNotEmpty) {
      final spec = steamAppLaunchSpec(steamBin, app, args);
      err = await launcher.start(spec);
      if (err == 'elevation') err = windows ? await launcher.start(elevated(spec)) : 'Administrator rights are needed.';
      detail = log.redact('${spec.file} ${quoteArgs(spec.args)}'.trim());
      log.log('Join (launcher): ${def.key} $detail -> ${err ?? 'started'}');
    } else {
      final url = args.isEmpty ? launcherOnlyUrl(def) : (steamRunUrl(app, args) ?? launcherOnlyUrl(def));
      err = await launcher.open(url);
      detail = log.redact(url);
      log.log('Join (launcher): ${def.key} $detail -> ${err ?? 'started'}');
    }
    if (err != null) return JoinOutcome('failed', err);
    ui.clipboard(r.at);
    if (nonStandardQport) {
      notice?.call('Arma 3 Launcher opened without auto-connect (query port ${r.qport}). ${r.at} copied to clipboard.');
    }
    history.record(r.game, r.host, r.port, r.qport, r.title);
    return JoinOutcome('launcher', detail);
  }

  Future<JoinOutcome> _steamOrExe(
    JoinRow r,
    GameDef? gdef,
    String game,
    String? steam,
    String? ip,
    int sport,
    String pw,
    String armaArg, {
    bool Function()? isStale,
  }) async {
    bool stale() => isStale?.call() == true;
    if (gdef != null && gdef.steamApp > 0 && !(steamInstalled?.call(gdef.steamApp) ?? false)) {
      final hasSteam = hasSteamClient?.call() ?? false;
      if (hasSteam) {
        final delisted = isDelistedSteamApp(gdef.steamApp);
        final actionLabel = delisted ? 'Install in Steam' : 'Open in Steam';
        final prompt = delisted
            ? '${gdef.name} is not installed in Steam. Install it via Steam or choose the game executable.'
            : '${gdef.name} is not installed in Steam. Open it in Steam or choose the game executable.';
        final b = await ui.ask(
          'Not installed',
          prompt,
          [actionLabel, chooseExecutable, 'Cancel'],
        );
        if (stale()) return const JoinOutcome('cancel');
        if (b == actionLabel) {
          final url = delisted ? 'steam://install/${gdef.steamApp}' : 'steam://store/${gdef.steamApp}';
          final e = await launcher.open(url);
          return e == null ? JoinOutcome('steam', delisted ? 'install' : 'steam_store') : JoinOutcome('failed', e);
        }
        return b == 'Cancel' ? const JoinOutcome('cancel') : _pickExe(r, pw);
      }
      final b = await ui.ask('Not installed', '${gdef.name} is not installed in Steam. Get it in the Steam store or choose the game executable.',
          const ['Steam Store', chooseExecutable, 'Cancel']);
      if (stale()) return const JoinOutcome('cancel');
      if (b == 'Steam Store') {
        final e = await launcher.open('https://store.steampowered.com/app/${gdef.steamApp}/');
        return e == null ? const JoinOutcome('steam', 'store') : JoinOutcome('failed', e);
      }
      return b == 'Cancel' ? const JoinOutcome('cancel') : _pickExe(r, pw);
    }
    final b = await ui.ask('Steam or executable?',
        'No game executable of ${gdef?.name ?? game} in your games. Start it through Steam or choose the game executable.',
        const ['Steam', chooseExecutable, 'Cancel']);
    if (stale()) return const JoinOutcome('cancel');
    if (b != 'Steam') return b == 'Cancel' ? const JoinOutcome('cancel') : _pickExe(r, pw);

    final isVrising = gdef?.key == 'vrising';
    final noConn = gdef != null && steamNoConnect.contains(gdef.key);
    final joinHost = ip ?? r.host;
    final mod = gdef == null ? '' : (r.folder.isNotEmpty ? r.folder : templates.defaultMod(gdef));
    final canConnect = gdef != null && isSteamDef(gdef) && !steamRuns(gdef) && !noConn && !isVrising;
    final warmRunning = canConnect &&
        gdef.steamApp > 0 &&
        (isSteamAppRunning?.call(
              gdef.steamApp,
              JoinEntry(id: '', title: gdef.name, gameKey: gdef.key, steamAppId: gdef.steamApp, useSteam: true),
              gdef,
            ) ??
            false);
    final rawRunArgs = (!isVrising && gdef != null && gdef.steamApp > 0)
        ? joinArgsFor(
            templates,
            gdef,
            joinHost,
            r.port,
            password: pw,
            mod: mod,
            armaMods: armaArg,
            qport: r.qport,
          )
        : const <String>[];
    final runArgs = gdef != null && gdef.steamApp > 0
        ? stripOwnSteamGameArg(gdef.steamApp, rawRunArgs)
        : rawRunArgs;
    final hasExtraRunArgs = runArgs.any((a) => a.toLowerCase() == '-game');
    final useRun = !isVrising &&
        gdef != null &&
        gdef.steamApp > 0 &&
        (steamRuns(gdef) ||
            noConn ||
            (!warmRunning && gdef.passwordMode != 'none' && (pw.isNotEmpty || hasExtraRunArgs)));
    final surl = isVrising
        ? (ip == null
            ? null
            : vrisingConnectUrl(
                ipv4: ip,
                gamePort: r.port,
                queryPort: r.qport,
                expectPassword: r.locked,
                persistenceVersion: _vrisingPersistenceVersion(),
                appId: gdef!.steamApp > 0 ? gdef.steamApp : vrisingSteamAppId,
              ))
        : (useRun
            ? steamRunUrl(gdef.steamApp, runArgs)
            : (steam ?? (noConn ? null : steamUrlByTitle('Half-Life (Steam)', ip, sport, password: pw))));
    if (useRun) {
      final steamBin = findSteamExe?.call()?.trim() ?? '';
      if (steamBin.isNotEmpty) {
        final spec = steamAppLaunchSpec(steamBin, gdef.steamApp, runArgs);
        var e = await launcher.start(spec);
        if (e == 'elevation') e = windows ? await launcher.start(elevated(spec)) : 'Administrator rights are needed.';
        final detail = log.redact('${spec.file} ${quoteArgs(spec.args)}'.trim());
        log.log('Join (Steam, asked): ${spec.file} ${masked(spec.args, pw).join(' ')} -> ${e ?? 'started'}');
        return e == null ? JoinOutcome('steam', detail) : JoinOutcome('failed', e);
      }
    }
    final tooLongMods = useRun && surl == null && runArgs.any((a) => a.toLowerCase().startsWith('-mod='));
    final e = surl == null
        ? (tooLongMods ? steamModsTooLongText : 'Not a valid address.')
        : await launcher.open(surl);
    log.log('Join (Steam, asked): $surl -> ${e ?? 'started'}');
    if (e == null &&
        warmRunning &&
        !useRun &&
        pw.isNotEmpty &&
        gdef.passwordMode != 'none' &&
        !plainPasswordRx.hasMatch(pw)) {
      notice?.call(warmPasswordNotSentText);
    }
    return e == null ? JoinOutcome('steam', log.redact(surl!)) : JoinOutcome('failed', e);
  }

  Future<JoinOutcome> _library(
    JoinRow r,
    GameDef d,
    String game,
    String pw,
    String armaArg, {
    JoinEntry? picked,
    JoinEntry? chose,
    bool launcherDirect = false,
    String? resolvedIp,
    bool forceLocalExe = false,
    bool Function()? isStale,
  }) async {
    bool stale() => isStale?.call() == true;
    Future<JoinOutcome> go(JoinEntry e) async {
      if (stale()) return const JoinOutcome('cancel');
      var resolved = resolveSteamGoldSrcEntry(e, entries, findSteamHlExe: findSteamHlExe);
      if (forceLocalExe && resolved.exe.trim().isNotEmpty) {
        resolved = resolved.copyWith(useSteam: false, direct: true);
      }
      var isCod4x = false;
      var autoCod4Pb = false;
      if (d.key == 'callofduty2' && inspectCod2 != null) {
        var info = inspectCod2!(resolved);
        if (info != null) {
          final cod2Proto = cod2ProtocolOf(r);
          if (cod2Proto == 120 && !info.cod2xActive) {
            if (info.exeKind == Cod2ExeKind.legacy) {
              final remKey = 'join.cod2.legacy.120.${resolved.id}';
              if (settings[remKey] != '1') {
                final msg =
                    'This server requires CoD2x (Protocol 120). Your Call of Duty 2 installation is version ${info.exeVersion}. Install Activision Patch 1.3 and CoD2x to join this server.';
                final (b, rem) = await ui.askRemember(
                  'Call of Duty 2 update required',
                  msg,
                  const ['Open CoD2x GitHub', startAnyway, 'Cancel'],
                );
                if (stale()) return const JoinOutcome('cancel');
                if (b == 'Open CoD2x GitHub') {
                  final err = await launcher.open(cod2xReleasePageUrl);
                  log.log('Join (CoD2x download): $cod2xReleasePageUrl -> ${err ?? 'opened'}');
                  return err == null ? const JoinOutcome('url', cod2xReleasePageUrl) : JoinOutcome('failed', err);
                }
                if (b != startAnyway) return const JoinOutcome('cancel');
                if (rem) settings[remKey] = '1';
              }
            } else if (info.exeKind == Cod2ExeKind.stock13) {
              final remKey = 'join.cod2.cod2x.120.${resolved.id}';
              if (settings[remKey] != '1') {
                final canOneClick = windows && installCod2x != null && info.isCod2xInstallEligible;
                final buttons = <String>[
                  if (canOneClick) 'Install CoD2x',
                  'Open CoD2x GitHub',
                  startAnyway,
                  'Cancel',
                ];
                const msg =
                    'This server requires CoD2x (Protocol 120). Your selected Call of Duty 2 installation is Stock 1.3 (Protocol 118).';
                final (b, rem) = await ui.askRemember('CoD2x required', msg, buttons);
                if (stale()) return const JoinOutcome('cancel');
                if (b == 'Install CoD2x' && canOneClick) {
                  bool ok;
                  try {
                    ok = await installCod2x!(resolved, info);
                  } on Object {
                    return const JoinOutcome('failed', 'CoD2x installation could not be verified.');
                  }
                  if (stale() || !ok) return const JoinOutcome('cancel');
                  final refreshed = inspectCod2!(resolved);
                  if (refreshed == null || !refreshed.cod2xActive) {
                    return const JoinOutcome('failed', 'CoD2x installation could not be verified.');
                  }
                  info = refreshed;
                } else if (b == 'Open CoD2x GitHub') {
                  final err = await launcher.open(cod2xReleasePageUrl);
                  log.log('Join (CoD2x download): $cod2xReleasePageUrl -> ${err ?? 'opened'}');
                  return err == null ? const JoinOutcome('url', cod2xReleasePageUrl) : JoinOutcome('failed', err);
                } else if (b == startAnyway) {
                  if (rem) settings[remKey] = '1';
                } else {
                  return const JoinOutcome('cancel');
                }
              }
            }
          }
        }
      }
      if (d.key == 'callofduty4' && inspectCod4 != null) {
        var info = inspectCod4!(resolved);
        if (info != null) {
          isCod4x = info.cod4xActive;
          final cod4Proto = cod4ProtocolOf(r);
          if (picked == null) {
            if (info.exeKind == Cod4ExeKind.legacy && !info.hasCod4xShim && (cod4Proto == 0 || cod4Proto >= 6)) {
              final remKey = 'join.cod4.legacy.${resolved.id}';
              if (settings[remKey] != '1') {
                final msg = info.exeVersion == '1.6'
                    ? 'Your Call of Duty 4 installation is version 1.6. Install Activision Patch 1.7 to join this server.'
                    : 'Your Call of Duty 4 installation is version ${info.exeVersion}. Install Activision Patch 1.6 and then Patch 1.7 to join this server.';
                final (b, rem) = await ui.askRemember('Call of Duty 4 update required', msg, const [startAnyway, 'Cancel']);
                if (stale() || b != startAnyway) return const JoinOutcome('cancel');
                if (rem) settings[remKey] = '1';
              }
            } else if (cod4Proto >= 16 &&
                !info.cod4xActive &&
                (info.exeKind == Cod4ExeKind.retail17 || info.exeKind == Cod4ExeKind.steam18)) {
              final remKey = 'join.cod4.cod4x.$cod4Proto.${resolved.id}';
              if (settings[remKey] != '1') {
                final canOneClick = windows && installCod4x != null && info.isCod4xInstallEligible;
                final buttons = <String>[
                  if (canOneClick) 'Install CoD4X',
                  'Open cod4x.ovh',
                  startAnyway,
                  'Cancel',
                ];
                final verLabel = info.exeKind == Cod4ExeKind.steam18 ? 'Steam 1.8' : 'Stock 1.7';
                final msg =
                    'This server requires CoD4X (Protocol $cod4Proto). Your selected Call of Duty 4 installation is $verLabel (Protocol 6).';
                final (b, rem) = await ui.askRemember('CoD4X required', msg, buttons);
                if (stale()) return const JoinOutcome('cancel');
                if (b == 'Install CoD4X' && canOneClick) {
                  bool ok;
                  try {
                    ok = await installCod4x!(resolved, info);
                  } on Object {
                    return const JoinOutcome('failed', 'CoD4X installation could not be verified.');
                  }
                  if (stale() || !ok) return const JoinOutcome('cancel');
                  final refreshed = inspectCod4!(resolved);
                  if (refreshed == null || !refreshed.cod4xActive) {
                    return const JoinOutcome('failed', 'CoD4X installation could not be verified.');
                  }
                  info = refreshed;
                } else if (b == 'Open cod4x.ovh') {
                  final err = await launcher.open(cod4xDownloadUrl);
                  log.log('Join (CoD4X download): $cod4xDownloadUrl -> ${err ?? 'opened'}');
                  return err == null ? const JoinOutcome('url', cod4xDownloadUrl) : JoinOutcome('failed', err);
                } else if (b == startAnyway) {
                  if (rem) settings[remKey] = '1';
                } else {
                  return const JoinOutcome('cancel');
                }
              }
            } else if (cod4Proto == 6 &&
                r.punkBuster == true &&
                (info.cod4xActive || info.exeKind != Cod4ExeKind.unknown)) {
              final userSetPb = hasCod4DvarOption(resolved.launchOptions, 'cl_punkbuster') ||
                  hasCod4DvarOption(resolved.joinExtra, 'cl_punkbuster') ||
                  hasCod4DvarOption(resolved.connectArgs, 'cl_punkbuster');
              if (info.cod4xActive) {
                final remKey = 'join.cod4.pb.cod4x.${resolved.id}';
                if (settings[remKey] != '1') {
                  const msg =
                      'This server requires PunkBuster. CoD4X clients may be kicked on strict 1.7 PunkBuster servers. Use a Stock 1.7 installation or add +set legacymode 1 in Game Options.';
                  final (b, rem) = await ui.askRemember('PunkBuster required', msg, const [startAnyway, 'Cancel']);
                  if (stale() || b != startAnyway) return const JoinOutcome('cancel');
                  if (rem) settings[remKey] = '1';
                }
              } else if (info.hasPbConflict) {
                final remKey = 'join.cod4.pb.outdated.${resolved.id}';
                if (settings[remKey] != '1') {
                  const msg =
                      'This server requires PunkBuster. An outdated 2007 pbcl.dll in LocalAppData\\PunkBuster\\COD4\\pb overrides your game PunkBuster files, so the server may kick you.';
                  final (b, rem) = await ui.askRemember('PunkBuster outdated', msg, const [startAnyway, 'Cancel']);
                  if (stale() || b != startAnyway) return const JoinOutcome('cancel');
                  if (rem) settings[remKey] = '1';
                }
              } else if (info.pbMissingOrOutdated) {
                final remKey = 'join.cod4.pb.missing.${resolved.id}';
                if (settings[remKey] != '1') {
                  const msg =
                      'This server requires PunkBuster. Your PunkBuster client files are missing or outdated (2007), so the server may kick you.';
                  final (b, rem) = await ui.askRemember('PunkBuster required', msg, const [startAnyway, 'Cancel']);
                  if (stale() || b != startAnyway) return const JoinOutcome('cancel');
                  if (rem) settings[remKey] = '1';
                }
              } else if (info.exeKind == Cod4ExeKind.retail17 &&
                  (!info.hasCod4xShim || info.legacyModeSet) &&
                  info.hasModernPb &&
                  !userSetPb) {
                autoCod4Pb = true;
              }
            }
          }
          isCod4x = info.cod4xActive;
        }
      }
      final mod = r.folder.isNotEmpty ? r.folder : templates.defaultMod(d);
      final xash = isXash3dEntry(resolved);
      final joinHost = (resolvedIp != null && (d.steamRun || steamRuns(d) || steamNoConnect.contains(d.key))) ? resolvedIp : r.host;
      var args = withRehldsWonArgs(
        d,
        resolved,
        withGoldSrcMod(
          d,
          resolved,
          joinArgsFor(
            templates,
            d,
            joinHost,
            r.port,
            password: pw,
            mod: mod,
            extra: resolved.joinExtra,
            connectArgs: resolved.connectArgs,
            armaMods: armaArg,
            proto: r.proto,
            qport: r.qport,
            xash3d: xash,
            rehldsWon: r.rehldsWon,
            wonToken: xash ? wonClientTokenForEntry(catalog, resolved, exeVersion: exeVersion) : '',
          ),
          mod: mod,
        ),
        serverFolder: r.folder,
        serverVersion: r.version,
        rehldsWon: r.rehldsWon,
        dirExists: dirExists,
      );
      if (autoCod4Pb && args.isNotEmpty) {
        final ci = args.indexWhere((a) => a.toLowerCase() == '+connect');
        final at = ci >= 0 ? ci : args.length;
        args = <String>[...args.take(at), '+set', 'cl_punkbuster', '1', ...args.skip(at)];
      }
      if (args.isEmpty && d.key != 'vrising') {
        // no join known for this game: the address to type in, then the game starts (J9)
        await ui.note('Connect', noJoinKnown(d.name, r.host, r.port));
        if (stale()) return const JoinOutcome('cancel');
      }
      return _go(
        resolved,
        args,
        pw,
        r,
        def: d,
        launcherDirect: launcherDirect,
        resolvedIp: resolvedIp,
        isCod4x: isCod4x,
        isStale: isStale,
      );
    }

    var cands = entriesFor(d);
    if (cands.isEmpty && picked == null && chose == null) {
      final incompat = _matchingIncompatible(d, r);
      if (incompat.isNotEmpty) {
        final pick = await ui.choose(game, chooseRows(incompat));
        if (pick == null || pick.$1.incompatible) return const JoinOutcome('cancel');
        return go(pick.$1);
      }
      _answered = (r.at, pw); // Add Game to Library joins with what was answered (J14a)
      return const JoinOutcome('missing');
    }

    // J14a: the program file chosen for this join starts, whatever its version
    if (picked != null) return go(picked);
    // J13f: a version chosen from a list starts when it speaks the server's protocol, else the version question
    if (chose != null) return _chosen(r, d, game, chose, go);
    final isCrossplay = isHalfLifeFamily(d) && (r.rehldsWon?.isCrossplay ?? false);
    if (isCrossplay) {
      final rw = r.rehldsWon!;
      final allHl = halfLifeClientChoices(
        entries,
        d,
        folder: r.folder,
        catalog: catalog,
        rehldsWon: rw,
        serverProto: r.proto,
        exeVersion: exeVersion,
      );
      final fit = <JoinEntry>[
        for (final e in allHl)
          if ((e.exe.trim().isNotEmpty || e.steamAppId > 0) &&
              _speaks(d, r, e) &&
              entryCompatibleWithRehldsWon(
                catalog,
                e,
                rehldsWon: rw,
                serverProto: r.proto,
                serverFolder: r.folder,
                exeVersion: exeVersion,
              ))
            e,
      ];
      final ordered = <JoinEntry>[
        for (final e in fit) if (!isGenericHalfLifeEntry(e)) e,
        for (final e in fit) if (isGenericHalfLifeEntry(e)) e,
      ];
      if (ordered.isEmpty) {
        final kept = entries.where((e) => !e.incompatible && e.id == settings[anywayKey(game, r.proto)]).firstOrNull;
        if (kept != null) return go(kept);
        final incompat = _matchingIncompatible(d, r);
        if (incompat.isNotEmpty) {
          final pick = await ui.choose(game, chooseRows(incompat));
          if (pick == null || pick.$1.incompatible) return const JoinOutcome('cancel');
          return go(pick.$1);
        }
        final b = await ui.note('Connect', protocolMismatchLines(catalog, r.proto), button: chooseExecutable);
        return b == chooseExecutable ? _pickExe(r, pw) : const JoinOutcome('cancel');
      }
      if (ordered.length == 1) return go(ordered.single);
      final rememberKey = crossplayPickKey(d, r.folder);
      final remembered = settings[rememberKey];
      final rem = ordered.where((e) => e.id == remembered).firstOrNull;
      if (rem != null) return go(rem);
      final incompat = _matchingIncompatible(d, r, exclude: ordered);
      final pick = await ui.choose(game, chooseRows([...ordered, ...incompat]));
      if (pick == null || pick.$1.incompatible) return const JoinOutcome('cancel');
      if (pick.$2 && ordered.any((e) => e.id == pick.$1.id)) {
        settings[rememberKey] = pick.$1.id;
      }
      return go(pick.$1);
    }
    if (isHalfLifeFamily(d) && (r.proto > 0 || (r.rehldsWon != null && (r.rehldsWon!.protocols.isNotEmpty || r.rehldsWon!.clients.isNotEmpty)))) {
      var fit = [for (final e in cands) if (!e.incompatible && _speaks(d, r, e)) e];
      if (fit.isEmpty && isHalfLifeFamily(d)) {
        fit = [for (final e in entries) if (!e.incompatible && isHalfLifeClientEntry(e) && _speaks(d, r, e)) e];
      }
      if (fit.isEmpty) {
        // J13f: Start anyway with Remember my choice
        final kept = entries.where((e) => !e.incompatible && e.id == settings[anywayKey(game, r.proto)]).firstOrNull;
        if (kept != null) return go(kept);
        final incompat = _matchingIncompatible(d, r);
        if (incompat.isNotEmpty) {
          final pick = await ui.choose(game, chooseRows(incompat));
          if (pick == null || pick.$1.incompatible) return const JoinOutcome('cancel');
          return go(pick.$1);
        }
        // J13: no install of the wrong version starts; the window asks for the right program file (J14a)
        final b = await ui.note('Connect', protocolMismatchLines(catalog, r.proto), button: chooseExecutable);
        return b == chooseExecutable ? _pickExe(r, pw) : const JoinOutcome('cancel');
      }
      cands = fit;
    }
    if (d.key == 'callofduty2' && cands.length > 1 && inspectCod2 != null) {
      final cod2Proto = cod2ProtocolOf(r);
      if (cod2Proto == 120) {
        final activeCod2x = <JoinEntry>[
          for (final e in cands)
            if (inspectCod2!(e)?.cod2xActive == true) e,
        ];
        if (activeCod2x.isNotEmpty) cands = activeCod2x;
      }
    }
    if (d.key == 'callofduty4' && cands.length > 1 && inspectCod4 != null) {
      final cod4Proto = cod4ProtocolOf(r);
      if (cod4Proto >= 16) {
        final activeCod4x = <JoinEntry>[
          for (final e in cands)
            if (inspectCod4!(e)?.cod4xActive == true) e,
        ];
        if (activeCod4x.isNotEmpty) cands = activeCod4x;
      } else if (cod4Proto == 6 && r.punkBuster == true) {
        final stockEntries = <JoinEntry>[
          for (final e in cands)
            if (() {
              final info = inspectCod4!(e);
              return info != null && info.exeKind == Cod4ExeKind.retail17 && !info.cod4xActive;
            }())
              e,
        ];
        if (stockEntries.isNotEmpty) cands = stockEntries;
      }
    }
    if (cands.length == 1) return go(cands[0]);
    final remembered = settings['join.pick.$game'];
    final rem = cands.where((e) => e.id == remembered).firstOrNull;
    if (rem != null && _rememberedFitsFolder(rem, r.folder)) return go(rem);
    final pref = preferredEntry(
      catalog,
      cands,
      folder: r.folder,
      proto: r.proto,
      version: r.version,
      exeVersion: exeVersion,
    );
    if (pref != null) return go(pref);
    final shown = fittingForChoose(cands, folder: r.folder);
    if (shown.length == 1) return go(shown.single);
    final incompat = _matchingIncompatible(d, r, exclude: shown);
    final pick = await ui.choose(game, chooseRows([...shown, ...incompat]));
    if (pick == null || pick.$1.incompatible) return const JoinOutcome('cancel');
    final keep = rememberChoice(game, pick.$1, shown, pick.$2);
    if (keep != null) settings[keep.key] = keep.value;
    return go(pick.$1);
  }

  /// Validates that a remembered `join.pick.<game>` entry is compatible with the server's mod [folder],
  /// so remembering a mod-specific entry (e.g. `-game svencoop40b`) cannot hijack a different mod or base server.
  bool _rememberedFitsFolder(JoinEntry e, String folder) {
    if (e.gameKey.startsWith('callofduty')) return true;
    final sf = folder.trim().toLowerCase();
    if (sf.isEmpty) return true;
    final em = modOfLaunch(e.launchOptions).trim().toLowerCase();
    final keyMod = switch (e.gameKey) {
      'counterstrike16' => 'cstrike',
      'cs_cz' => 'czero',
      'dod_13' => 'dod',
      'tfc' => 'tfc',
      _ => '',
    };
    final exeStem = e.exe.replaceAll(r'\', '/').split('/').last.toLowerCase().replaceFirst(RegExp(r'\.exe$'), '');
    final effMod = em.isNotEmpty ? em : (keyMod.isNotEmpty ? keyMod : (exeStem == 'cstrike' ? 'cstrike' : ''));
    final isBaseEntry = effMod.isEmpty || baseModFolders.contains(effMod);
    if (baseModFolders.contains(sf)) {
      return isBaseEntry;
    }
    if (isBaseEntry) return true;
    return effMod == sf || isGoldSrcModFamilyMatch(effMod, sf);
  }

  /// Incompatible library entries matching [d] and [r]'s mod folder (shown dimmed at the bottom of Choose a version
  /// so users understand why an installed mod cannot launch instead of thinking it was not detected).
  List<JoinEntry> _matchingIncompatible(GameDef d, JoinRow r, {List<JoinEntry> exclude = const []}) {
    final f = r.folder.trim().toLowerCase();
    final wantMod = f.isNotEmpty && !baseModFolders.contains(f);
    final seenIds = <String>{for (final e in exclude) e.id};
    final seenKeys = <String>{
      for (final e in exclude)
        if (e.exe.trim().isNotEmpty) '${e.exe.replaceAll('/', r'\').toLowerCase()}|${modOfLaunch(e.launchOptions).toLowerCase()}',
    };
    final out = <JoinEntry>[];
    for (final e in entries) {
      if (!e.incompatible) continue;
      if (e.exe.trim().isEmpty && e.steamAppId <= 0) continue;
      final gameMatch = e.serves(d.key) || (isHalfLifeFamily(d) && isHalfLifeClientEntry(e));
      if (!gameMatch) continue;
      final mod = modOfLaunch(e.launchOptions).trim().toLowerCase();
      final keyMod = switch (e.gameKey) {
        'counterstrike16' => 'cstrike',
        'cs_cz' => 'czero',
        'dod_13' => 'dod',
        'tfc' => 'tfc',
        _ => '',
      };
      final effMod = mod.isNotEmpty ? mod : keyMod;
      if (wantMod) {
        final exeName = e.exe.replaceAll(r'\', '/').split('/').last;
        final dot = exeName.lastIndexOf('.');
        final stem = (dot > 0 ? exeName.substring(0, dot) : exeName).toLowerCase();
        final exactMod = effMod == f || (effMod.isEmpty && stem == f);
        final familyMod = !exactMod &&
            effMod.isNotEmpty &&
            isGoldSrcModFamilyMatch(effMod, f);
        if (!exactMod && !familyMod) continue;
      } else if (d.family == 'goldsrc') {
        if (effMod.isNotEmpty && !baseModFolders.contains(effMod)) continue;
      }
      if (!seenIds.add(e.id)) continue;
      final normExe = e.exe.replaceAll('/', r'\').toLowerCase();
      final key = normExe.isEmpty ? 'id:${e.id}' : '$normExe|$mod';
      if (!seenKeys.add(key)) continue;
      out.add(e);
    }
    out.sort(compareJoinEntries);
    return out;
  }

  /// The setting of Start anyway with Remember my choice (J13f): the entry id for servers of this protocol.
  static String anywayKey(String game, int proto) => 'join.anyway.$game.$proto';

  /// The setting of Remember my choice inside the reHLDSWON crossplay picker.
  static String crossplayPickKey(GameDef d, String folder) {
    final f = folder.trim().toLowerCase();
    return f.isNotEmpty ? 'join.pick.crossplay.$f' : 'join.pick.crossplay.${d.name}';
  }

  /// Does [e] speak the server's GoldSrc protocol / reHLDSWON client set (unknown counts as yes; other games always)?
  bool _speaks(GameDef d, JoinRow r, JoinEntry e) {
    if (!isHalfLifeFamily(d)) return true;
    final rw = r.rehldsWon;
    if (rw != null && (rw.clients.isNotEmpty || rw.protocols.isNotEmpty)) {
      return entryCompatibleWithRehldsWon(
        catalog,
        e,
        rehldsWon: rw,
        serverProto: r.proto,
        serverFolder: r.folder,
        exeVersion: exeVersion,
      );
    }
    if (r.proto <= 0) return true;
    if (isXash3dEntry(e)) return xash3dSpeaksProtocol(e, r.proto, catalog: catalog);
    final p = goldProtocolOfEntry(catalog, e, exeVersion: exeVersion);
    return p == r.proto || p == 0;
  }

  String _versionOf(JoinEntry e) {
    if (isXash3dEntry(e)) return e.note.isNotEmpty ? e.note : (e.title.isNotEmpty ? e.title : 'Xash3D');
    final p = goldProtocolOfEntry(catalog, e, exeVersion: exeVersion);
    final v = p > 0 ? catalog.goldVersion(p) : '';
    return e.note.isNotEmpty ? e.note : v.isNotEmpty ? v : e.title;
  }

  /// J13f: a chosen version; one that does not speak the server's protocol asks: Start anyway (Remember my choice),
  /// Choose other version (the list again), Cancel. Every round is a click of the user; bounded all the same.
  Future<JoinOutcome> _chosen(JoinRow r, GameDef d, String game, JoinEntry e, Future<JoinOutcome> Function(JoinEntry) go) async {
    final key = anywayKey(game, r.proto);
    for (var round = 0; round < 50; round++) {
      if (e.incompatible) return const JoinOutcome('cancel');
      if (_speaks(d, r, e) || settings[key] == e.id) return go(e);
      final (b, remember) = await ui.askRemember(versionTitle, versionText(_versionOf(e), catalog.goldVersion(r.proto)),
          const [startAnyway, chooseOtherVersion, 'Cancel']);
      if (b == startAnyway) {
        if (remember) settings[key] = e.id;
        log.log('Join: ${e.title} started anyway on protocol ${r.proto}${remember ? ' (remembered)' : ''}');
        return go(e);
      }
      if (b != chooseOtherVersion) return const JoinOutcome('cancel');
      final own = isHalfLifeFamily(d)
          ? halfLifeClientChoices(
              entries,
              d,
              folder: r.folder,
              catalog: catalog,
              rehldsWon: r.rehldsWon,
              serverProto: r.proto,
              exeVersion: exeVersion,
              includeIncompatible: true,
            )
          : fittingForChoose(entriesFor(d), folder: r.folder);
      final pick = await ui.choose(game, chooseRows(own, entries));
      if (pick == null || pick.$1.incompatible) return const JoinOutcome('cancel');
      final keep = rememberChoice(game, pick.$1, [for (final x in own) if (!x.incompatible) x], pick.$2);
      if (keep != null) settings[keep.key] = keep.value;
      e = pick.$1;
    }
    return const JoinOutcome('cancel');
  }

  /// Before a program starts: the missing runtimes of the game (J10f, 08 G42); false = the user cancelled.
  Future<bool> Function(JoinEntry e)? beforeStart;

  /// Something to say after a start was made (J10d: the launch options did not fit the Steam link).
  void Function(String text)? notice;

  Future<JoinOutcome> _go(JoinEntry e, List<String> args, String pw, JoinRow r,
      {GameDef? def, bool launcherDirect = false, String? resolvedIp, bool isCod4x = false, bool Function()? isStale}) async {
    bool stale() => isStale?.call() == true;
    if (stale()) return const JoinOutcome('cancel');
    // 08 G13c: Join servers with Steam (or never set on a Steam copy) opens the Steam link; Game executable starts the program
    // a launcher game set to Start the game directly starts its program: Steam would open its launcher
    final ld = def ?? _def(r.game.isNotEmpty ? r.game : r.title);
    final steamRunningCache = <int, bool?>{};
    Set<String>? cachedRunning;
    Set<String>? getRunning() => cachedRunning ??= runningProcesses?.call();
    bool? checkSteamAppRunning(int appId) {
      if (appId <= 0 || isSteamAppRunning == null) return null;
      return steamRunningCache.putIfAbsent(appId, () => isSteamAppRunning!(appId, e, ld));
    }

    if (!e.incomplete && isSteamGoldSrcEntry(e)) {
      final goldApp = steamAppOf(
        e,
        ld,
        folder: r.folder.isNotEmpty ? r.folder : modOfLaunch(e.launchOptions),
        chosen: true,
      );
      var goldWarm = false;
      if (goldApp > 0) {
        final exact = checkSteamAppRunning(goldApp);
        if (exact != null) {
          goldWarm = exact;
        } else {
          final running = getRunning();
          goldWarm = running != null && running.isNotEmpty && isGoldSrcExeRunning(e.exe, running);
        }
      }
      if (goldWarm) {
        final ip = resolvedIp ?? await _ipv4(r.host);
        if (stale()) return const JoinOutcome('cancel');
        final sport = r.qport > 0 ? r.qport : r.port;
        final steamDef = (ld != null && isSteamDef(ld) && ld.family == 'goldsrc')
            ? ld
            : (catalog.byKey(e.gameKey) ?? catalog.byKey('halflife_steam'));
        final warmUrl = steamUrl(steamDef, steamDef?.name ?? r.game, ip, sport, password: pw);
        if (warmUrl != null) {
          final err = await launcher.open(warmUrl);
          log.log('Join (Steam, already running): ${e.title} $warmUrl -> ${err ?? 'started'}');
          if (err == null && pw.isNotEmpty && steamDef?.passwordMode != 'none' && !plainPasswordRx.hasMatch(pw)) {
            notice?.call(warmPasswordNotSentText);
          }
          return err == null ? JoinOutcome('steam', log.redact(warmUrl), e.exe, e.id) : JoinOutcome('failed', err);
        }
        if (ip == null) {
          const msg = 'Could not resolve server address for Steam connect.';
          log.log('Join (Steam, already running): ${e.title} ${r.host}:$sport -> $msg');
          return const JoinOutcome('failed', msg);
        }
      }
    }
    final isVrising = ld?.key == 'vrising';
    final direct = ld != null && isLauncherGame(ld) && (launcherDirect || settings['join.mode.${ld.key}'] == 'direct');
    final bySteam = joinsBySteam(e, launcherDirect: direct, def: ld);
    final canSteamConnect = ld != null && isSteamDef(ld) && !steamRuns(ld) && !steamNoConnect.contains(ld.key);
    var warmRunning = false;
    if (!e.incomplete && bySteam && !isVrising && canSteamConnect) {
      final steamApp = steamAppOf(
        e,
        ld,
        folder: r.folder.isNotEmpty ? r.folder : modOfLaunch(e.launchOptions),
        chosen: e.useSteam,
      );
      if (steamApp > 0) {
        final exact = checkSteamAppRunning(steamApp);
        if (exact != null) {
          warmRunning = exact;
        } else {
          final running = getRunning();
          if (running != null && running.isNotEmpty) {
            warmRunning = isSteamGoldSrcEntry(e)
                ? isGoldSrcExeRunning(e.exe, running)
                : isUniqueSteamExeRunning(e.exe, running);
          }
        }
      }
    }
    // steam://connect and V Rising connect tokens need IPv4
    final ip = isVrising
        ? (resolvedIp ?? await _ipv4(r.host))
        : (bySteam && !(ld != null && steamRuns(ld)) ? (resolvedIp ?? await _ipv4(r.host)) : null);
    if (stale()) return const JoinOutcome('cancel');
    if (warmRunning && ip == null) {
      final sport = r.qport > 0 ? r.qport : r.port;
      const msg = 'Could not resolve server address for Steam connect.';
      log.log('Join (Steam, already running): ${e.title} ${r.host}:$sport -> $msg');
      return const JoinOutcome('failed', msg);
    }
    final target = JoinTarget(
      args,
      ipv4: ip,
      port: r.qport > 0 ? r.qport : r.port,
      gamePort: r.port,
      queryPort: r.qport,
      password: pw,
      locked: r.locked,
      persistenceVersion: isVrising ? _vrisingPersistenceVersion(e) : vrisingDefaultPersistenceVersion,
      folder: r.folder,
      game: r.game,
    );
    // Project Zomboid direct EXE launch needs Steam running for Steamworks init; fall back to Steam when closed.
    var planEntry = e;
    if (!e.incomplete && ld?.key == 'projectzomboid' && !bySteam && !e.useSteam && inSteamApps(e.exe)) {
      final running = getRunning();
      final steamBin = findSteamExe?.call()?.trim() ?? '';
      if (running != null &&
          running.isNotEmpty &&
          steamBin.isNotEmpty &&
          !running.any((p) => matchesProcessName(p, 'steam.exe') || matchesProcessName(p, 'steam'))) {
        planEntry = e.copyWith(useSteam: true);
      }
    }
    // 07 J10b: the one planned start
    final plan = planStart(
      planEntry,
      def: def ?? ld,
      join: target,
      launcherDirect: direct,
      windows: windows,
      steamClientExe: findSteamExe?.call(),
      warmRunning: warmRunning,
      isCod4x: isCod4x,
    );
    if (!plan.canStart) {
      // No executable and no Steam launch URL: let the caller show the picker / Game required dialog.
      return plan.reason == noProgramText ? const JoinOutcome('missing') : JoinOutcome('failed', plan.reason);
    }
    if (plan.bySteam) {
      if (stale()) return const JoinOutcome('cancel');
      final err = await runPlan(launcher, plan, windows: windows);
      final shown = plan.spec != null ? '${plan.spec!.file} ${masked(plan.spec!.args, pw).join(' ')}' : plan.url;
      final prefix = warmRunning && plan.spec == null && plan.url.startsWith('steam://connect/')
          ? 'Join (Steam, already running)'
          : 'Join (Steam)';
      log.log('$prefix: ${e.title} $shown -> ${err ?? 'started'}');
      if (err == null && plan.note.isNotEmpty) notice?.call(plan.note);
      return err == null ? JoinOutcome('steam', log.redact(plan.spec != null ? plan.line : plan.url), e.exe, e.id) : JoinOutcome('failed', err);
    }
    if (beforeStart != null && !await beforeStart!(e)) return const JoinOutcome('cancel');
    if (stale()) return const JoinOutcome('cancel');
    final err = await runPlan(launcher, plan, windows: windows);
    log.log('Join: ${e.title} ${e.launchOptions} ${masked(args, pw).join(' ')} -> ${err ?? 'started'}');
    return err == null
        ? JoinOutcome('started', e.title, e.exe.isNotEmpty ? e.exe : (plan.spec?.file ?? ''), e.id)
        : JoinOutcome('failed', err);
  }
}
