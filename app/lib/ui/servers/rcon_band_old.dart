part of 'rcon_band.dart';

/// The old Rcon panel of the Original looks (12 R17b, pictures `LOOK/02-servers/08-rcon-panel`): places of the old
/// `RconPanel` in band pixels: Rcon password, field, Connect, Remember, the status; the tab strip at 30; the tab's
/// parts from 62, its buttons in a 104 px column at the right. Mounted only when an Original look is active.
class _OldRconBand extends StatefulWidget {
  const _OldRconBand({
    required this.look,
    required this.controller,
    required this.height,
    this.onConnectServer,
  });

  final String look;
  final RconController controller;
  final double height;
  final void Function(ListRow row)? onConnectServer;

  @override
  State<_OldRconBand> createState() => _OldRconBandState();
}

class _OldRconBandState extends State<_OldRconBand> {
  final TextEditingController _pw = TextEditingController();
  final TextEditingController _user = TextEditingController();
  final TextEditingController _port = TextEditingController();
  final TextEditingController _input = TextEditingController();
  final TextEditingController _chatInput = TextEditingController();
  final TextEditingController _minutes = TextEditingController(text: '0');
  final TextEditingController _logAddr = TextEditingController();
  final TextEditingController _logBindPort = TextEditingController();
  final TextEditingController _mapsFilter = TextEditingController();
  final TextEditingController _bansFilter = TextEditingController();
  final TextEditingController _oldSearch = TextEditingController();
  late final FocusNode _inputFocus = FocusNode(debugLabel: 'rcon input', onKeyEvent: _inputKey);
  final FocusNode _chatFocus = FocusNode(debugLabel: 'rcon chat input');
  final FocusNode _oldSearchFocus = FocusNode(debugLabel: 'rcon old search');

  int _tab = 0;
  Set<int> _selectedPlayers = <int>{};
  int _player = -1, _map = -1, _ban = -1;
  String _selectedMapName = '';
  String _selectedBanKey = '';
  String _mapCmdOverride = '';
  bool _oldSearchOpen = false;
  int _oldSearchMatchIdx = 0;
  int _seenSearchSeq = 0;

  List<String> _playerKeys = const <String>[];
  List<String> _mapKeys = const <String>[];
  List<String> _banKeys = const <String>[];
  bool _kickAll = false;
  String _shownKey = '';
  int _prefilled = 0;
  int _pwSyncSeq = 0;

