part of 'rcon.dart';

/// Scoped [Listenable] that subscribes to preview-relevant RCON changes for one server key.
class _ServerPreviewListenable extends Listenable {
  const _ServerPreviewListenable(this._registry, this._serverKey);

  final _ActiveRconRegistry _registry;
  final String _serverKey;

  @override
  void addListener(VoidCallback listener) => _registry.addPreviewListener(_serverKey, listener);

  @override
  void removeListener(VoidCallback listener) => _registry.removePreviewListener(_serverKey, listener);
}

/// Global registry so `DetailsBand` can read live RCON players and run `setCvar`, and traffic pause reaches all controllers.
class _ActiveRconRegistry extends ChangeNotifier {
  final List<RconController> _all = <RconController>[];
  final Map<String, Set<VoidCallback>> _previewListeners = <String, Set<VoidCallback>>{};

  void register(RconController c) {
    if (!_all.contains(c)) {
      _all.add(c);
    }
  }

  void unregister(RconController c) {
    _all.remove(c);
  }

  void ping() => notifyListeners();

  Listenable previewChangesFor(String serverKey) => _ServerPreviewListenable(this, serverKey);

  void addPreviewListener(String serverKey, VoidCallback listener) {
    if (serverKey.isEmpty) {
      return;
    }
    (_previewListeners[serverKey] ??= <VoidCallback>{}).add(listener);
  }

  void removePreviewListener(String serverKey, VoidCallback listener) {
    final set = _previewListeners[serverKey];
    if (set == null) {
      return;
    }
    set.remove(listener);
    if (set.isEmpty) {
      _previewListeners.remove(serverKey);
    }
  }

  void pingPreview(String oldKey, String newKey) {
    void fire(String key) {
      if (key.isEmpty) {
        return;
      }
      final set = _previewListeners[key];
      if (set == null || set.isEmpty) {
        return;
      }
      for (final fn in List<VoidCallback>.of(set)) {
        fn();
      }
    }

    fire(oldKey);
    if (newKey != oldKey) {
      fire(newKey);
    }
  }

  void onTrafficPauseChanged() {
    for (final c in List<RconController>.of(_all)) {
      c._onTrafficPauseChanged();
    }
  }

  void onPasswordPolicyChanged(
    String host,
    int port, {
    required bool forgot,
    RconController? exclude,
  }) {
    final targetHost = host.toLowerCase();
    for (final c in List<RconController>.of(_all)) {
      if (c._disposed || identical(c, exclude)) {
        continue;
      }
      final r = c.row;
      if (r == null) {
        continue;
      }
      if (r.rec.host.toLowerCase() == targetHost && r.rec.port == port) {
        var changed = false;
        if (c.remember) {
          c.remember = false;
          changed = true;
        }
        if (forgot) {
          if (c.password.isNotEmpty) {
            c.password = '';
            changed = true;
          }
          c.passwordSyncSeq++;
          changed = true;
        }
        if (changed) {
          c._notify();
        }
      }
    }
  }

  void broadcastServerRules(
    String serverKey,
    Map<String, String> rules, {
    RconController? exclude,
  }) {
    for (final c in List<RconController>.of(_all)) {
      if (c._disposed || identical(c, exclude)) {
        continue;
      }
      if (c.row?.key == serverKey || c._serverRules.containsKey(serverKey)) {
        c._storeServerRules(serverKey, rules);
      }
    }
  }

  RconController? forServer(String serverKey) {
    if (serverKey.isEmpty) {
      return null;
    }
    RconController? fallback;
    for (var i = _all.length - 1; i >= 0; i--) {
      final c = _all[i];
      if (!c._disposed && c.row?.key == serverKey) {
        if (c.connected) {
          return c;
        }
        fallback ??= c;
      }
    }
    return fallback;
  }
}

