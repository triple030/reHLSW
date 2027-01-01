/// RCON command tab-completion engine, protocol command tables, and secret-filtering persistent history.
library;

import 'dart:convert';

import '../common/json_bounded.dart';
import '../common/text.dart';

const int rconMaxPersistentHistory = 200;

/// Built-in command lists per RCON protocol family.
const Map<String, List<String>> rconBuiltinCommands = {
  'HL': [
    'addip',
    'amx_ban',
    'amx_kick',
    'amx_map',
    'amx_who',
    'banid',
    'changelevel',
    'cmdlist',
    'cvarlist',
    'echo',
    'exec',
    'kick',
    'listid',
    'listip',
    'log',
    'logaddress_add',
    'logaddress_del',
    'map',
    'maps',
    'meta',
    'mp_autoteambalance',
    'mp_freezetime',
    'mp_friendlyfire',
    'mp_limitteams',
    'mp_maxrounds',
    'mp_roundtime',
    'mp_startmoney',
    'mp_timelimit',
    'removeid',
    'removeip',
    'restart',
    'say',
    'stats',
    'status',
    'sv_alltalk',
    'sv_cheats',
    'sv_gravity',
    'sv_restart',
    'sv_restartround',
    'users',
    'version',
    'writeid',
    'writeip',
  ],
  'HL2': [
    'addip',
    'banid',
    'changelevel',
    'cvarlist',
    'echo',
    'exec',
    'find',
    'kick',
    'kickid',
    'listid',
    'listip',
    'log',
    'logaddress_add',
    'logaddress_add_http',
    'logaddress_del',
    'logaddress_del_http',
    'map',
    'maps',
    'mp_autoteambalance',
    'mp_freezetime',
    'mp_friendlyfire',
    'mp_limitteams',
    'mp_maxrounds',
    'mp_pause_match',
    'mp_restartgame',
    'mp_roundtime',
    'mp_startmoney',
    'mp_timelimit',
    'mp_unpause_match',
    'mp_warmup_end',
    'mp_warmup_start',
    'removeid',
    'removeip',
    'say',
    'sm',
    'sm_ban',
    'sm_kick',
    'sm_map',
    'sm_who',
    'stats',
    'status',
    'sv_alltalk',
    'sv_cheats',
    'sv_gravity',
    'version',
    'writeid',
    'writeip',
  ],
  'Q2': [
    'cmdlist',
    'dir',
    'exec',
    'fraglimit',
    'gamemap',
    'heartbeat',
    'kick',
    'map',
    'password',
    'say',
    'serverinfo',
    'status',
    'sv addip',
    'sv listip',
    'sv removeip',
    'timelimit',
  ],
  'Q3': [
    'addip',
    'clientkick',
    'cmdlist',
    'cvarlist',
    'devmap',
    'dir',
    'exec',
    'fdir',
    'fraglimit',
    'g_banIPs',
    'g_gametype',
    'kick',
    'map',
    'map_restart',
    'onlykick',
    'removeip',
    'say',
    'serverinfo',
    'status',
    'sv_maprotation',
    'sv_maxclients',
    'timelimit',
    'vstr',
  ],
  'QW': [
    'addip',
    'cmdlist',
    'cvarlist',
    'deathmatch',
    'exec',
    'fraglimit',
    'kick',
    'listip',
    'map',
    'maplist',
    'removeip',
    'say',
    'status',
    'teamplay',
    'timelimit',
  ],
  'D3': [
    'dir',
    'exec',
    'gamekick',
    'listcmds',
    'nextMap',
    'say',
    'si_map',
    'spawnserver',
    'status',
  ],
  'BF': [
    'admin.addAddressToBanList',
    'admin.addKeyToBanList',
    'admin.changeMap',
    'admin.kickPlayer',
    'admin.listBannedAddresses',
    'admin.listBannedKeys',
    'admin.removeAddressFromBanList',
    'admin.removeKeyFromBanList',
    'game.listMaps',
    'game.listPlayers',
    'game.sayAll',
  ],
  'BF2': [
    'admin.kickPlayer',
    'admin.listBannedAddresses',
    'admin.listBannedKeys',
    'admin.listPlayers',
    'admin.nextLevel',
    'admin.runNextLevel',
    'game.sayAll',
    'help',
    'mapList.list',
    'users',
  ],
  'BF3': [
    'admin.eventsEnabled',
    'admin.help',
    'admin.kickPlayer',
    'admin.listPlayers',
    'admin.say',
    'banList.add',
    'banList.list',
    'banList.remove',
    'mapList.list',
    'mapList.runNextRound',
    'mapList.setNextMapIndex',
    'serverInfo',
    'vars.maxPlayers',
    'vars.serverName',
  ],
  'BE': [
    '#lock',
    '#mission',
    '#reassign',
    '#restart',
    '#shutdown',
    '#unlock',
    'addBan',
    'admins',
    'bans',
    'kick',
    'loadBans',
    'loadScripts',
    'maxPing',
    'missions',
    'players',
    'reloadBans',
    'removeBan',
    'say',
    'version',
  ],
  'HLL': [
    'broadcast',
    'get mapsforrotation',
    'get permabans',
    'get players',
    'kick',
    'map',
    'permaban',
    'unban',
  ],
  'WEBRCON': [
    'banid',
    'banlistex',
    'kick',
    'playerlist',
    'say',
    'server.save',
    'status',
    'unban',
  ],
  'MINECRAFT': [
    'ban',
    'ban-ip',
    'banlist',
    'deop',
    'difficulty',
    'gamemode',
    'gamerule',
    'kick',
    'list',
    'op',
    'pardon',
    'pardon-ip',
    'save-all',
    'save-off',
    'save-on',
    'say',
    'seed',
    'stop',
    'time',
    'tp',
    'weather',
    'whitelist',
  ],
  'ARK': [
    'AllowPlayerToJoinNoCheck',
    'BanPlayer',
    'Broadcast',
    'DestroyWildDinos',
    'DisallowPlayerToJoinNoCheck',
    'DoExit',
    'GetChat',
    'KickPlayer',
    'ListPlayers',
    'SaveWorld',
    'ServerChat',
    'ServerChatTo',
    'ServerChatToPlayer',
    'SetMessageOfTheDay',
    'SetTimeOfDay',
    'ShowMessageOfTheDay',
    'UnbanPlayer',
  ],
  'ZOMBOID': [
    'additem',
    'adduser',
    'addvehicle',
    'addxp',
    'alarm',
    'banid',
    'banuser',
    'chopper',
    'clear',
    'createhorde',
    'godmode',
    'grantadmin',
    'gunshot',
    'help',
    'invisible',
    'kickuser',
    'lightning',
    'noclip',
    'players',
    'quit',
    'releasesafehouse',
    'reloadoptions',
    'removeuserfromwhitelist',
    'save',
    'servermsg',
    'setaccesslevel',
    'showoptions',
    'startrain',
    'startstorm',
    'stoprain',
    'stopweather',
    'teleport',
    'teleportto',
    'thunder',
    'unbanid',
    'unbanuser',
    'voiceban',
  ],
  'GBX': [
    'ban',
    'bans',
    'changemap',
    'GetServerName',
    'GetServerPassword',
    'GetSystemInfo',
    'GetVersion',
    'kick',
    'maps',
    'next',
    'players',
    'restart',
    'say',
    'SetServerName',
    'SetServerPassword',
    'status',
    'unban',
  ],
  'PBUCON': [
    'pb_sv_ban',
    'pb_sv_banlist',
    'pb_sv_kick',
    'pb_sv_plist',
    'pb_sv_say',
    'pb_sv_unban',
    'pb_sv_ver',
  ],
};