  RconController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _seenSearchSeq = _c.consoleSearchSeq;
    _pwSyncSeq = _c.passwordSyncSeq;
    _c.addListener(_sync);
    _c.consoleSearchTick.addListener(_onConsoleSearchRequest);
    _logAddr.text = _c.logAddress;
    _logBindPort.text = _c.logBindPort > 0 ? '${_c.logBindPort}' : '';
    _c.setLogTabActive(_tab == 5);
    _apply(rebuild: false);
  }

  @override
  void didUpdateWidget(_OldRconBand old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, widget.controller)) {
      old.controller.setLogTabActive(null);
      old.controller.removeListener(_sync);
      old.controller.consoleSearchTick.removeListener(_onConsoleSearchRequest);
      _seenSearchSeq = widget.controller.consoleSearchSeq;
      _pwSyncSeq = widget.controller.passwordSyncSeq;
      widget.controller.addListener(_sync);
      widget.controller.consoleSearchTick.addListener(_onConsoleSearchRequest);
      _logAddr.text = _c.logAddress;
      _logBindPort.text = _c.logBindPort > 0 ? '${_c.logBindPort}' : '';
      _c.setLogTabActive(_tab == 5);
      _apply(rebuild: false);
    }
  }

  void _onConsoleSearchRequest() {
    if (!mounted) {
      return;
    }
    final seq = _c.consoleSearchSeq;
    if (seq == _seenSearchSeq) {
      return;
    }
    _seenSearchSeq = seq;
    final delta = _c.consoleSearchDelta;
    setState(() {
      _tab = 0;
      if (delta == 0 || !_oldSearchOpen) {
        _oldSearchOpen = true;
        _oldSearchMatchIdx = 0;
      } else {
        final matches = _oldConsoleMatches();
        if (matches.isNotEmpty) {
          _oldSearchMatchIdx = (_oldSearchMatchIdx + delta) % matches.length;
          if (_oldSearchMatchIdx < 0) {
            _oldSearchMatchIdx += matches.length;
          }
        }
      }
    });
    if (_oldSearchOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _oldSearchFocus.requestFocus();
        }
      });
    }
  }

  List<int> _oldConsoleMatches() {
    final q = _oldSearch.text.trim().toLowerCase();
    if (q.isEmpty) {
      return const <int>[];
    }
    final out = <int>[];
    final lines = _c.console.lines;
    for (var i = 0; i < lines.length; i++) {
      if (Q3Text.plain(lines[i]).toLowerCase().contains(q)) {
        out.add(i);
      }
    }
    return out;
  }

  static int _keep(int sel, List<String> before, List<String> now) {
    if (sel < 0 || sel >= before.length) {
      return -1;
    }
    if (sel < now.length && now[sel] == before[sel]) {
      return sel;
    }
    return now.indexOf(before[sel]);
  }

  void _sync() => _apply(rebuild: true);

  void _apply({required bool rebuild}) {
    final k = _c.row?.key ?? '';
    if (k != _shownKey) {
      _shownKey = k;
      _pw.text = _c.password;
      _user.text = _c.user;
      _port.text = _c.rconPort;
      _player = _map = _ban = -1;
      _selectedPlayers = <int>{};
      _selectedMapName = '';
      _selectedBanKey = '';
      _mapCmdOverride = '';
    }
    if (_c.passwordSyncSeq != _pwSyncSeq) {
      _pwSyncSeq = _c.passwordSyncSeq;
      _pw.text = _c.password;
    }
    if (_tab == 1 && _c.unreadAdminAlerts > 0) {
      _c.clearAdminAlerts();
    }
    final players = <String>[for (final p in _c.players) '${p.slot}|${p.id}|${p.name}|${p.address}'];
    final maps = <String>[for (final x in _c.maps) x.$2];
    final bans = <String>[for (final x in _c.bans) x.selectionKey];

    final nextSel = <int>{};
    for (final idx in _selectedPlayers) {
      final kept = _keep(idx, _playerKeys, players);
      if (kept >= 0) {
        nextSel.add(kept);
      }
    }
    _selectedPlayers = nextSel;
    _player = _keep(_player, _playerKeys, players);
    if (_player >= 0 && _selectedPlayers.isEmpty) {
      _selectedPlayers = <int>{_player};
    }
    _map = _keep(_map, _mapKeys, maps);
    _ban = _keep(_ban, _banKeys, bans);
    _playerKeys = players;
    _mapKeys = maps;
    _banKeys = bans;

    if (_c.logAddress != _logAddr.text && _c.logging) {
      _logAddr.text = _c.logAddress;
    }
    if (_c.prefilled != _prefilled) {
      _prefilled = _c.prefilled;
      _pw.text = _c.password;
      _input.text = _c.draft;
      _tab = _c.startTab.clamp(0, rconTabs.length - 1);
      _c.setLogTabActive(_tab == 5);
      if (_c.draft.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _inputFocus.requestFocus();
            _input.selection = TextSelection.collapsed(offset: _input.text.length);
          }
        });
      }
      if (rebuild && mounted) {
        setState(() {});
      }
    }
  }

  @override
  void dispose() {
    _c.setLogTabActive(null);
    _c.removeListener(_sync);
    _c.consoleSearchTick.removeListener(_onConsoleSearchRequest);
    _pw.dispose();
    _user.dispose();
    _port.dispose();
    _input.dispose();
    _chatInput.dispose();
    _minutes.dispose();
    _logAddr.dispose();
    _logBindPort.dispose();
    _mapsFilter.dispose();
    _bansFilter.dispose();
    _oldSearch.dispose();
    _inputFocus.dispose();
    _chatFocus.dispose();
    _oldSearchFocus.dispose();
    super.dispose();
  }

  KeyEventResult _inputKey(FocusNode n, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (e.logicalKey == LogicalKeyboardKey.tab && _c.connected && _input.text.trim().isNotEmpty) {
      applyRconCompletion(_c, _input);
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.arrowUp || e.logicalKey == LogicalKeyboardKey.arrowDown) {
      if (!_c.hasSessionHistory) {
        return KeyEventResult.ignored;
      }
      final t = e.logicalKey == LogicalKeyboardKey.arrowUp
          ? _c.historyUp(current: _input.text)
          : _c.historyDown(current: _input.text);
      _input.value = TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _connect() {
    if (_c.state != RconState.off) {
      _c.disconnect();
      return;
    }
    if (_c.row == null) {
      return;
    }
    _c.password = _pw.text;
    _c.user = _user.text;
    _c.rconPort = _port.text;
    unawaited(_c.connect());
  }

  void _connectOnEnter() {
    if (_c.state == RconState.off) {
      _connect();
    }
  }

  void _toggleLog() {
    if (_c.logging || _c.startingLog) {
      unawaited(_c.stopLog());
    } else {
      _c.setLogAddress(_logAddr.text);
      final portText = _logBindPort.text.trim();
      if (portText.isEmpty || portText == '0') {
        _c.setLogBindPort(0);
      } else {
        final parsed = rconPortOf(portText);
        if (parsed == null) {
          _c.status = 'Log port: a number from 1 to 65535.';
          _c.statusBad = true;
          _c.addConsoleNote(_c.status);
          return;
        }
        _c.setLogBindPort(parsed);
      }
      unawaited(_c.startLog());
    }
  }

  void _send() {
    final t = _input.text;
    if (t.trim().isEmpty || !_c.connected) {
      return;
    }
    _input.clear();
    unawaited(_c.send(t));
  }

  void _sendChat() {
    final t = _chatInput.text;
    if (t.trim().isEmpty || !_c.connected || !_c.canSay) {
      return;
    }
    _chatInput.clear();
    unawaited(_c.sendChat(t));
  }

  void _openTab(int i) {
    setState(() => _tab = i);
    _c.onWorkspaceTabSelected(i);
    if (!_c.connected) {
      return;
    }
    switch (i) {
      case 2:
        unawaited(_c.loadPlayers());
      case 3:
        unawaited(_c.loadMaps());
      case 4:
        unawaited(_c.loadBans());
    }
  }

  String get _server => Q3Text.plain(_c.row?.row.name ?? '').trim();

  VoidCallback? get _connectCallback {
    final r = _c.row;
    if (r == null) {
      return null;
    }
    final cb = widget.onConnectServer;
    if (cb != null) {
      return () => cb(r);
    }
    final hook = rconJoinRowHook;
    return hook != null ? () => hook(r) : null;
  }

  Future<bool> _ask(String title, String text, String yes, {String? commandPreview}) async {
    final ok = await confirmRconAction(
      context,
      title: title,
      message: text,
      confirmLabel: yes,
      commandPreview: commandPreview,
    );
    return ok && mounted;
  }

  List<RconPlayer> get _chosenPlayers {
    if (_selectedPlayers.isNotEmpty) {
      final sorted = _selectedPlayers.toList()..sort();
      return <RconPlayer>[
        for (final i in sorted)
          if (i >= 0 && i < _c.players.length) _c.players[i],
      ];
    }
    if (_player >= 0 && _player < _c.players.length) {
      return <RconPlayer>[_c.players[_player]];
    }
    return const <RconPlayer>[];
  }

  bool _stillTarget(RconController ctl, String? rowKey) =>
      mounted && identical(_c, ctl) && rconTargetStillValid(ctl, rowKey);

  static bool _playerStillPresent(RconController ctl, RconPlayer p) =>
      ctl.players.any((x) => rconSamePlayer(x, p));

  Future<void> _kick() async {
    final ctl = _c;
    final rowKey = ctl.row?.key;
    final chosen = _chosenPlayers;
    if (chosen.isEmpty) {
      return;
    }
    if (chosen.length == 1) {
      final p = chosen.first;
      final preview = ctl.planKick(p)?.displayPreview;
      if (await _ask('Kick player', 'Kick ${Q3Text.plain(p.name)} from $_server?', 'Kick', commandPreview: preview) &&
          _stillTarget(ctl, rowKey) &&
          _playerStillPresent(ctl, p)) {
        await ctl.kick(p);
      }
      return;
    }
    final plans = <RconCommandPlan>[
      for (final p in chosen)
        if (ctl.planKick(p) != null) ctl.planKick(p)!,
    ];
    if (await _ask('Kick player', 'Kick ${chosen.length} players from $_server?', 'Kick', commandPreview: formatRconCommandPreview(plans)) &&
        _stillTarget(ctl, rowKey)) {
      final still = <RconPlayer>[for (final p in chosen) if (_playerStillPresent(ctl, p)) p];
      if (still.isNotEmpty) {
        await ctl.kickPlayers(still);
      }
    }
  }

  Future<void> _banPlayer() async {
    final ctl = _c;
    final rowKey = ctl.row?.key;
    final chosen = _chosenPlayers;
    if (chosen.isEmpty) {
      return;
    }
    final minutesText = ctl.canBanTime ? _minutes.text : '0';
    final min = banMinutes(minutesText);
    if (min == null) {
      await ctl.ban(chosen.first, minutesText);
      return;
    }
    final how = min == 0 ? 'permanently' : 'for $min minutes';
    if (chosen.length == 1) {
      final p = chosen.first;
      final banPlan = ctl.planBan(p, min, kick: false);
      final kickPlan = ctl.planKick(p);
      final cmds = <String>[
        ...?banPlan?.wireCommands,
        ...?kickPlan?.wireCommands,
      ];
      final preview = cmds.isEmpty ? null : cmds.join('; ');
      if (await _ask('Ban player', 'Ban ${Q3Text.plain(p.name)} $how?', 'Ban', commandPreview: preview) &&
          _stillTarget(ctl, rowKey) &&
          _playerStillPresent(ctl, p)) {
        await ctl.ban(p, minutesText);
      }
      return;
    }
    final byIp = !ctl.canBanId && ctl.canBanIp;
    final plans = <RconCommandPlan>[
      for (final p in chosen)
        if (ctl.planBan(p, min, kick: true, forceIp: byIp) != null) ctl.planBan(p, min, kick: true, forceIp: byIp)!,
    ];
    if (await _ask('Ban player', 'Ban ${chosen.length} players $how and kick?', 'Ban', commandPreview: formatRconCommandPreview(plans)) &&
        _stillTarget(ctl, rowKey)) {
      final still = <RconPlayer>[for (final p in chosen) if (_playerStillPresent(ctl, p)) p];
      if (still.isNotEmpty) {
        await ctl.banPlayers(still, min, byIp: byIp, kick: true);
      }
    }
  }

  void _playersContextMenu(Set<int> indices, Offset at) {
    final ctl = _c;
    final rowKey = ctl.row?.key;
    final sorted = indices.toList()..sort();
    final list = <RconPlayer>[
      for (final i in sorted)
        if (i >= 0 && i < ctl.players.length) ctl.players[i],
    ];
    if (list.isEmpty) {
      return;
    }
    final entries = buildRconPlayerContextMenu(
      context: context,
      controller: ctl,
      selected: list,
      ask: _ask,
      confirm: _ask,
      validateTarget: () => _stillTarget(ctl, rowKey),
      onConnectServer: _connectCallback,
    );
    showMenuAt(context, at, entries, minWidth: 190);
  }

  String get _chosenMap =>
      _selectedMapName.isNotEmpty ? _selectedMapName : (_map >= 0 && _map < _c.maps.length ? _c.maps[_map].$2 : '');

  void _mapsFiltered() => setState(() {
    final name = _chosenMap;
    if (name.isNotEmpty && !filteredRconMapNames(_c.allMaps, _mapsFilter.text).contains(name)) {
      _selectedMapName = '';
      _map = -1;
    }
  });

  void _bansFiltered() => setState(() {
    final b = _chosenBan;
    if (b != null && !_filteredBans.contains(b)) {
      _selectedBanKey = '';
      _ban = -1;
    }
  });

  Future<void> _change([String? explicitMap]) async {
    final ctl = _c;
    final rowKey = ctl.row?.key;
    final mapName = explicitMap ?? _chosenMap;
    if (mapName.isEmpty) {
      return;
    }
    final override = _mapCmdOverride.trim();
    final effectiveCmd = override.isEmpty ? ctl.detectedMapChangeCommand : override;
    final willKickAll = _kickAll && ctl.hasKickChange && effectiveCmd != 'amx_map' && effectiveCmd != 'sm_map';
    final prompt = willKickAll
        ? 'Change the level of $_server to $mapName (kick all players)?'
        : 'Change the level of $_server to $mapName?';
    final preview = ctl.planChangeMap(mapName, kickAll: willKickAll, overrideCmd: override.isEmpty ? null : override)?.displayPreview;
    if (await _ask('Change level', prompt, 'Change level', commandPreview: preview) && _stillTarget(ctl, rowKey)) {
      await ctl.changeMap(mapName, kickAll: willKickAll, overrideCmd: override.isEmpty ? null : override);
    }
  }

  List<RconBan> get _filteredBans {
    final q = _bansFilter.text.trim().toLowerCase();
    if (q.isEmpty) {
      return _c.bans;
    }
    return <RconBan>[
      for (final b in _c.bans)
        if (b.value.toLowerCase().contains(q) || b.kind.toLowerCase().contains(q) || b.info.toLowerCase().contains(q)) b,
    ];
  }

  RconBan? get _chosenBan {
    if (_selectedBanKey.isNotEmpty) {
      for (final b in _c.bans) {
        if (b.selectionKey == _selectedBanKey) {
          return b;
        }
      }
    }
    return _ban >= 0 && _ban < _c.bans.length ? _c.bans[_ban] : null;
  }

  Future<void> _unban([RconBan? explicit]) async {
    final ctl = _c;
    final rowKey = ctl.row?.key;
    final b = explicit ?? _chosenBan;
    if (b == null) {
      return;
    }
    final preview = ctl.planUnban(b)?.displayPreview;
    if (await _ask('Unban', 'Lift the ban of ${b.value}?', 'Unban', commandPreview: preview) &&
        _stillTarget(ctl, rowKey) &&
        ctl.bans.any((x) => x.selectionKey == b.selectionKey)) {
      await ctl.unban(b);
    }
  }

  void _openUndocked() {
    unawaited(
      openUndockedConsoleWindow(
        context,
        controller: _c,
        onConnectServer: widget.onConnectServer,
      ),
    );
  }

  void _redraw(VoidCallback f) => setState(f);

  @override
  Widget build(BuildContext context) {
    final look = widget.look;
    final k = OldInk.of(context, look);
    final win = k.window;
    return ListenableBuilder(
      key: const ValueKey<String>('rcon-band'),
      listenable: _c,
      builder: (context, _) => LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth, h = widget.height;
          const top = 62.0;
          final ch = math.max(0.0, h - 64);
          final lw = math.max(0.0, w - 120), sx = w - 112;
          final on = _c.connected && !_c.busy;
          VoidCallback? when(bool ok, VoidCallback f) => ok ? f : null;
          Widget at(double x, double y, Widget child, {double? width, double? height}) => Positioned(
            left: x,
            top: y,
            width: width == null ? null : math.max(0.0, width),
            height: height == null ? null : math.max(0.0, height),
            child: child,
          );
          Widget button(String? key, String label, double x, double y, VoidCallback? onTap, {double width = 104}) =>
              at(x, y, _oldButton(look, key, label, width, onTap), width: width, height: 24);

          Widget text(double x, double y, String s, Color col, {double size = 13, double? width}) => at(x, y, OldText(s, look: look, color: col, size: size, width: width));
          final (String st, bool bad) = switch (_c.state) {
            RconState.connected => (_c.status.isEmpty ? 'Connected' : _c.status, _c.statusBad),
            RconState.connecting => ('Connecting ...', false),
            _ => (_c.row == null ? rconChoose : _c.status, _c.statusBad),
          };
          // Measure header labels and Connect/Disconnect button dynamically for longer translations.
          final pwX = math.max(98.0, PxPaint.width(look, 'Rcon password') + 6);
          final connectLabel = _c.state == RconState.off ? 'Connect' : 'Disconnect';
          final connectX = pwX + 170 + 8;
          final connectW = PxButton.widthOf(connectLabel, minWidth: 86);
          final rememberX = connectX + connectW + 10;
          final rememberW = math.max(110.0, 22.0 + PxPaint.width(look, 'Remember'));
          var hx = rememberX + rememberW + 10;
          final extra = <Widget>[];
          if (_c.needsUser) {
            final userLabelW = math.max(40.0, PxPaint.width(look, 'User:') + 8);
            extra
              ..add(text(hx, 6, 'User:', k.base))
              ..add(at(hx + userLabelW, 2, SkinField(key: const ValueKey<String>('rcon:user'), controller: _user, maxLength: 32, heightPx: 22, onSubmitted: (_) => _connectOnEnter()), width: 100, height: 22));
            hx += userLabelW + 100 + 12;
          }
          if (_c.needsPort) {
            final portLabelW = math.max(36.0, PxPaint.width(look, 'Port:') + 8);
            extra
              ..add(text(hx, 6, 'Port:', k.base))
              ..add(at(hx + portLabelW, 2, SkinField(key: const ValueKey<String>('rcon:port'), controller: _port, maxLength: 5, heightPx: 22, onSubmitted: (_) => _connectOnEnter()), width: 50, height: 22));
            hx += portLabelW + 50 + 12;
          }
          final tab = _tab;
          final showActions = hasRconQuickActions(_c);
          final actionsW = PxButton.widthOf('Actions', minWidth: 66);
          final findW = PxButton.widthOf('Find', minWidth: 56);
          final completeW = PxButton.widthOf('Complete', minWidth: 72);
          final historyW = PxButton.widthOf('History', minWidth: 64);
          final undockW = PxButton.widthOf('Undock', minWidth: 64);
          const btnGap = 6.0;
          const moreW = 36.0;
          final fullConsoleBtnsW = (showActions ? actionsW + btnGap : 0.0) +
              findW +
              btnGap +
              completeW +
              btnGap +
              historyW +
              btnGap +
              undockW;
          final showFullConsoleBtns = tab == 0 && w >= _OldTabs.totalWidth + fullConsoleBtnsW + 10;
          final showCompactActions = showActions && w >= actionsW + moreW + 16;
          final showTabActions = showActions && tab != 0 && w >= actionsW + 8;
          final tabsMaxW = tab == 0
              ? (showFullConsoleBtns
                  ? math.max(0.0, w - fullConsoleBtnsW - 6)
                  : math.max(0.0, w - (showCompactActions ? actionsW + moreW + 8 : moreW + 4)))
              : (showTabActions ? math.max(0.0, w - actionsW - 4) : w);
          Widget oldActionsButton(double x) => at(
            math.max(0.0, x),
            30,
            Builder(
              builder: (bCtx) => _oldButton(
                look,
                'rcon:actions-btn',
                'Actions',
                actionsW,
                () {
                  final rb = bCtx.findRenderObject() as RenderBox?;
                  final pos = rb == null ? Offset.zero : rb.localToGlobal(Offset(0, rb.size.height));
                  showMenuAt(
                    bCtx,
                    pos,
                    minWidth: 200,
                    anchorRect: rb == null ? null : (rb.localToGlobal(Offset.zero) & rb.size),
                    openerToken: bCtx,
                    buildRconQuickActionsMenu(bCtx, _c),
                  );
                },
              ),
            ),
            width: actionsW,
            height: 24,
          );
          final tabsW = math.min(tabsMaxW, _OldTabs.totalWidth);
          final Widget tabsWidget = tabsMaxW < _OldTabs.totalWidth
              ? SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: _OldTabs.totalWidth,
                    height: 24,
                    child: _OldTabs(look: look, ink: k, window: win, active: tab, onTap: _openTab),
                  ),
                )
              : _OldTabs(look: look, ink: k, window: win, active: tab, onTap: _openTab);
          final parts = <Widget>[
            text(0, 6, 'Rcon password', k.base),
            at(pwX, 2, SkinField(key: const ValueKey<String>('rcon:password'), controller: _pw, obscure: true, maxLength: 128, heightPx: 22, onSubmitted: (_) => _connectOnEnter()), width: 170, height: 22),
            // without a server there is nothing to connect to
            button('rcon:connect', connectLabel, connectX, 1, when(_c.row != null || _c.state != RconState.off, _connect), width: connectW),
            at(
              rememberX,
              6,
              GestureDetector(
                behavior: HitTestBehavior.translucent,
                onSecondaryTapUp: !_c.hasSavedPassword
                    ? null
                    : (d) => showMenuAt(context, d.globalPosition, <MenuEntry>[
                        MenuEntry('Forget saved password', onTap: () {
                          _c.forgetSavedPassword();
                          _pw.clear();
                        }),
                      ]),
                child: CheckLabel('Remember', key: const ValueKey<String>('rcon:remember'), checked: _c.remember, onChanged: _c.setRemember),
              ),
            ),
            ...extra,
            if (st.isNotEmpty && w - hx >= 20)
              at(hx, 6, OldText(st, key: const ValueKey<String>('rcon:status'), look: look, color: bad ? OldInk.error : k.dim, width: math.max(40, w - hx))),
            at(
              0,
              30,
              tabsWidget,
              width: tabsW,
              height: 24,
            ),
            if (showTabActions) oldActionsButton(w - actionsW),
          ];
          void closeOldSearch() => _redraw(() {
            _oldSearchOpen = false;
            _oldSearch.clear();
            _oldSearchMatchIdx = 0;
          });
          void toggleOldSearch() => _redraw(() {
            _oldSearchOpen = !_oldSearchOpen;
            if (_oldSearchOpen) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) {
                  _oldSearchFocus.requestFocus();
                }
              });
            } else {
              _oldSearch.clear();
              _oldSearchMatchIdx = 0;
            }
          });
          switch (tab) {
            case 0:
              final matches = _oldSearchOpen ? _oldConsoleMatches() : const <int>[];
              final safeIdx = matches.isEmpty ? -1 : _oldSearchMatchIdx.clamp(0, matches.length - 1);
              final activeLine = safeIdx >= 0 ? matches[safeIdx] : -1;
              if (showFullConsoleBtns) {
                final undockX = w - undockW;
                final historyX = undockX - btnGap - historyW;
                final completeX = historyX - btnGap - completeW;
                final findX = completeX - btnGap - findW;
                final actionsX = findX - btnGap - actionsW;
                parts.addAll(<Widget>[
                  if (showActions) oldActionsButton(actionsX),
                  button('rcon:console-find-btn', 'Find', findX, 30, toggleOldSearch, width: findW),
                  button(
                    'rcon:complete',
                    'Complete',
                    completeX,
                    30,
                    when(_c.connected, () => applyRconCompletion(_c, _input)),
                    width: completeW,
                  ),
                  at(
                    historyX,
                    30,
                    Builder(
                      builder: (bCtx) => _oldButton(
                        look,
                        'rcon:history',
                        'History',
                        historyW,
                        when(_c.connected, () => showRconHistoryMenu(bCtx, _c, _input, _inputFocus)),
                      ),
                    ),
                    width: historyW,
                    height: 24,
                  ),
                  button('rcon:undock', 'Undock', undockX, 30, when(_c.row != null, _openUndocked), width: undockW),
                ]);
              } else {
                // Keep Actions, Find, Complete, History, and Undock reachable in narrower windows.
                if (showCompactActions) {
                  parts.add(oldActionsButton(w - moreW - 4 - actionsW));
                }
                parts.add(
                  at(
                    math.max(0.0, w - moreW),
                    30,
                    Builder(
                      builder: (bCtx) => _oldButton(
                        look,
                        'rcon:console-more',
                        '...',
                        moreW,
                        () {
                          final rb = bCtx.findRenderObject() as RenderBox?;
                          final pos = rb == null ? Offset.zero : rb.localToGlobal(Offset(0, rb.size.height));
                          final histEntries = _c.persistentHistory.reversed.take(40).toList();
                          showMenuAt(
                            bCtx,
                            pos,
                            minWidth: 160,
                            anchorRect: rb == null ? null : (rb.localToGlobal(Offset.zero) & rb.size),
                            openerToken: bCtx,
                            <MenuEntry>[
                              if (showActions && !showCompactActions)
                                MenuEntry(
                                  'Actions',
                                  key: const ValueKey<String>('rcon:actions-btn'),
                                  submenu: buildRconQuickActionsMenu(bCtx, _c),
                                ),
                              MenuEntry(
                                'Find',
                                key: const ValueKey<String>('rcon:console-find-btn'),
                                onTap: toggleOldSearch,
                              ),
                              MenuEntry(
                                'Complete',
                                key: const ValueKey<String>('rcon:complete'),
                                enabled: _c.connected,
                                onTap: () => applyRconCompletion(_c, _input),
                              ),
                              MenuEntry(
                                'History',
                                key: const ValueKey<String>('rcon:history'),
                                enabled: _c.connected,
                                submenu: <MenuEntry>[
                                  if (histEntries.isEmpty)
                                    const MenuEntry('No command history yet.', enabled: false)
                                  else
                                    for (final cmd in histEntries)
                                      MenuEntry(
                                        cmd,
                                        raw: true,
                                        onTap: () {
                                          _input.value = TextEditingValue(
                                            text: cmd,
                                            selection: TextSelection.collapsed(offset: cmd.length),
                                          );
                                          _inputFocus.requestFocus();
                                        },
                                      ),
                                ],
                              ),
                              MenuEntry(
                                'Undock',
                                key: const ValueKey<String>('rcon:undock'),
                                enabled: _c.row != null,
                                onTap: _openUndocked,
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                    width: moreW,
                    height: 24,
                  ),
                );
              }
              final logTop = _oldSearchOpen ? top + 26 : top;
              final logH = _oldSearchOpen ? ch - 54 : ch - 28;
              if (_oldSearchOpen) {
                final searchW = math.min(180.0, math.max(80.0, w - 236));
                final countX = searchW + 8;
                final prevX = countX + 60;
                final nextX = prevX + 56;
                final closeX = nextX + 56;
                parts.addAll(<Widget>[
                  at(
                    0,
                    top,
                    SkinField(
                      key: const ValueKey<String>('rcon:console-search'),
                      controller: _oldSearch,
                      focusNode: _oldSearchFocus,
                      placeholder: 'Search console',
                      heightPx: 22,
                      onChanged: (_) => _redraw(() => _oldSearchMatchIdx = 0),
                      onSubmitted: (_) {
                        if (matches.isNotEmpty) {
                          _redraw(() => _oldSearchMatchIdx = (_oldSearchMatchIdx + 1) % matches.length);
                        }
                      },
                    ),
                    width: searchW,
                    height: 22,
                  ),
                  text(
                    countX,
                    top + 5,
                    matches.isEmpty ? (_oldSearch.text.trim().isEmpty ? '' : '0/0') : '${safeIdx + 1}/${matches.length}',
                    k.dim,
                    size: 11,
                    width: 56,
                  ),
                  button(
                    'rcon:search-prev',
                    'Prev',
                    prevX,
                    top - 1,
                    matches.isEmpty
                        ? null
                        : () => _redraw(() {
                            _oldSearchMatchIdx = (_oldSearchMatchIdx - 1) % matches.length;
                            if (_oldSearchMatchIdx < 0) {
                              _oldSearchMatchIdx += matches.length;
                            }
                          }),
                    width: 52,
                  ),
                  button(
                    'rcon:search-next',
                    'Next',
                    nextX,
                    top - 1,
                    matches.isEmpty
                        ? null
                        : () => _redraw(() => _oldSearchMatchIdx = (_oldSearchMatchIdx + 1) % matches.length),
                    width: 52,
                  ),
                  button(
                    'rcon:search-close',
                    'Close',
                    closeX,
                    top - 1,
                    closeOldSearch,
                    width: 56,
                  ),
                ]);
              }
              parts.addAll(<Widget>[
                at(
                  0,
                  logTop,
                  _OldLog(
                    key: const ValueKey<String>('rcon:console-text'),
                    look: look,
                    ink: k,
                    lines: _c.console.lines,
                    count: _c.console.lines.length,
                    revision: _c.consoleRevision,
                    activeLineIndex: activeLine,
                    onClear: () => _redraw(_c.clearConsole),
                  ),
                  width: w,
                  height: logH,
                ),
                at(
                  0,
                  top + ch - 24,
                  SkinField(
                    key: const ValueKey<String>('rcon:input'),
                    controller: _input,
                    focusNode: _inputFocus,
                    enabled: _c.connected,
                    maxLength: 500,
                    heightPx: 22,
                    onSubmitted: (_) {
                      _send();
                      _inputFocus.requestFocus();
                    },
                  ),
                  width: w - 72,
                  height: 22,
                ),
                button('rcon:send', 'Send', w - 66, top + ch - 25, when(_c.connected, _send), width: 64),
              ]);
            case 1:
              final chatMsgs = _c.chatMessages;
              final chatLines = <String>[for (final msg in chatMsgs) msg.format()];
              final String chatHint;
              if (chatLines.isNotEmpty) {
                chatHint = '';
              } else if (!_c.connected) {
                chatHint = 'Connect to see in-game chat.';
              } else if (!_c.canLog) {
                chatHint = _c.canSay
                    ? 'Live chat feed is not available for this game. You can still send announcements below.'
                    : 'Live log not available.';
              } else if (_c.startingLog) {
                chatHint = 'Starting live log ...';
              } else if (_c.logging) {
                chatHint = _c.logDroppedPackets > 0 ? _c.logCompactStatus : 'Waiting for chat messages ...';
              } else {
                chatHint = _c.logAutoSkipHint.isNotEmpty ? _c.logAutoSkipHint : 'Log off';
              }
              parts.addAll(<Widget>[
                at(
                  0,
                  top,
                  chatHint.isEmpty
                      ? _OldLog(
                          key: const ValueKey<String>('rcon:chat-list'),
                          look: look,
                          ink: k,
                          lines: chatLines,
                          count: chatLines.length,
                          revision: _c.chatRevision,
                          parseColors: false,
                          steamIdOf: (idx) => idx >= 0 && idx < chatMsgs.length ? chatMsgs[idx].steamId : null,
                          onClear: () => _redraw(_c.clearChat),
                        )
                      : _OldLog(
                          key: const ValueKey<String>('rcon:chat-list'),
                          look: look,
                          ink: k,
                          lines: <String>[chatHint],
                          count: 1,
                          dim: true,
                          parseColors: false,
                        ),
                  width: w,
                  height: ch - 28,
                ),
                at(
                  0,
                  top + ch - 24,
                  SkinField(
                    key: const ValueKey<String>('rcon:chat-input'),
                    controller: _chatInput,
                    focusNode: _chatFocus,
                    enabled: _c.connected && _c.canSay,
                    maxLength: 240,
                    heightPx: 22,
                    onSubmitted: (_) {
                      if (_c.connected && _c.canSay) {
                        _sendChat();
                        _chatFocus.requestFocus();
                      }
                    },
                  ),
                  width: math.max(40.0, w - 156),
                  height: 22,
                ),
                button('rcon:chat-send', 'Send', w - 150, top + ch - 25, when(_c.connected && _c.canSay, _sendChat), width: 64),
                button(
                  'rcon:log',
                  _c.logging || _c.startingLog ? 'Stop log' : 'Start log',
                  w - 80,
                  top + ch - 25,
                  when(_c.connected && _c.canLog, _toggleLog),
                  width: 80,
                ),
              ]);
            case 2:
              final sel = on && _player >= 0;
              final canBanAny = _c.canBanId || _c.canBanIp;
              final canTime = _c.canBanTime;
              parts.addAll(<Widget>[
                at(
                  0,
                  top,
                  _OldTable(
                    key: const ValueKey<String>('rcon:old-table-players'),
                    look: look,
                    ink: k,
                    window: win,
                    heads: const <String>['Name', 'ID', 'Ping', 'Address'],
                    colX: <double>[0, (lw * 0.32).floorToDouble(), (lw * 0.58).floorToDouble(), (lw * 0.70).floorToDouble()],
                    rows: [for (final p in _c.players) [p.name, p.id, p.ping, p.address]],
                    selected: _player,
                    onSelect: (i) => _redraw(() {
                      _player = i;
                      _selectedPlayers = i >= 0 ? <int>{i} : <int>{};
                    }),
                    onMenu: (i, atPos) {
                      _redraw(() {
                        _player = i;
                        _selectedPlayers = <int>{i};
                      });
                      _playersContextMenu(<int>{i}, atPos);
                    },
                    hint: !_c.connected
                        ? 'Connect to list the players.'
                        : (!_c.canListPlayers
                            ? 'This game does not support this tab over RCON. Use the Console tab.'
                            : (_c.players.isEmpty ? _c.playersHint : '')),
                  ),
                  width: lw,
                  height: ch,
                ),
                button(null, 'Refresh', sx, top, when(on && _c.canListPlayers, () => unawaited(_c.loadPlayers()))),
                button('rcon:kick', 'Kick', sx, top + 32, when(sel && _c.canKick, () => unawaited(_kick()))),
                if (canBanAny && canTime) ...<Widget>[
                  text(sx, top + 70, 'minutes, 0 = permanent', k.dim, size: 11, width: 112),
                  at(sx, top + 88, SkinField(key: const ValueKey<String>('rcon:minutes'), controller: _minutes, maxLength: 7, heightPx: 22), width: 60, height: 22),
                ] else if (canBanAny)
                  text(sx, top + 88, 'Permanent', k.dim, size: 11, width: 112),
                button('rcon:ban', 'Ban', sx, top + 116, when(sel && canBanAny, () => unawaited(_banPlayer()))),
                at(
                  sx,
                  top + 148,
                  CheckLabel(
                    'Auto status',
                    key: const ValueKey<String>('rcon:auto-status'),
                    checked: _c.autoStatus,
                    onChanged: _c.canListPlayers ? _c.setAutoStatus : null,
                  ),
                ),
              ]);
            case 3:
              final filteredMaps = filteredRconMapNames(_c.allMaps, _mapsFilter.text);
              // the row in the filtered list: -1 while the filter hides the chosen map
              final chosenMap = _chosenMap;
              final selectedMapIdx = chosenMap.isEmpty ? -1 : filteredMaps.indexOf(chosenMap);
              final showCmd =
                  (_c.protocol == 'HL' || _c.protocol == 'HL2') && (_c.activeSet?.knowsStatus ?? true);
              final effectiveCmd = _mapCmdOverride.isEmpty ? _c.detectedMapChangeCommand : _mapCmdOverride;
              final isAdminModCmd = effectiveCmd == 'amx_map' || effectiveCmd == 'sm_map';
              parts.addAll(<Widget>[
                button(null, 'Update', 0, top, when(on && _c.canListMaps, () => unawaited(_c.loadMaps()))),
                button(
                  'rcon:change',
                  'Change Level',
                  0,
                  top + 32,
                  when(on && chosenMap.isNotEmpty && _c.canChangeMap, () => unawaited(_change())),
                ),
                at(
                  0,
                  top + 64,
                  SkinField(
                    key: const ValueKey<String>('rcon:maps-filter'),
                    controller: _mapsFilter,
                    placeholder: 'Filter maps (*, ?)',
                    maxLength: 80,
                    heightPx: 22,
                    onChanged: (_) => _mapsFiltered(),
                  ),
                  width: 170,
                  height: 22,
                ),
                if (showCmd)
                  at(
                    0,
                    top + 92,
                    Builder(
                      builder: (bCtx) => ComboBox(
                        effectiveCmd,
                        key: const ValueKey<String>('rcon:map-cmd'),
                        width: 120,
                        heightPx: 22,
                        onTap: on
                            ? () {
                                final box2 = bCtx.findRenderObject() as RenderBox?;
                                final atPos = box2 == null ? Offset.zero : box2.localToGlobal(Offset.zero);
                                showMenuAt(
                                  bCtx,
                                  atPos,
                                  above: true,
                                  minWidth: 130,
                                  anchorRect: box2 == null ? null : (atPos & box2.size),
                                  openerToken: bCtx,
                                  <MenuEntry>[
                                    for (final cmd in const <String>['changelevel', 'amx_map', 'sm_map'])
                                      MenuEntry(
                                        cmd,
                                        raw: true,
                                        checked: effectiveCmd == cmd,
                                        onTap: () => _redraw(() => _mapCmdOverride = cmd),
                                      ),
                                  ],
                                );
                              }
                            : null,
                      ),
                    ),
                    width: 120,
                    height: 22,
                  ),
                if (_c.hasKickChange)
                  at(
                    0,
                    top + (showCmd ? 122 : 94),
                    CheckLabel(
                      'Kick all on map change',
                      checked: !isAdminModCmd && _kickAll,
                      onChanged: isAdminModCmd ? null : (v) => _redraw(() => _kickAll = v),
                    ),
                  ),
                at(
                  180,
                  top,
                  _OldGrid(
                    look: look,
                    ink: k,
                    names: filteredMaps,
                    selected: selectedMapIdx,
                    hint: !_c.connected
                        ? 'Connect to list the maps.'
                        : (!_c.canListMaps
                            ? 'This game does not support this tab over RCON. Use the Console tab.'
                            : (_c.allMaps.isEmpty
                                ? _c.mapsHint
                                : (filteredMaps.isEmpty ? 'No maps match the filter.' : ''))),
                    onSelect: (i) => _redraw(() {
                      if (i >= 0 && i < filteredMaps.length) {
                        _selectedMapName = filteredMaps[i];
                        _map = _c.maps.indexWhere((x) => x.$2 == _selectedMapName);
                      } else {
                        _selectedMapName = '';
                        _map = -1;
                      }
                    }),
                    onOpen: (i) {
                      if (i >= 0 && i < filteredMaps.length) {
                        final name = filteredMaps[i];
                        _redraw(() {
                          _selectedMapName = name;
                          _map = _c.maps.indexWhere((x) => x.$2 == name);
                        });
                        unawaited(_change(name));
                      }
                    },
                  ),
                  width: w - 180,
                  height: ch,
                ),
              ]);
            case 4:
              final filteredBans = _filteredBans;
              // the row in the filtered list, never the place in the whole list: -1 while the filter hides the chosen ban
              final chosenBan = _chosenBan;
              final selectedBanIdx = chosenBan == null ? -1 : filteredBans.indexOf(chosenBan);
              parts.addAll(<Widget>[
                at(
                  0,
                  top,
                  _OldTable(
                    key: const ValueKey<String>('rcon:old-table-bans'),
                    look: look,
                    ink: k,
                    window: win,
                    heads: const <String>['Type', 'Ban', 'Info'],
                    colX: <double>[0, 60, (lw * 0.45).floorToDouble()],
                    rows: [for (final b in filteredBans) [b.kind, b.value, b.info]],
                    selected: selectedBanIdx,
                    onSelect: (i) => _redraw(() {
                      if (i >= 0 && i < filteredBans.length) {
                        final b = filteredBans[i];
                        _selectedBanKey = b.selectionKey;
                        _ban = _c.bans.indexOf(b);
                      }
                    }),
                    onMenu: (i, atPos) {
                      if (i < 0 || i >= filteredBans.length) {
                        return;
                      }
                      final b = filteredBans[i];
                      final ctl = _c;
                      final expectedRowKey = ctl.row?.key;
                      _redraw(() {
                        _selectedBanKey = b.selectionKey;
                        _ban = ctl.bans.indexOf(b);
                      });
                      showMenuAt(
                        context,
                        atPos,
                        <MenuEntry>[
                          MenuEntry('Copy', onTap: () => unawaited(Clipboard.setData(ClipboardData(text: b.value)))),
                          MenuEntry(
                            'Unban',
                            enabled: on,
                            onTap: () {
                              if (!_stillTarget(ctl, expectedRowKey) ||
                                  !ctl.bans.any((x) => x.selectionKey == b.selectionKey)) {
                                return;
                              }
                              unawaited(_unban(b));
                            },
                          ),
                        ],
                        minWidth: 140,
                        anchorRect: Rect.fromLTWH(atPos.dx, atPos.dy, 0, 0),
                        openerToken: (this, 'old-bans-menu', i),
                      );
                    },
                    hint: !_c.connected
                        ? 'Connect to list the bans.'
                        : (!_c.canListBans
                            ? 'This game does not support this tab over RCON. Use the Console tab.'
                            : (_c.bans.isEmpty ? _c.bansHint : (filteredBans.isEmpty ? 'No bans match the filter.' : ''))),
                  ),
                  width: lw,
                  height: ch,
                ),
                button(null, 'Refresh', sx, top, when(on && _c.canListBans, () => unawaited(_c.loadBans()))),
                if (_c.canManualUnban && !_c.canListBans)
                  button('rcon:unban-manual', 'Unban ID...', sx, top + 32, when(on, () => unawaited(showRconManualUnbanDialog(context, _c))))
                else
                  button('rcon:unban', 'Unban', sx, top + 32, when(on && chosenBan != null && _c.canListBans, () => unawaited(_unban()))),
                button('rcon:add-ban', 'Add Ban...', sx, top + 64, when(on && _c.canAddManualBan, () => showAddManualBanDialog(context, _c))),
                at(
                  sx,
                  top + 96,
                  SkinField(
                    key: const ValueKey<String>('rcon:bans-filter'),
                    controller: _bansFilter,
                    placeholder: 'Filter bans',
                    maxLength: 80,
                    heightPx: 22,
                    onChanged: (_) => _bansFiltered(),
                  ),
                  width: 104,
                  height: 22,
                ),
              ]);
            case 5:
              final hint = _c.connected && !_c.canLog
                  ? rconLogOnly
                  : (_c.log.isEmpty
                      ? (_c.connected
                          ? (_c.startingLog ? 'Starting live log ...' : 'Press Start log to see the server log here.')
                          : 'Connect and press Start log to see the server log here.')
                      : '');
              final isInternet = _c.logMode == RconLogAddressMode.internet;
              final canEditSetup = !_c.logging && !_c.startingLog;
              parts.addAll(<Widget>[
                at(
                  0,
                  top,
                  hint.isEmpty
                      ? _OldLog(
                          key: const ValueKey<String>('rcon:log-text'),
                          look: look,
                          ink: k,
                          lines: _c.log,
                          count: _c.log.length,
                          revision: _c.logRevision,
                          dim: false,
                          onClear: () => _redraw(_c.log.clear),
                        )
                      : _OldLog(key: const ValueKey<String>('rcon:log-text'), look: look, ink: k, lines: <String>[hint], count: 1, dim: true),
                  width: lw,
                  height: ch,
                ),
                at(
                  sx,
                  top,
                  SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        SizedBox(
                          width: 104,
                          height: 24,
                          child: _oldButton(
                            look,
                            'rcon:log',
                            _c.logging || _c.startingLog ? 'Stop log' : 'Start log',
                            104,
                            _c.connected && _c.canLog ? _toggleLog : null,
                          ),
                        ),
                        if (_c.canLog) ...<Widget>[
                          const SizedBox(height: 6),
                          SizedBox(
                            width: 104,
                            height: 24,
                            child: _oldButton(
                              look,
                              'rcon:log-mode-toggle',
                              isInternet ? 'Internet' : 'LAN',
                              104,
                              canEditSetup
                                  ? () => _c.setLogMode(isInternet ? RconLogAddressMode.lan : RconLogAddressMode.internet)
                                  : null,
                            ),
                          ),
                          const SizedBox(height: 6),
                          CheckLabel(
                            'UPnP',
                            key: const ValueKey<String>('rcon:log-upnp'),
                            checked: _c.upnpEnabled,
                            onChanged: canEditSetup && isInternet ? _c.setUpnpEnabled : null,
                          ),
                          const SizedBox(height: 4),
                          CheckLabel(
                            'Start on connect',
                            key: const ValueKey<String>('rcon:log-start-on-connect'),
                            checked: _c.startLogOnConnect,
                            onChanged: _c.setStartLogOnConnect,
                          ),
                          const SizedBox(height: 4),
                          CheckLabel(
                            'Save log to disk',
                            key: const ValueKey<String>('rcon:log-archive'),
                            checked: _c.archiveLogs,
                            onChanged: _c.setArchiveLogs,
                          ),
                          const SizedBox(height: 4),
                          CheckLabel(
                            'Re-log',
                            key: const ValueKey<String>('rcon:log-relog'),
                            checked: _c.relogOnMapChange,
                            onChanged: _c.setRelogOnMapChange,
                          ),
                          const SizedBox(height: 6),
                          SizedBox(
                            width: 104,
                            height: 22,
                            child: SkinField(
                              key: const ValueKey<String>('rcon:log-port'),
                              controller: _logBindPort,
                              placeholder: 'Port (auto)',
                              maxLength: 5,
                              heightPx: 22,
                              enabled: canEditSetup,
                              onChanged: (v) {
                                final trimmed = v.trim();
                                if (trimmed.isEmpty || trimmed == '0') {
                                  _c.setLogBindPort(0);
                                } else {
                                  final p = rconPortOf(trimmed);
                                  if (p != null) {
                                    _c.setLogBindPort(p);
                                  }
                                }
                              },
                            ),
                          ),
                          const SizedBox(height: 4),
                          SizedBox(
                            width: 104,
                            height: 22,
                            child: SkinField(
                              key: const ValueKey<String>('rcon:log-addr'),
                              controller: _logAddr,
                              placeholder: 'IP Address',
                              maxLength: 21,
                              heightPx: 22,
                              enabled: canEditSetup,
                              onChanged: _c.setLogAddress,
                            ),
                          ),
                          if (_c.logPortInUseError != null) ...<Widget>[
                            const SizedBox(height: 6),
                            SizedBox(
                              width: 104,
                              height: 24,
                              child: _oldButton(
                                look,
                                'rcon:log-use-auto-port',
                                'Use auto port',
                                104,
                                () => unawaited(_c.useAutoLogPort()),
                              ),
                            ),
                          ],
                          const SizedBox(height: 6),
                          SizedBox(
                            width: 104,
                            height: 24,
                            child: _oldButton(
                              look,
                              'rcon:log-open-folder',
                              'Open logs folder',
                              104,
                              _c.logsFolderExists ? _c.openLogsFolder : null,
                            ),
                          ),
                          if (_c.logging) ...<Widget>[
                            const SizedBox(height: 6),
                            OldText(
                              '${_c.loggingHttp ? 'Listening HTTP on' : 'Listening on'} ${_c.logWhere}',
                              look: look,
                              color: k.dim,
                              size: 11,
                              width: 104,
                            ),
                          ],
                        ] else if (_c.logging) ...<Widget>[
                          const SizedBox(height: 6),
                          OldText(
                            '${_c.loggingHttp ? 'Listening HTTP on' : 'Listening on'} ${_c.logWhere}',
                            look: look,
                            color: k.dim,
                            size: 11,
                            width: 104,
                          ),
                        ],
                      ],
                    ),
                  ),
                  width: 108,
                  height: ch,
                ),
              ]);
            default:
              final g = _c.match;
              final ps = g == null ? const <MatchPlayer>[] : (List<MatchPlayer>.of(g.players)..sort((a, b) => b.kills != a.kills ? b.kills.compareTo(a.kills) : a.deaths.compareTo(b.deaths)));
              final showDamage = ps.any((p) => p.damage > 0 || p.hits > 0);
              final fixedW = showDamage ? 388.0 : 300.0;
              final nw = math.max(60.0, lw - fixedW);
              parts.addAll(<Widget>[
                text(0, top, g == null ? _c.statsState : MatchesFormat.summary(g, _c.matchSeconds, _c.logging), g == null ? k.dim : k.base, width: lw),
                at(
                  0,
                  top + 20,
                  _OldTable(
                    key: const ValueKey<String>('rcon:old-table-stats'),
                    look: look,
                    ink: k,
                    window: win,
                    heads: <String>['Name', 'Team', 'Kills', 'Deaths', 'K/D', 'HS', if (showDamage) 'Dmg', if (showDamage) 'Hits', 'Time'],
                    colX: showDamage
                        ? <double>[0, nw, nw + 70, nw + 116, nw + 168, nw + 214, nw + 254, nw + 300, nw + 342]
                        : <double>[0, nw, nw + 70, nw + 116, nw + 168, nw + 214, nw + 254],
                    rows: [
                      for (final p in ps)
                        [
                          p.bot ? '${p.name} (bot)' : p.name,
                          MatchesFormat.team(p.team),
                          '${p.kills}',
                          '${p.deaths}',
                          MatchesFormat.ratio(p),
                          '${p.headshots}',
                          if (showDamage) '${p.damage}',
                          if (showDamage) '${p.hits}',
                          MatchesFormat.duration(_c.secondsOf(p)),
                        ],
                    ],
                    selected: -1,
                    onSelect: (_) {},
                    hint: g != null && ps.isEmpty ? 'No players yet.' : '',
                  ),
                  width: lw,
                  height: ch - 20,
                ),
                _logButton(look, sx, top),
                button('rcon:csv', 'Export CSV', sx, top + 32, when(g != null, () => _c.exportCsv())),
                if (g != null) text(sx, top + 64, counted(g.players.length, 'player'), k.dim, size: 11, width: 112),
              ]);
          }
          Widget band = SizedBox(height: h, child: Stack(clipBehavior: Clip.none, children: parts));
          if (_oldSearchOpen && tab == 0) {
            band = CallbackShortcuts(
              bindings: <ShortcutActivator, VoidCallback>{
                const SingleActivator(LogicalKeyboardKey.escape): closeOldSearch,
              },
              child: band,
            );
          }
          return band;
        },
      ),
    );
  }

  /// Start log and Stop log (old `_logToggle`, on the Log and the Stats tab).
  Widget _logButton(String look, double x, double y) => Positioned(
    left: x,
    top: y,
    width: 104,
    height: 24,
    child: _oldButton(
      look,
      'rcon:log',
      _c.logging || _c.startingLog ? 'Stop log' : 'Start log',
      104,
      _c.connected && _c.canLog ? _toggleLog : null,
    ),
  );
}