/// Extension holding admin actions, tab completion, auto-status, live chat, and CVAR editing on [RconController].
extension RconControllerAdmin on RconController {
  static const Set<String> _genericMultiModHlKeys = <String>{
    'halflife_steam',
    'halflife_won',
    'halflife_xash3d',
  };

  /// All maps for the Maps tab: server maps merged with known VPK/stock maps (server maps first, deduplicated).
  /// Rotation-indexed (`BF2`, `BF3`) and TrackMania (`GBX`) map lists preserve exact server order, indices, and filenames.
  List<(String, String)> get allMaps {
    if (protocol == 'BF2' || protocol == 'BF3' || protocol == 'GBX') {
      return List<(String, String)>.of(maps);
    }
    final folder = row?.rec.folder ?? '';
    final appId = row?.rec.appId ?? 0;
    final gameId = _gameIdOf(row);
    final isGenericHl = _genericMultiModHlKeys.contains(gameId);
    final String gKey;
    if (!isGenericHl && hasStockMapsForKey(gameId)) {
      gKey = gameId;
    } else if (folder.isNotEmpty && hasStockMapsForKey(folder)) {
      gKey = folder;
    } else {
      gKey = gameId;
    }
    final merged = mergeServerAndStockMaps([for (final m in maps) m.$2], gameOrMod: gKey, appId: appId);
    final byLow = <String, (String, String)>{for (final m in maps) m.$2.toLowerCase(): m};
    return <(String, String)>[
      for (final name in merged) byLow[name.toLowerCase()] ?? ('$name.bsp', name),
    ];
  }

  /// Preferred map-change command detected from live A2S rules (`amx_map`, `sm_map`, or default `changelevel`).
  String get detectedMapChangeCommand {
    final rules = _serverRules[row?.key ?? ''];
    if (rules == null || rules.isEmpty) {
      return protocol == 'HL' || protocol == 'HL2' ? 'changelevel' : 'map';
    }
    return detectMapChangeCommand(rules, defaultCommand: protocol == 'HL' || protocol == 'HL2' ? 'changelevel' : 'map');
  }

  void _storeServerRules(String serverKey, Map<String, String> immutableRules) {
    final prev = _serverRules[serverKey];
    if (prev != null &&
        prev.length == immutableRules.length &&
        prev.entries.every((e) => immutableRules[e.key] == e.value)) {
      return;
    }
    if (prev == null) {
      while (_serverRules.length >= RconController._maxServerRulesCache) {
        _serverRules.remove(_serverRules.keys.first);
      }
    }
    _serverRules[serverKey] = immutableRules;
    if (row?.key == serverKey) {
      _notify();
    }
  }

  /// Updates the known A2S rules for [serverKey] (supplied by `DetailsBody`) so admin-mod map commands are detected,
  /// broadcasting across all live controllers targeting [serverKey].
  void updateServerRules(String serverKey, Map<String, String> rules) {
    if (serverKey.isEmpty) {
      return;
    }
    final immutable = Map<String, String>.unmodifiable(rules);
    _storeServerRules(serverKey, immutable);
    RconController._registry.broadcastServerRules(serverKey, immutable, exclude: this);
  }

  /// Secret-filtered persistent command history entries (oldest first).
  List<String> get persistentHistory => _historyStore.history.entries;

  /// Computes tab-completion candidates and longest common prefix for [input].
  RconCompletionResult completeCommand(String input) {
    final completer = RconCompleter(
      protocol: protocol,
      setKey: activeSetKey,
      history: _historyStore.history.entries,
      serverCommands: _serverCommands,
      maps: [for (final m in allMaps) protocol == 'GBX' ? m.$1 : m.$2],
    );
    return completer.complete(input);
  }