final RegExp _secretTokenRx = RegExp(
  r'(?:^|[\s;/"=.])(?:\w*pass(?:word|wd)\w*|sv_setsteamaccount|sv_rcon_\w*|logaddress_(?:add|del)_http|secret\w*|token\w*|api_?key\w*|login|auth(?:enticate)?)(?:$|[\s;/"=:.])',
  caseSensitive: false,
);

final RegExp _rconInlineSecretRx = RegExp(
  r'(?:^|;)\s*rcon\s+\S+',
  caseSensitive: false,
);

/// Returns true when [cmd] sets, queries, or transmits a password, token, or login secret
/// and must never be persisted in command history.
bool isSecretRconCommand(String cmd, {String currentPassword = ''}) {
  final t = cmd.trim();
  if (t.isEmpty) return false;
  if (currentPassword.isNotEmpty && t.contains(currentPassword)) return true;
  return _secretTokenRx.hasMatch(t) || _rconInlineSecretRx.hasMatch(t);
}

/// Persistent RCON command history that automatically filters out secret commands and caps size.
class RconCommandHistory {
  RconCommandHistory({this.maxEntries = rconMaxPersistentHistory});

  final int maxEntries;
  final List<String> _entries = [];

  List<String> get entries => List.unmodifiable(_entries);