/// A button of the old panel in its fixed width (old `SteamButton` Width).
Widget _oldButton(String look, String? key, String label, double width, VoidCallback? onTap) =>
    PxButton(label, key: key == null ? null : ValueKey<String>(key), width: width, onTap: onTap);

/// The tab strip of the old panel (`RTabs`): tabs 78 wide, the chosen one 2 px higher in the window colour, its text
/// gold, a light line under the others.
class _OldTabs extends StatelessWidget {
  const _OldTabs({required this.look, required this.ink, required this.window, required this.active, required this.onTap});

  final String look;
  final OldInk ink;
  final Color window;
  final int active;
  final ValueChanged<int> onTap;

  static const double _w = 78;

  /// Classic 2003 pixel layout keeps Players at slot 1 (x = 78) and places Chat at slot 6.
  static const List<int> _order = <int>[0, 2, 3, 4, 5, 6, 1];
  static double get totalWidth => _w * _order.length;

  @override
  Widget build(BuildContext context) => Stack(
    children: <Widget>[
      Positioned.fill(
        child: PxCanvas(
          sig: (look, active, window, ink, Lang.changes.value),
          paint: (c, size) {
            final bot = size.height - 1;
            oldFill(c, ink.light, 0, bot, size.width, 1);
            for (var pos = 0; pos < _order.length; pos++) {
              final i = _order[pos];
              final x = pos * _w, top = i == active ? 0.0 : 2.0;
              final a = i == active;
              if (a) {
                oldFill(c, window, x + 1, top + 1, _w - 2, bot - top);
              }
              oldFill(c, ink.light, x, top, _w - 1, 1);
              oldFill(c, ink.light, x, top, 1, bot - top);
              oldFill(c, ink.dark, x + _w - 1, top + 1, 1, bot - top - 1);
              if (a) {
                oldFill(c, window, x + 1, bot, _w - 2, 1);
              }
              PxPaint.text(
                c,
                look,
                PxPaint.fit(look, Lang.tr(rconTabs[i]), _w - 12),
                a ? ink.gold : ink.white,
                x + 6,
                a ? 17 : 18,
                raw: true,
              );
            }
          },
        ),
      ),
      for (var pos = 0; pos < _order.length; pos++)
        Positioned(
          left: pos * _w,
          top: 0,
          width: _w,
          bottom: 0,
          child: KeyTap(
            onTap: () => onTap(_order[pos]),
            child: GestureDetector(
              key: ValueKey<String>('rcon-tab:${rconTabs[_order[pos]]}'),
              behavior: HitTestBehavior.opaque,
              onTap: () => onTap(_order[pos]),
            ),
          ),
        ),
    ],
  );
}