  /// Queries `cmdlist` / `cvarlist` (or `listcmds` for id Tech 4) to enrich tab-completion with server commands.
  Future<void> fetchServerCommands() async {
    if (!connected) {
      return;
    }
    await _guard((l) async {
      final knowsStatus = activeSet?.knowsStatus ?? true;
      final cmds = switch (l.protocol) {
        'HL' || 'Q3' || 'QW' || 'MoHAA' => const <String>['cmdlist', 'cvarlist'],
        'HL2' => knowsStatus ? const <String>['cvarlist'] : const <String>[],
        'D3' => const <String>['listcmds'],
        _ => const <String>[],
      };
      if (cmds.isEmpty) {
        return;
      }
      final found = <String>{..._serverCommands};
      for (final c in cmds) {
        try {
          final out = await l.exec(c);
          found.addAll(parseServerCompleteOutput(out));
        } on RconError {
          // ignore if server disables cmdlist/cvarlist
        }
      }
      if (identical(_link, l)) {
        _serverCommands
          ..clear()
          ..addAll(found);
      }
    }, retryOnReconnect: true);
  }

  /// Sends a chat message (`say`) to the connected server.
  Future<void> sendChat(String text) => say(text);

  /// Clears unread `@` admin alert badge counter.
  void clearAdminAlerts() {
    if (unreadAdminAlerts == 0) {
      return;
    }
    unreadAdminAlerts = 0;
    _notify();
  }

  /// Configures automatic `status` player polling (5..600 s, default 30 s). Stops automatically on auth error.
  void setAutoStatus(bool enabled, {int? seconds}) {
    if (seconds != null) {
      autoStatusSeconds = seconds.clamp(5, 600);
      passwords.store.write(RconController._kAutoStatusSec, '$autoStatusSeconds');
    }
    autoStatus = enabled;
    passwords.store.write(RconController._kAutoStatus, enabled ? '1' : '0');
    _restartAutoStatusTimer();
    _notify();
  }

  /// Kicks one or more players with an optional [reason], then refreshes the players list once.
  Future<void> kickPlayers(List<RconPlayer> list, {String? reason}) async {
    if (list.isEmpty) {
      return;
    }
    final cleanReason = (reason ?? '').trim();
    final rev0 = _playersRev;
    await _guard((l) async {
      final targets = _playersRev == rev0 ? list : <RconPlayer>[for (final p in list) if (_playerStillPresent(p)) p];
      if (targets.isEmpty) {
        _say('Player left before command ran.', bad: true);
        return;
      }
      for (final p in targets) {
        await l.kick(p, reason: cleanReason);
        _consoleAdd('Kicked ${Q3Text.plain(p.name)}.');
      }
      _changed();
      _playersOf(l, await l.players());
    });
  }

  /// Kicks [p] and immediately invokes [onConnect] when the kick succeeds.
  Future<bool> kickAndConnect(RconPlayer p, VoidCallback onConnect) async {
    var kicked = false;
    final rev0 = _playersRev;
    await _guard((l) async {
      if (_playersRev != rev0 && !_playerStillPresent(p)) {
        _say('Player left before command ran.', bad: true);
        return;
      }
      await l.kick(p);
      _consoleAdd('Kicked ${Q3Text.plain(p.name)} before connecting.');
      kicked = true;
      _changed();
    });
    if (kicked && !_disposed) {
      onConnect();
    }
    return kicked;
  }