  /// Records [cmd] if non-empty and not secret; returns true when stored.
  bool record(String cmd, {String currentPassword = ''}) {
    final clean = TextSafe.clean(cmd, 512).trim();
    if (clean.isEmpty || isSecretRconCommand(clean, currentPassword: currentPassword)) return false;
    _entries.remove(clean);
    _entries.add(clean);
    if (_entries.length > maxEntries) {
      _entries.removeRange(0, _entries.length - maxEntries);
    }
    return true;
  }

  /// Removes the oldest entry if non-empty.
  bool removeOldest() {
    if (_entries.isEmpty) return false;
    _entries.removeAt(0);
    return true;
  }

  /// Clears all persisted history entries.
  void clear() => _entries.clear();

  String toJsonString() => jsonEncode(_entries);

  static RconCommandHistory fromJsonString(String raw, {int maxEntries = rconMaxPersistentHistory}) {
    final hist = RconCommandHistory(maxEntries: maxEntries);
    if (raw.trim().isEmpty) return hist;
    final obj = boundedJson(raw, maxChars: 256 * 1024, maxDepth: 4);
    if (obj is! List) return hist;
    for (final item in obj.take(maxEntries * 2)) {
      if (item is String) hist.record(item);
    }
    return hist;
  }
}

final RegExp _serverCmdLine = RegExp(r'^\s*([A-Za-z_#][A-Za-z0-9_.\-]{1,63})\b');
const Set<String> _noiseWords = {'cvar', 'list', 'total', 'commands', 'command', 'print', 'unknown'};

/// Extracts command/cvar names from server `cmdlist`, `cvarlist`, `find`, or `listcmds` output.
List<String> parseServerCompleteOutput(String output) {
  final out = <String>[];
  final seen = <String>{};
  for (final raw in output.split('\n').take(8000)) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('-') || line.startsWith('=')) continue;
    final m = _serverCmdLine.firstMatch(line);
    if (m == null) continue;
    final token = m.group(1)!;
    final low = token.toLowerCase();
    if (_noiseWords.contains(low)) continue;
    if (seen.add(low)) out.add(token);
  }
  return out;
}

/// Result of a tab-completion query.
class RconCompletionResult {
  const RconCompletionResult({
    required this.prefix,
    required this.commonPrefix,
    required this.candidates,
  });

  final String prefix;
  final String commonPrefix;
  final List<String> candidates;

  bool get isEmpty => candidates.isEmpty;
  bool get isUnique => candidates.length == 1;
}

const Set<String> _mapArgCommands = {
  'changelevel',
  'map',
  'amx_map',
  'sm_map',
  'devmap',
  'admin.changemap',
  '#mission',
  'spawnserver',
  'si_map',
  'changemap',
};