/// Sunken box of the look under a canvas of [paint] (list colour, the look's well).
void _oldBox(Canvas c, Size size, OldInk k) => paintOldWell(c, Offset.zero & size, k);

/// A raised thumb of the old lists: window colour with a light top and left, a dark bottom and right edge.
void _oldThumb(Canvas c, Rect r, OldInk k, Color window) {
  oldFill(c, window, r.left, r.top, r.width, r.height);
  paintBevelRect(c, r, raised: true, light: k.light, dark: k.dark);
}

/// The console and the live log (`RLog`): size 11 lines 14 px apart from 3 px in, wrapped, Quake red in colour; follows
/// new lines until scrolled up; the wheel scrolls three lines. All 3000 buffered lines remain scrollable.
class _OldLog extends StatefulWidget {
  const _OldLog({
    super.key,
    required this.look,
    required this.ink,
    required this.lines,
    required this.count,
    this.revision = 0,
    this.activeLineIndex = -1,
    this.dim = false,
    this.parseColors = true,
    this.steamIdOf,
    this.onClear,
  });

  final String look;
  final OldInk ink;
  final List<String> lines;
  final int count;
  final int revision;
  final int activeLineIndex;

  /// A hint in the dim colour.
  final bool dim;

  /// Whether Quake `^1` color tags are parsed (false for chat lines to stop color injection).
  final bool parseColors;