  /// Bans one or more players by ID or IP (or automatic ID-then-IP fallback when [byIp] is null), optionally kicking them,
  /// then refreshes the players list once.
  Future<void> banPlayers(
    List<RconPlayer> list,
    int minutes, {
    required bool? byIp,
    required bool kick,
    String reason = '',
  }) async {
    if (list.isEmpty) {
      return;
    }
    if (minutes < 0) {
      _say(banMinutesHint, bad: true);
      return;
    }
    if (!canBanTime && minutes != 0) {
      _say('This game only supports permanent bans.', bad: true);
      return;
    }
    final min = minutes;
    final rev0 = _playersRev;
    final set = activeSet;
    final autoKick = set != null && rconBanAutoKicks(set, setKey: activeSetKey);
    final effKick = kick && !autoKick;
    await _guard((l) async {
      final targets = _playersRev == rev0 ? list : <RconPlayer>[for (final p in list) if (_playerStillPresent(p)) p];
      if (targets.isEmpty) {
        _say('Player left before command ran.', bad: true);
        return;
      }
      final skipped = <String>[];
      for (final p in targets) {
        try {
          var usedIp = byIp ?? false;
          if (l is RconBanAdvanced) {
            final adv = l as RconBanAdvanced;
            if (byIp == null && set != null) {
              final planned = planRconBan(
                set,
                p,
                min,
                kick: effKick,
                forceIp: null,
                reason: reason,
                protocolOverride: protocol,
                gameKey: activeGameKey,
              );
              if (planned == null) {
                throw const RconError('This game cannot ban this player from here (no ID or IP known).');
              }
              usedIp = !planned.$2;
            }
            if (usedIp) {
              await adv.banIp(p, min, kick: effKick, reason: reason);
            } else {
              await adv.banId(p, min, kick: effKick, reason: reason);
            }
          } else {
            await l.ban(p, min);
            if (effKick) {
              try {
                await l.kick(p, reason: reason);
              } on RconError {
                // already gone
              }
            }
          }
          final how = min == 0 ? 'permanent' : '$min min';
          _consoleAdd('Banned ${Q3Text.plain(p.name)} by ${usedIp ? 'IP' : 'ID'} ($how)${effKick ? ' + kick' : ''}.');
        } on RconError catch (e) {
          if (e.message == rconLostMessage || targets.length == 1) {
            rethrow;
          }
          skipped.add('${Q3Text.plain(p.name)} (${e.message})');
        }
      }
      if (skipped.isNotEmpty) {
        _say('Skipped ${skipped.length} player(s): ${skipped.join(', ')}', bad: true);
      }
      _changed();
      _playersOf(l, await l.players());
    });
  }

  /// Manually bans a SteamID/GUID, login/name, or IP/CIDR address for [minutes] (`0` = permanent), then refreshes bans.
  Future<bool> addManualBan(String idOrIp, int minutes, {required bool byIp}) async {
    final target = idOrIp.trim();
    final set = activeSet;
    if (target.isEmpty) {
      _say(set?.isNameBanTarget == true && !byIp ? 'Enter a valid player name or login.' : 'Enter a SteamID or IP address.', bad: true);
      return false;
    }
    if (minutes < 0) {
      _say(banMinutesHint, bad: true);
      return false;
    }
    if (!canBanTime && minutes != 0) {
      _say('This game only supports permanent bans.', bad: true);
      return false;
    }
    if (byIp && !isValidBanIpOrCidr(target)) {
      _say('Enter a valid IP address.', bad: true);
      return false;
    }
    if (!byIp && set != null && !isValidBanIdTarget(target, set)) {
      _say(set.isNameBanTarget ? 'Enter a valid player name or login.' : 'Enter a valid SteamID or GUID.', bad: true);
      return false;
    }
    final min = minutes;
    return _guard((l) async {
      if (l is RconBanAdvanced) {
        await (l as RconBanAdvanced).addManualBan(target, min, byIp: byIp);
      } else {
        final plan = planManualBan(target, min, byIp: byIp);
        if (plan != null) {
          for (final cmd in plan.wireCommands) {
            await l.exec(cmd);
          }
        } else {
          final safe = rconSafe(target);
          if (byIp) {
            await l.exec('addip $min $safe');
          } else {
            await l.exec('banid $min $safe');
          }
        }
      }
      _consoleAdd('Added ${byIp ? 'IP' : 'ID'} ban $target (${min == 0 ? 'permanent' : '$min min'}).');
      if (canListBans) {
        _bansOf(l, await l.bans());
      }
    });
  }