/// Tab-completion engine combining built-in protocol commands, session history, server `cmdlist`/`cvarlist`, and maps.
class RconCompleter {
  RconCompleter({
    required this.protocol,
    this.setKey = '',
    Iterable<String> history = const [],
    Iterable<String> serverCommands = const [],
    Iterable<String> maps = const [],
  })  : _history = history.toList(),
        _serverCommands = serverCommands.toList(),
        _maps = maps.toList();

  final String protocol;
  final String setKey;
  final List<String> _history;
  final List<String> _serverCommands;
  final List<String> _maps;

  void addServerCommands(Iterable<String> cmds) => _serverCommands.addAll(cmds);
  void setMaps(Iterable<String> maps) {
    _maps
      ..clear()
      ..addAll(maps);
  }

  void addHistory(String cmd) {
    if (!isSecretRconCommand(cmd) && cmd.trim().isNotEmpty) {
      _history.add(cmd.trim());
    }
  }

  /// Computes completion candidates and longest common prefix for [input].
  RconCompletionResult complete(String input) {
    final sk = setKey.trim().toUpperCase();
    final builtin = sk == 'SOURCE_RCON_CONSOLE'
        ? const <String>[]
        : (rconBuiltinCommands[sk] ??
            rconBuiltinCommands[protocol] ??
            rconBuiltinCommands[protocol == 'MoHAA' ? 'Q3' : ''] ??
            const <String>[]);
    final trimmedLeft = input.trimLeft();
    final spaceIdx = trimmedLeft.indexOf(' ');
    if (spaceIdx > 0) {
      final head = trimmedLeft.substring(0, spaceIdx);
      if (_mapArgCommands.contains(head.toLowerCase()) && _maps.isNotEmpty) {
        final argPrefix = trimmedLeft.substring(spaceIdx + 1).trimLeft();
        return _matchPool('$head ', argPrefix, _maps);
      }
      // Match multi-word built-in commands (e.g. Q2 `sv listip`, HLL `get players`) and non-secret history.
      return _matchPool('', trimmedLeft, [
        for (final b in builtin)
          if (b.contains(' ')) b,
        for (final h in _history)
          if (!isSecretRconCommand(h)) h,
      ]);
    }

    final pool = <String>[
      ...builtin,
      ..._serverCommands,
      for (final h in _history)
        if (!isSecretRconCommand(h)) h.split(RegExp(r'\s+')).first,
    ];
    return _matchPool('', trimmedLeft, pool);
  }

  static RconCompletionResult _matchPool(String lead, String prefix, Iterable<String> pool) {
    final lowPrefix = prefix.toLowerCase();
    final byLower = <String, String>{};
    for (final item in pool) {
      final t = item.trim();
      if (t.isEmpty) continue;
      final low = t.toLowerCase();
      if (low.startsWith(lowPrefix)) {
        byLower.putIfAbsent(low, () => t);
      }
    }
    final candidates = byLower.values.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    if (candidates.isEmpty) {
      return RconCompletionResult(prefix: '$lead$prefix', commonPrefix: '$lead$prefix', candidates: const []);
    }
    final lcp = _longestCommonPrefix(candidates);
    return RconCompletionResult(
      prefix: '$lead$prefix',
      commonPrefix: '$lead$lcp',
      candidates: [for (final c in candidates) '$lead$c'],
    );
  }

  static String _longestCommonPrefix(List<String> items) {
    if (items.isEmpty) return '';
    var prefix = items.first;
    for (var i = 1; i < items.length; i++) {
      final other = items[i];
      var j = 0;
      final maxLen = prefix.length < other.length ? prefix.length : other.length;
      while (j < maxLen && prefix.substring(j, j + 1).toLowerCase() == other.substring(j, j + 1).toLowerCase()) {
        j++;
      }
      prefix = prefix.substring(0, j);
      if (prefix.isEmpty) break;
    }
    return prefix;
  }
}