  /// Optional SteamID lookup per source line index (used by Chat tab's Copy SteamID context menu).
  final String? Function(int lineIndex)? steamIdOf;
  final VoidCallback? onClear;

  @override
  State<_OldLog> createState() => _OldLogState();
}

class _OldLogState extends State<_OldLog> {
  int _top = 0;
  bool _follow = true;
  int _lastActiveLine = -1;
  // the bar's drag (old RLog): where the grab started and the top line then; -1 no drag
  double _grabY = -1;
  int _grabTop = 0;
  // wrapped pieces per line text for the width and look they were made at
  final Map<String, List<String>> _wrapped = <String, List<String>>{};
  double _wrapW = -1;
  String _wrapLook = '';

  @override
  Widget build(BuildContext context) {
    final look = widget.look;
    final k = widget.ink;
    final sel = S3.of(context).selection;
    final red = RehlswTheme.of(context).q3red;
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth, h = box.maxHeight;
        final wrapW = math.max(40.0, w - 22);
        final n = math.min(widget.count, widget.lines.length);
        final pieces = <String>[];
        final sourceLines = <String>[];
        final sourceIdx = <int>[];
        if (_wrapW != wrapW || _wrapLook != look || _wrapped.length > 4000) {
          _wrapped.clear();
          _wrapW = wrapW;
          _wrapLook = look;
        }
        var activePiece = -1;
        for (var i = 0; i < n; i++) {
          final line = widget.lines[i];
          final wrapped = _wrapped[line] ??= wrapOldConsoleLine(look, line, wrapW, parseColors: widget.parseColors);
          if (i == widget.activeLineIndex && activePiece < 0) {
            activePiece = pieces.length;
          }
          pieces.addAll(wrapped);
          for (var j = 0; j < wrapped.length; j++) {
            sourceLines.add(line);
            sourceIdx.add(i);
          }
        }
        final vis = math.max(1, ((h - 6) / 14).floor());
        final most = math.max(0, pieces.length - vis);
        if (widget.activeLineIndex != _lastActiveLine) {
          _lastActiveLine = widget.activeLineIndex;
          if (activePiece >= 0) {
            _follow = false;
            _top = activePiece.clamp(0, most);
          }
        }
        if (_follow) {
          _top = most;
        }
        _top = _top.clamp(0, most);
        final over = pieces.length > vis;
        final track = math.max(0.0, h - 6), th = math.min(track, math.max(12.0, track * vis / math.max(1, pieces.length)));
        double thumbTop() => 3 + (track - th) * _top / math.max(1, most);
        void to(int top) => setState(() {
          _top = top.clamp(0, most);
          _follow = _top >= most;
        });
        return Listener(
          onPointerPanZoomStart: (_) => trackpadReset(this),
          onPointerPanZoomEnd: (_) => trackpadReset(this),
          onPointerPanZoomUpdate: (e) {
            if (e.panDelta.dy != 0) {
              final step = trackpadRows(this, -e.panDelta.dy, 16);
              if (step != 0) {
                to(_top + step);
              }
            }
          },
          onPointerSignal: (e) {
            if (e is PointerScrollEvent) {
              to(_top + (e.scrollDelta.dy > 0 ? 3 : -3));
            }
          },
          // the bar: drag the thumb, a click above or below it moves one page
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onSecondaryTapUp: widget.onClear == null
                ? null
                : (d) {
                    final row = _top + ((d.localPosition.dy - 3) / 14).floor();
                    final clicked = row >= 0 && row < sourceLines.length ? sourceLines[row] : null;
                    final clickedIdx = row >= 0 && row < sourceIdx.length ? sourceIdx[row] : -1;
                    final sid = clickedIdx >= 0 ? (widget.steamIdOf?.call(clickedIdx) ?? '') : '';
                    showMenuAt(context, d.globalPosition, <MenuEntry>[
                      if (clicked != null)
                        MenuEntry(
                          'Copy line',
                          onTap: () => unawaited(
                            Clipboard.setData(
                              ClipboardData(text: widget.parseColors ? Q3Text.plain(clicked) : clicked),
                            ),
                          ),
                        ),
                      if (sid.isNotEmpty)
                        MenuEntry(
                          'Copy SteamID',
                          onTap: () => unawaited(Clipboard.setData(ClipboardData(text: sid))),
                        ),
                      MenuEntry(
                        'Copy all',
                        enabled: n > 0,
                        onTap: () => unawaited(
                          Clipboard.setData(
                            ClipboardData(
                              text: (widget.parseColors ? widget.lines.take(n).map(Q3Text.strip) : widget.lines.take(n))
                                  .join(String.fromCharCode(10)),
                            ),
                          ),
                        ),
                      ),
                      MenuEntry('Clear', enabled: n > 0, onTap: widget.onClear),
                    ]);
                  },
            onTapDown: (d) {
              final p = d.localPosition;
              if (!over || p.dx < w - 13) {
                return;
              }
              final ty = thumbTop();
              final page = math.max(1, vis - 1);
              if (p.dy < ty) {
                to(_top - page);
              } else if (p.dy >= ty + th) {
                to(_top + page);
              }
            },
            onVerticalDragStart: (d) {
              final p = d.localPosition, ty = thumbTop();
              _grabY = over && p.dx >= w - 13 && p.dy >= ty && p.dy < ty + th ? p.dy : -1;
              _grabTop = _top;
            },
            onVerticalDragUpdate: (d) {
              if (_grabY >= 0) {
                to(_grabTop + ((d.localPosition.dy - _grabY) * most / math.max(1, track - th)).round());
              }
            },
            onVerticalDragEnd: (_) => _grabY = -1,
            child: PxCanvas(
              sig: (
                w,
                h,
                look,
                k,
                sel,
                red,
                widget.dim,
                widget.parseColors,
                widget.activeLineIndex,
                _top,
                vis,
                pieces.length,
                over,
                th,
                Lang.changes.value,
                Object.hashAll(<Object?>[
                  for (var i = _top; i < pieces.length && i < _top + vis + 1; i++) (pieces[i], sourceIdx[i]),
                ]),
              ),
              size: Size(w, h),
              paint: (c, size) {
                _oldBox(c, size, k);
                c
                  ..save()
                  ..clipRect(Rect.fromLTWH(2, 2, w - 4, h - 4));
                for (var i = _top; i < pieces.length && i < _top + vis + 1; i++) {
                  final rowTop = 3 + (i - _top) * 14.0;
                  final y = rowTop + 11;
                  final isActive = widget.activeLineIndex >= 0 && sourceIdx[i] == widget.activeLineIndex;
                  if (isActive) {
                    oldFill(c, sel, 2, rowTop, w - 4, 14);
                  }
                  if (!widget.parseColors) {
                    final col = isActive ? k.white : (widget.dim ? k.dim : k.base);
                    PxPaint.text(c, look, pieces[i], col, 7.0, y, size: 11, raw: true);
                  } else {
                    var px = 7.0;
                    for (final (s, code) in nameRuns(pieces[i])) {
                      final col = isActive ? k.white : (widget.dim ? k.dim : (code == '1' ? red : k.base));
                      PxPaint.text(c, look, s, col, px, y, size: 11, raw: true);
                      px += PxPaint.width(look, s, size: 11, raw: true);
                    }
                  }
                }
                c.restore();
                if (over) {
                  _oldThumb(c, Rect.fromLTWH(w - 11, thumbTop().floorToDouble(), 8, th.floorToDouble()), k, k.window);
                }
              },
            ),
          ),
        );
      },
    );
  }
}