  /// Manually unbans an ID/login/name or IP/CIDR (for listless games such as ARK and Project Zomboid).
  Future<bool> unbanManual(String idOrIp, {required bool byIp}) async {
    final target = idOrIp.trim();
    final set = activeSet;
    if (target.isEmpty || set == null) {
      _say(byIp ? 'Enter a valid IP address.' : (set?.isNameBanTarget == true ? 'Enter a valid player name or login.' : 'Enter a valid SteamID or GUID.'), bad: true);
      return false;
    }
    if (byIp && !isValidBanIpOrCidr(target)) {
      _say('Enter a valid IP address.', bad: true);
      return false;
    }
    if (!byIp && !isValidBanIdTarget(target, set)) {
      _say(set.isNameBanTarget ? 'Enter a valid player name or login.' : 'Enter a valid SteamID or GUID.', bad: true);
      return false;
    }
    final plan = planManualUnban(target, byIp: byIp);
    if (plan == null) {
      _say('This game cannot lift bans from here.', bad: true);
      return false;
    }
    return _guard((l) async {
      if (l is RconManualUnban) {
        await (l as RconManualUnban).unbanManual(target, byIp: byIp);
      } else {
        for (final cmd in plan.wireCommands) {
          await l.exec(cmd);
        }
      }
      _consoleAdd('Removed ban $target.');
      if (canListBans) {
        _bansOf(l, await l.bans());
      }
    });
  }

  /// Shared side-effect-free command plans for capability checks, confirmation previews, and execution.
  RconCommandPlan? planKick(RconPlayer p, {String reason = ''}) {
    final set = activeSet;
    if (set == null) {
      return null;
    }
    return planRconKick(set, p, reason: reason, protocolOverride: protocol);
  }

  RconCommandPlan? planBan(RconPlayer p, int minutes, {bool kick = false, bool? forceIp, String reason = ''}) {
    final set = activeSet;
    if (set == null) {
      return null;
    }
    return planRconBan(
      set,
      p,
      minutes,
      kick: kick,
      forceIp: forceIp,
      reason: reason,
      protocolOverride: protocol,
      gameKey: activeGameKey,
    )?.$1;
  }

  RconCommandPlan? planManualBan(String target, int minutes, {required bool byIp, String reason = ''}) {
    final set = activeSet;
    if (set == null) {
      return null;
    }
    return planRconManualBan(set, target, minutes, byIp: byIp, reason: reason, protocolOverride: protocol);
  }

  RconCommandPlan? planUnban(RconBan b) {
    final set = activeSet;
    if (set == null) {
      return null;
    }
    return planRconUnban(set, b, protocolOverride: protocol);
  }

  RconCommandPlan? planManualUnban(String target, {required bool byIp}) {
    final set = activeSet;
    if (set == null) {
      return null;
    }
    return planRconManualUnban(set, target, byIp: byIp, protocolOverride: protocol);
  }

  String _resolveMapArg(String map, {required bool forPreview}) {
    final trimmed = map.trim();
    if (protocol == 'GBX') {
      for (final m in maps) {
        if (m.$2 == trimmed || m.$1 == trimmed) return m.$1;
      }
      final low = trimmed.toLowerCase();
      for (final m in maps) {
        if (m.$2.toLowerCase() == low || m.$1.toLowerCase() == low) return m.$1;
      }
      return trimmed;
    }
    if ((protocol == 'BF2' || protocol == 'BF3') && !RegExp(r'^\d{1,4}$').hasMatch(trimmed)) {
      for (var i = 0; i < maps.length; i++) {
        if (maps[i].$2 == trimmed) {
          return RegExp(r'^\d{1,4}$').hasMatch(maps[i].$1) ? maps[i].$1 : '$i';
        }
      }
      final low = trimmed.toLowerCase();
      for (var i = 0; i < maps.length; i++) {
        if (maps[i].$2.toLowerCase() == low) {
          return RegExp(r'^\d{1,4}$').hasMatch(maps[i].$1) ? maps[i].$1 : '$i';
        }
      }
      return forPreview ? '<index>' : trimmed;
    }
    return trimmed;
  }