/// One line cut into pieces of at most [width] at the spaces; a word longer than the width is cut. A cut is found by
/// doubling and halving the prefix (a prefix never measures less than a shorter one), so a line of 60000 characters
/// without a blank costs a few measures per piece.
@visibleForTesting
List<String> wrapOldConsoleLine(String look, String line, double width, {bool parseColors = true}) {
  bool fits(String s) => PxPaint.width(look, parseColors ? Q3Text.strip(s) : s, size: 11, raw: true) <= width;
  final out = <String>[];
  var cur = '';
  for (final word in line.replaceAll('\t', ' ').split(' ')) {
    final next = cur.isEmpty ? word : '$cur $word';
    if (fits(next)) {
      cur = next;
      continue;
    }
    if (cur.isNotEmpty) {
      out.add(cur);
    }
    cur = word;
    while (cur.length > 1) {
      // the longest prefix of 1 to length - 1 characters that fits, else 1
      var lo = 1, hi = cur.length - 1;
      while (lo * 2 <= hi && fits(cur.substring(0, lo * 2))) {
        lo *= 2;
      }
      hi = math.min(hi, lo * 2 - 1);
      while (lo < hi) {
        final mid = (lo + hi + 1) >> 1;
        if (fits(cur.substring(0, mid))) {
          lo = mid;
        } else {
          hi = mid - 1;
        }
      }
      if (lo == cur.length - 1 && fits(cur)) {
        break;
      }
      out.add(cur.substring(0, lo));
      cur = cur.substring(lo);
    }
  }
  out.add(cur);
  return out;
}

/// A table of the old panel (`RList`): the title row of 18 px in the window colour, rows of 17 px, one selected row,
/// the hint at 8, 38, a raised thumb while the rows overflow; the wheel scrolls three rows.
class _OldTable extends StatefulWidget {
  const _OldTable({
    super.key,
    required this.look,
    required this.ink,
    required this.window,
    required this.heads,
    required this.colX,
    required this.rows,
    required this.selected,
    required this.onSelect,
    this.onMenu,
    required this.hint,
  });

  final String look;
  final OldInk ink;
  final Color window;
  final List<String> heads;
  final List<double> colX;
  final List<List<String>> rows;
  final int selected;
  final ValueChanged<int> onSelect;
  final void Function(int index, Offset globalPosition)? onMenu;
  final String hint;

  @override
  State<_OldTable> createState() => _OldTableState();
}

class _OldTableState extends State<_OldTable> {
  int _top = 0;
  int _vis = 1;
  double _grabY = -1;
  int _grabTop = 0;
  // R25: the sorted column (-1 none) and its way, as the reHLSW table; the rows keep their indexes
  int _col = -1;
  bool _desc = false;
  List<int> get _order => rconOrder(widget.rows, _col, _desc);
  late final FocusNode _focus = FocusNode(debugLabel: 'rcon table', onKeyEvent: (n, e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent || widget.rows.isEmpty) {
      return KeyEventResult.ignored;
    }
    final d = e.logicalKey == LogicalKeyboardKey.arrowDown ? 1 : (e.logicalKey == LogicalKeyboardKey.arrowUp ? -1 : 0);
    if (d == 0) {
      return KeyEventResult.ignored;
    }
    // the keys walk the shown order
    final order = _order;
    final at = order.indexOf(widget.selected);
    final k = (at < 0 ? 0 : at + d).clamp(0, order.length - 1);
    // the chosen row stays in view
    setState(() => _top = k < _top ? k : (k >= _top + _vis ? k - _vis + 1 : _top));
    widget.onSelect(order[k]);
    return KeyEventResult.handled;
  });

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final look = widget.look;
    final k = widget.ink;
    final sel = S3.of(context).selection;
    final red = RehlswTheme.of(context).q3red;
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth, h = box.maxHeight;
        final rows = widget.rows;
        final vis = math.max(1, ((h - 22) / 17).floor());
        _vis = vis;
        final most = math.max(0, rows.length - vis);
        _top = _top.clamp(0, most);
        final over = rows.length > vis;
        final track = math.max(0.0, h - 22), th = math.min(track, math.max(12.0, track * vis / math.max(1, rows.length)));
        double thumbTop() => 20 + (track - th) * _top / math.max(1, most);
        void to(int top) => setState(() => _top = top.clamp(0, most));
        bool onBar(Offset p) => over && p.dx >= w - 12 && p.dy > 19;
        double cx(int c) => 8 + widget.colX[c];
        double right(int c) => c + 1 < widget.colX.length ? cx(c + 1) - 6 : w - 12;
        final order = _order;
        return Focus(
          focusNode: _focus,
          child: Listener(
            onPointerPanZoomStart: (_) => trackpadReset(this),
            onPointerPanZoomEnd: (_) => trackpadReset(this),
            onPointerPanZoomUpdate: (e) {
              if (e.panDelta.dy != 0) {
                final step = trackpadRows(this, -e.panDelta.dy, 16);
                if (step != 0) {
                  setState(() => _top = (_top + step).clamp(0, most));
                }
              }
            },
            onPointerSignal: (e) {
              if (e is PointerScrollEvent) {
                setState(() => _top = (_top + (e.scrollDelta.dy > 0 ? 3 : -3)).clamp(0, most));
              }
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onSecondaryTapUp: widget.onMenu == null
                  ? null
                  : (d) {
                      final p = d.localPosition;
                      final i = ((p.dy - 20) / 17).floor() + _top;
                      if (p.dy > 20 && i >= 0 && i < rows.length) {
                        widget.onMenu!(order[i], d.globalPosition);
                      }
                    },
              onTapDown: (d) {
                _focus.requestFocus();
                final p = d.localPosition;
                // the bar: a click above or below the thumb moves one page (old RList)
                if (onBar(p)) {
                  final ty = thumbTop();
                  final page = math.max(1, vis - 1);
                  if (p.dy < ty) {
                    to(_top - page);
                  } else if (p.dy >= ty + th) {
                    to(_top + page);
                  }
                  return;
                }
                // a title sorts by its column, again the other way (R25; old RList.ColAt)
                if (p.dy <= 19) {
                  var col = -1;
                  for (var i = 0; i < widget.colX.length && i < widget.heads.length; i++) {
                    if (p.dx >= widget.colX[i] + 2) {
                      col = i;
                    }
                  }
                  if (col >= 0) {
                    setState(() {
                      _desc = _col == col && !_desc;
                      _col = col;
                    });
                  }
                  return;
                }
                final i = ((p.dy - 20) / 17).floor() + _top;
                if (p.dy > 20 && i >= 0 && i < rows.length) {
                  widget.onSelect(order[i]);
                }
              },
              onVerticalDragStart: (d) {
                final p = d.localPosition, ty = thumbTop();
                _grabY = onBar(p) && p.dy >= ty && p.dy < ty + th ? p.dy : -1;
                _grabTop = _top;
              },
              onVerticalDragUpdate: (d) {
                if (_grabY >= 0) {
                  to(_grabTop + ((d.localPosition.dy - _grabY) * most / math.max(1, track - th)).round());
                }
              },
              onVerticalDragEnd: (_) => _grabY = -1,
              child: PxCanvas(
                sig: (
                  w,
                  h,
                  look,
                  k,
                  widget.window,
                  sel,
                  red,
                  Object.hashAll(widget.heads),
                  Object.hashAll(widget.colX),
                  widget.hint,
                  widget.selected,
                  _top,
                  _col,
                  _desc,
                  rows.length,
                  over,
                  th,
                  Lang.changes.value,
                  Object.hashAll(<Object?>[
                    for (var n = _top; n < rows.length && n < _top + vis + 1; n++) (order[n], Object.hashAll(rows[order[n]])),
                  ]),
                ),
                size: Size(w, h),
                paint: (c, size) {
                  _oldBox(c, size, k);
                  oldFill(c, widget.window, 1, 1, w - 2, 18);
                  oldFill(c, k.light, 1, 1, w - 2, 1);
                  oldFill(c, k.dark, 1, 18, w - 2, 1);
                  for (var i = 0; i < widget.heads.length; i++) {
                    c
                      ..save()
                      ..clipRect(Rect.fromLTWH(cx(i), 1, math.max(1, right(i) - cx(i)), 18));
                    PxPaint.text(c, look, widget.heads[i], k.white, cx(i), 15, size: 11);
                    c.restore();
                    // the old small triangle after the sorted title: up ascending
                    if (i == _col) {
                      final ax = cx(i) + PxPaint.width(look, widget.heads[i], size: 11) + 4;
                      for (var t = 0; t < 4; t++) {
                        oldFill(c, k.white, ax + (_desc ? t : 3 - t), 7.0 + t, _desc ? 7.0 - 2 * t : 1.0 + 2 * t, 1);
                      }
                    }
                  }
                  if (rows.isEmpty && widget.hint.isNotEmpty) {
                    PxPaint.text(c, look, PxPaint.fit(look, widget.hint, w - 16, size: 11), k.dim, 8, 38, size: 11, raw: true);
                  }
                  c
                    ..save()
                    ..clipRect(Rect.fromLTWH(1, 19, w - 2, h - 20));
                  for (var n = _top; n < rows.length && n < _top + vis + 1; n++) {
                    final i = order[n];
                    final y = 19.0 + 17 * (n - _top);
                    final on = i == widget.selected;
                    if (on) {
                      oldFill(c, sel, 1, y, w - 2, 17);
                    }
                    for (var col = 0; col < rows[i].length && col < widget.colX.length; col++) {
                      c
                        ..save()
                        ..clipRect(Rect.fromLTWH(cx(col), y, math.max(1, right(col) - cx(col)), 17));
                      var px = cx(col);
                      for (final (s, code) in nameRuns(rows[i][col])) {
                        PxPaint.text(c, look, s, on ? k.white : (code == '1' ? red : k.base), px, y + 13, size: 11, raw: true);
                        px += PxPaint.width(look, s, size: 11, raw: true);
                      }
                      c.restore();
                    }
                  }
                  c.restore();
                  if (over) {
                    _oldThumb(c, Rect.fromLTWH(w - 10, thumbTop().floorToDouble(), 8, th.floorToDouble()), k, widget.window);
                  }
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The maps of the old panel (`RGrid`): names in columns of 17 px rows, top to bottom then right, a column as wide as
/// the longest name and 28; a click chooses, a second click on the chosen map changes the level; the wheel scrolls.
class _OldGrid extends StatefulWidget {
  const _OldGrid({required this.look, required this.ink, required this.names, required this.selected, required this.hint, required this.onSelect, required this.onOpen});

  final String look;
  final OldInk ink;
  final List<String> names;
  final int selected;
  final String hint;
  final ValueChanged<int> onSelect;
  final ValueChanged<int> onOpen;

  @override
  State<_OldGrid> createState() => _OldGridState();
}

class _OldGridState extends State<_OldGrid> {
  double _scroll = 0;
  Duration? _last;
  int _lastI = -1;
  int _rows = 1;
  // the map last brought into view; the bar's drag (old RGrid): its start x and scroll then, -1 no drag
  int _inView = -1;
  double _grabX = -1;
  double _grabScroll = 0;
  late final FocusNode _focus = FocusNode(debugLabel: 'rcon maps', onKeyEvent: (n, e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent || widget.names.isEmpty) {
      return KeyEventResult.ignored;
    }
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.enter && widget.selected >= 0) {
      widget.onOpen(widget.selected);
      return KeyEventResult.handled;
    }
    final d = switch (k) {
      LogicalKeyboardKey.arrowDown => 1,
      LogicalKeyboardKey.arrowUp => -1,
      LogicalKeyboardKey.arrowRight => _rows,
      LogicalKeyboardKey.arrowLeft => -_rows,
      _ => 0,
    };
    if (d == 0) {
      return KeyEventResult.ignored;
    }
    widget.onSelect((widget.selected < 0 ? 0 : widget.selected + d).clamp(0, widget.names.length - 1));
    return KeyEventResult.handled;
  });

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final look = widget.look;
    final k = widget.ink;
    final sel = S3.of(context).selection;
    final names = widget.names;
    // bounded: the widest of at most 2000 names
    var cw = 100.0;
    if (names.isNotEmpty) {
      cw = 0;
      for (final n in names.take(2000)) {
        cw = math.max(cw, PxPaint.width(look, n, size: 11, raw: true));
      }
      cw += 28;
    }
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth, h = box.maxHeight;
        final rows = math.max(1, ((h - 4 - 12) / 17).floor());
        _rows = rows;
        final cols = (names.length + rows - 1) ~/ rows;
        final most = math.max(0.0, cols * cw - (w - 4));
        // a newly chosen map comes into view; the wheel and the bar may then scroll away from it
        if (widget.selected >= 0 && widget.selected != _inView) {
          _inView = widget.selected;
          final x = (widget.selected ~/ rows) * cw;
          if (x < _scroll) {
            _scroll = x;
          } else if (x + cw > _scroll + w - 4) {
            _scroll = x + cw - (w - 4);
          }
        }
        _scroll = _scroll.clamp(0.0, most);
        return Focus(
          focusNode: _focus,
          child: Listener(
            onPointerPanZoomUpdate: (e) {
              final d = e.panDelta.dx != 0 ? -e.panDelta.dx : -e.panDelta.dy;
              if (d != 0) {
                setState(() => _scroll = (_scroll + d).clamp(0.0, most));
              }
            },
            onPointerSignal: (e) {
              if (e is PointerScrollEvent) {
                final delta = e.scrollDelta.dx != 0 ? e.scrollDelta.dx : e.scrollDelta.dy;
                if (delta != 0) {
                  setState(() => _scroll = (_scroll + (delta > 0 ? cw / 2 : -cw / 2)).clamp(0.0, most));
                }
              }
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              // the bar at the bottom: a press there drags it (old RGrid)
              onHorizontalDragStart: (d) {
                _grabX = most > 0 && d.localPosition.dy >= h - 14 ? d.localPosition.dx : -1;
                _grabScroll = _scroll;
              },
              onHorizontalDragUpdate: (d) {
                if (_grabX >= 0) {
                  final track = math.max(1.0, w - 4), th = math.max(20.0, track * track / (cols * cw));
                  setState(() => _scroll = (_grabScroll + (d.localPosition.dx - _grabX) * most / math.max(1, track - th)).clamp(0.0, most));
                }
              },
              onHorizontalDragEnd: (_) => _grabX = -1,
              onTapDown: (d) {
                _focus.requestFocus();
                final p = d.localPosition;
                if (most > 0 && p.dy >= h - 14) {
                  final track = math.max(1.0, w - 4), th = math.max(20.0, track * track / (cols * cw));
                  final tx = 2 + (track - th) * _scroll / most;
                  final page = math.max(cw, w - 4 - cw);
                  if (p.dx < tx) {
                    setState(() => _scroll = (_scroll - page).clamp(0.0, most));
                  } else if (p.dx >= tx + th) {
                    setState(() => _scroll = (_scroll + page).clamp(0.0, most));
                  }
                  return;
                }
                final col = ((p.dx - 2 + _scroll) / cw).floor(), row = ((p.dy - 2) / 17).floor(), i = col * rows + row;
                if (row < 0 || row >= rows || i < 0 || i >= names.length) {
                  return;
                }
                final now = monoNow();
                final again = i == _lastI && _last != null && now - _last! < const Duration(milliseconds: 500);
                _last = now;
                _lastI = i;
                if (again) {
                  widget.onOpen(i);
                } else {
                  widget.onSelect(i);
                }
              },
              child: PxCanvas(
                sig: (
                  w,
                  h,
                  look,
                  k,
                  sel,
                  widget.hint,
                  widget.selected,
                  _scroll,
                  cw,
                  rows,
                  cols,
                  most,
                  names.length,
                  Lang.changes.value,
                  Object.hashAll(<Object?>[
                    for (var i = math.max(0, (_scroll / cw).floor()) * rows; i < names.length && 2 + (i ~/ rows) * cw - _scroll <= w; i++) names[i],
                  ]),
                ),
                size: Size(w, h),
                paint: (c, size) {
                  _oldBox(c, size, k);
                  if (names.isEmpty && widget.hint.isNotEmpty) {
                    PxPaint.text(c, look, PxPaint.fit(look, widget.hint, w - 16, size: 11), k.dim, 8, 17, size: 11, raw: true);
                  }
                  c
                    ..save()
                    ..clipRect(Rect.fromLTWH(2, 2, w - 4, h - 4));
                  final first = math.max(0, (_scroll / cw).floor()) * rows;
                  for (var i = first; i < names.length; i++) {
                    final col = i ~/ rows, row = i % rows;
                    final x = 2 + col * cw - _scroll;
                    if (x > w) {
                      break;
                    }
                    final y = 2 + row * 17.0;
                    final on = i == widget.selected;
                    if (on) {
                      oldFill(c, sel, x, y, cw - 4, 17);
                    }
                    PxPaint.text(c, look, names[i], on ? k.white : k.base, x + 4, y + 13, size: 11, raw: true);
                  }
                  c.restore();
                  if (most > 0) {
                    final track = w - 4, th = math.max(20.0, track * track / (cols * cw));
                    final tx = 2 + (track - th) * _scroll / most;
                    _oldThumb(c, Rect.fromLTWH(tx.floorToDouble(), h - 13, th.floorToDouble(), 11), k, k.window);
                  }
                },
              ),
            ),
          ),
        );
      },
    );
  }
}