  RconCommandPlan? planChangeMap(String map, {bool kickAll = false, String? overrideCmd}) {
    final set = activeSet;
    if (set == null) {
      return null;
    }
    var effectiveOverride = (overrideCmd ?? '').trim();
    if (effectiveOverride.isEmpty && !kickAll) {
      final detected = detectedMapChangeCommand;
      if (detected == 'amx_map' || detected == 'sm_map') {
        effectiveOverride = detected;
      }
    }
    if (protocol == 'GBX' && effectiveOverride.isEmpty) {
      final file = _resolveMapArg(map, forPreview: true);
      if (file.isEmpty || file.codeUnits.any((c) => c < 32)) return null;
      final cmd = 'changemap $file';
      return RconCommandPlan([cmd], preview: cmd);
    }
    final arg = effectiveOverride.isEmpty ? _resolveMapArg(map, forPreview: true) : map;
    return planRconChangeMap(set, arg, kickAll: kickAll, overrideCmd: effectiveOverride.isEmpty ? null : effectiveOverride);
  }

  RconCommandPlan? planSay(String text) {
    final set = activeSet;
    if (set == null) {
      return null;
    }
    return planRconSay(set, text);
  }

  RconCommandPlan? planServerPassword(String? newPassword) {
    final set = activeSet;
    if (set == null) {
      return null;
    }
    return planRconServerPassword(set, newPassword, protocolOverride: protocol);
  }

  RconCommandPlan? planQuickAction(RconQuickAction action) {
    final set = activeSet;
    if (set == null) {
      return null;
    }
    return planRconQuickAction(
      set,
      action,
      protocolOverride: protocol,
      gameKey: activeGameKey,
      setKey: activeSetKey,
      currentMap: row?.rec.map ?? '',
      folder: row?.rec.folder ?? '',
    );
  }

  /// Current friendly-fire state from live server rules when available, else null.
  bool? get friendlyFireEnabled {
    final set = activeSet;
    if (set == null) {
      return null;
    }
    final key = rconFriendlyFireRuleKey(
      set,
      protocolOverride: protocol,
      gameKey: activeGameKey,
      setKey: activeSetKey,
      folder: row?.rec.folder ?? '',
    );
    if (key == null) {
      return null;
    }
    final rules = currentServerRules;
    if (rules.isEmpty) {
      return null;
    }
    final want = key.toLowerCase();
    for (final e in rules.entries) {
      final k = e.key.trim().toLowerCase();
      if (k == want || (want == 'friendlyfire' && (k == 'vars.friendlyfire' || k == 'friendlyfire'))) {
        final v = e.value.trim().toLowerCase();
        if (v == '1' || v == 'true' || v == 'on' || v == 'yes') {
          return true;
        }
        if (v == '0' || v == 'false' || v == 'off' || v == 'no') {
          return false;
        }
      }
    }
    return null;
  }

  /// Executes a capability-gated [RconQuickAction] using the exact same [RconCommandPlan] shown in confirmation.
  /// Pass [confirmedPlan] so the executed commands never drift if server state refreshes while the dialog is open.
  Future<bool> runQuickAction(RconQuickAction action, {RconCommandPlan? confirmedPlan}) async {
    final plan = confirmedPlan ?? planQuickAction(action);
    if (!connected || plan == null || plan.isEmpty) {
      return false;
    }
    final ok = await _guard((l) async {
      if (l is RconPlanRunner) {
        await (l as RconPlanRunner).execPlan(plan);
      } else {
        for (final cmd in plan.wireCommands) {
          await l.exec(cmd);
        }
      }
      if (identical(_link, l) && action == RconQuickAction.saveWorld) {
        status = 'World save requested.';
        statusBad = false;
      }
      _changed();
    });
    if (ok && (action == RconQuickAction.friendlyFireOn || action == RconQuickAction.friendlyFireOff)) {
      final r = row;
      if (r != null) {
        onRulesRefresh?.call(r);
      }
    }
    return ok;
  }

  /// Changes the map using [overrideCmd] (`amx_map` / `sm_map` / `changelevel` / `map`), or auto-detected admin-mod command.
  Future<void> changeMap(String map, {bool kickAll = false, String? overrideCmd}) async {
    if (protocol == 'GBX' && (overrideCmd ?? '').trim().isEmpty) {
      final targetFile = _resolveMapArg(map, forPreview: false);
      if (targetFile.isEmpty || targetFile.codeUnits.any((c) => c < 32)) {
        return;
      }
      await changeLevel(targetFile, kickAll: false);
      return;
    }
    final resolved = (overrideCmd ?? '').trim().isEmpty ? _resolveMapArg(map, forPreview: false) : map;
    final cleanMap = rconSafe(resolved);
    if (cleanMap.isEmpty) {
      return;
    }
    final cmd = (overrideCmd ?? '').trim().toLowerCase();
    if (cmd == 'amx_map' || cmd == 'sm_map') {
      await _guard((l) async {
        await l.exec('$cmd $cleanMap');
        _consoleAdd('Changing the level to $cleanMap ($cmd).');
        if (identical(_link, l)) {
          status = 'Level changed to $cleanMap';
          statusBad = false;
        }
        _changed();
      });
      return;
    }
    if (cmd == 'changelevel' || cmd == 'map') {
      await changeLevel(cleanMap, kickAll: kickAll);
      return;
    }
    if (cmd.isEmpty && !kickAll) {
      final detected = detectedMapChangeCommand;
      if (detected == 'amx_map' || detected == 'sm_map') {
        await changeMap(cleanMap, kickAll: false, overrideCmd: detected);
        return;
      }
    }
    await changeLevel(cleanMap, kickAll: kickAll);
  }

  /// True when the active RCON protocol supports writing server CVARs directly (`<name> "<value>"` or Frostbite `vars.<name> "<value>"`).
  bool get canEditCvars => (activeSet?.knowsStatus ?? false) || protocol == 'BF3';

  /// Sets a server CVAR via RCON, masking secret CVARs in console/status, and triggers a rules refresh.
  Future<bool> setCvar(String name, String value) async {
    if (!canEditCvars) {
      _say('This game does not support editing cvars from here.', bad: true);
      return false;
    }
    final cleanName = name.trim();
    if (!rconValidCvarName.hasMatch(cleanName)) {
      _say('Invalid cvar name.', bad: true);
      return false;
    }
    final cleanVal = rconSafe(value, allowSemicolon: false);
    final hideVal = isSecretCvarName(cleanName) || (password.isNotEmpty && cleanVal.contains(password));
    if (hideVal && cleanVal.isNotEmpty) {
      _rememberSessionSecret(cleanVal);
    }
    final ok = await _guard((l) async {
      final String cmd;
      if (l.protocol == 'BF3') {
        final fbName = cleanName.toLowerCase().startsWith('vars.')
            ? 'vars.${cleanName.substring(5)}'
            : 'vars.$cleanName';
        cmd = '$fbName "$cleanVal"';
      } else {
        cmd = '$cleanName "$cleanVal"';
      }
      final reply = await l.exec(cmd);
      if (l.protocol == 'BF3' && reply.trim().toUpperCase() != 'OK') {
        final reason = reply.trim().isEmpty ? 'no OK acknowledgement' : reply.trim();
        throw RconError('The server rejected the cvar change ($reason).');
      }
      _consoleAdd(hideVal ? 'Set $cleanName = "****".' : _redactLine('Set $cleanName = "$cleanVal".'));
      _changed();
    });
    if (ok) {
      final r = row;
      if (r != null) {
        onRulesRefresh?.call(r);
      }
    }
    return ok;
  }
}
