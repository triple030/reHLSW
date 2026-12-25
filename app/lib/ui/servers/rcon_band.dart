import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import '../../core/lang.dart' show Lang;
import '../../core/mono.dart';
import '../../core/rcon.dart';
import '../../theme/theme.dart';
import '../classic/old_parts.dart';
import '../classic/px2003.dart' show PxButton, PxCanvas, S3, paintBevelRect;
import '../classic/px_paint.dart' show PxPaint;
import '../widgets/controls.dart';
import '../widgets/field.dart';
import '../widgets/menus.dart';
import '../widgets/scroll_lane.dart';
import 'bands.dart';
import 'join_dialogs.dart';
import 'rcon_band_header.dart';
import 'rcon_bans_tab.dart';
import 'rcon_chat_tab.dart';
import 'rcon_console_tab.dart';
import 'rcon_log_stats_tab.dart';
import 'rcon_maps_tab.dart';
import 'rcon_players_tab.dart';
import 'rcon_table.dart';
import 'rcon_undocked_window.dart';
import 'server_list.dart';

export 'rcon_console_tab.dart' show RconText;
export 'rcon_table.dart' show RconTable, rconOrder, rconSortKey;

part 'rcon_band_old.dart';

/// The tabs of the band (R17 + Chat tab).
const List<String> rconTabs = <String>['Console', 'Chat', 'Players', 'Maps', 'Bans', 'Log', 'Stats'];

/// Shared hook filled by [DetailsBand] so `Kick & Connect` can join the selected server without altering `ServersWindow`.
void Function(dynamic row)? rconJoinRowHook;

/// Rcon band (design window-03-rcon, 12-rcon R17 to R34): header with server, password, Remember, status, Connect;
/// tabs; the tab's box grows with the band (header and tabs stay on top), its input or button row stays at the bottom.
class RconBand extends StatefulWidget {
  const RconBand({
    super.key,
    required this.controller,
    required this.height,
    required this.onResize,
    this.onResizeEnd,
    this.onCollapse,
    this.onConnectServer,
  });

  /// The header toggle: closes the band.
  final VoidCallback? onCollapse;

  /// Optional join callback for `Kick & Connect` (falls back to [rconJoinRowHook] when present).
  final VoidCallback? onConnectServer;

  final RconController controller;
  final double height;
  final ValueChanged<double> onResize;
  final VoidCallback? onResizeEnd;

  @override
  State<RconBand> createState() => _RconBandState();
}

class _RconBandState extends State<RconBand> {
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
  int _openConsoleSearchSeq = 0;

  List<String> _playerKeys = const <String>[];
  List<String> _mapKeys = const <String>[];
  List<String> _banKeys = const <String>[];
  bool _kickAll = false;
  String _shownKey = '';
  int _prefilled = 0;

  RconController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    _seenSearchSeq = _c.consoleSearchSeq;
    _c.addListener(_sync);
    _c.consoleSearchTick.addListener(_onConsoleSearchRequest);
    _logAddr.text = _c.logAddress;
    _logBindPort.text = _c.logBindPort > 0 ? '${_c.logBindPort}' : '';
    _apply(rebuild: false);
  }

  @override
  void didUpdateWidget(RconBand old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, widget.controller)) {
      old.controller.removeListener(_sync);
      old.controller.consoleSearchTick.removeListener(_onConsoleSearchRequest);
      _seenSearchSeq = widget.controller.consoleSearchSeq;
      _openConsoleSearchSeq = 0;
      widget.controller.addListener(_sync);
      widget.controller.consoleSearchTick.addListener(_onConsoleSearchRequest);
      _logAddr.text = _c.logAddress;
      _logBindPort.text = _c.logBindPort > 0 ? '${_c.logBindPort}' : '';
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
    if (oldLook(context) != null) {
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
      return;
    }
    if (_tab == 0) {
      return;
    }
    setState(() {
      _tab = 0;
      _openConsoleSearchSeq = seq;
    });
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
    if (_tab == 1 && _c.unreadAdminAlerts > 0) {
      _c.clearAdminAlerts();
    }
    final players = <String>[for (final p in _c.players) '${p.slot}|${p.id}|${p.name}|${p.address}'];
    final maps = <String>[for (final x in _c.maps) x.$2];
    final bans = <String>[for (final x in _c.bans) '${x.kind}|${x.value}'];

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

  /// Enter in the password, user or port field connects. It never ends a session that is up or coming up.
  void _connectOnEnter() {
    if (_c.state == RconState.off) {
      _connect();
    }
  }

  void _toggleLog() {
    if (_c.logging) {
      unawaited(_c.stopLog());
    } else {
      _c.logAddress = _logAddr.text;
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
    if (t.trim().isEmpty || !_c.connected) {
      return;
    }
    _chatInput.clear();
    unawaited(_c.sendChat(t));
  }

  void _openTab(int i) {
    setState(() {
      _tab = i;
      if (i != 0) {
        _openConsoleSearchSeq = 0;
      }
    });
    if (i == 1) {
      _c.clearAdminAlerts();
    }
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
    if (widget.onConnectServer != null) {
      return widget.onConnectServer;
    }
    final r = _c.row;
    final hook = rconJoinRowHook;
    return r != null && hook != null ? () => hook(r) : null;
  }

  Future<bool> _ask(String title, String text, String yes) async {
    final b = await AppJoinUi(() => context, iconOf: (_) => '').ask(title, text, <String>[yes, 'Cancel']);
    return b == yes && mounted;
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

  Future<void> _kick() async {
    final chosen = _chosenPlayers;
    if (chosen.isEmpty) {
      return;
    }
    if (chosen.length == 1) {
      final p = chosen.first;
      if (await _ask('Kick player', 'Kick ${Q3Text.plain(p.name)} from $_server?', 'Kick')) {
        await _c.kick(p);
      }
      return;
    }
    if (await _ask('Kick player', 'Kick ${chosen.length} players from $_server?', 'Kick')) {
      await _c.kickPlayers(chosen);
    }
  }

  Future<void> _banPlayer() async {
    final chosen = _chosenPlayers;
    if (chosen.isEmpty) {
      return;
    }
    final min = banMinutes(_minutes.text);
    if (min == null) {
      await _c.ban(chosen.first, _minutes.text);
      return;
    }
    final how = min == 0 ? 'permanently' : 'for $min minutes';
    if (chosen.length == 1) {
      final p = chosen.first;
      if (await _ask('Ban player', 'Ban ${Q3Text.plain(p.name)} $how?', 'Ban')) {
        await _c.ban(p, _minutes.text);
      }
      return;
    }
    if (await _ask('Ban player', 'Ban ${chosen.length} players $how and kick?', 'Ban')) {
      await _c.banPlayers(chosen, min, byIp: false, kick: true);
    }
  }

  void _playersContextMenu(Set<int> indices, Offset at) {
    final sorted = indices.toList()..sort();
    final list = <RconPlayer>[
      for (final i in sorted)
        if (i >= 0 && i < _c.players.length) _c.players[i],
    ];
    if (list.isEmpty) {
      return;
    }
    final entries = buildRconPlayerContextMenu(
      context: context,
      controller: _c,
      selected: list,
      ask: _ask,
      onConnectServer: _connectCallback,
    );
    showMenuAt(context, at, entries, minWidth: 190);
  }

  /// The chosen map by its name ('' none).
  String get _chosenMap =>
      _selectedMapName.isNotEmpty ? _selectedMapName : (_map >= 0 && _map < _c.maps.length ? _c.maps[_map].$2 : '');

  /// The maps filter changed: a chosen map it hides is chosen no more, so Change Level never acts on a row out of sight.
  void _mapsFiltered() => setState(() {
    final name = _chosenMap;
    if (name.isNotEmpty && !filteredRconMapNames(_c.allMaps, _mapsFilter.text).contains(name)) {
      _selectedMapName = '';
      _map = -1;
    }
  });

  /// The bans filter changed: a chosen ban it hides is chosen no more, so Unban never acts on a row out of sight.
  void _bansFiltered() => setState(() {
    final b = _chosenBan;
    if (b != null && !_filteredBans.contains(b)) {
      _selectedBanKey = '';
      _ban = -1;
    }
  });

  Future<void> _change([String? explicitMap]) async {
    final mapName = explicitMap ?? _chosenMap;
    if (mapName.isEmpty) {
      return;
    }
    final override = _mapCmdOverride.trim();
    final effectiveCmd = override.isEmpty ? _c.detectedMapChangeCommand : override;
    final willKickAll = _kickAll && _c.hasKickChange && effectiveCmd != 'amx_map' && effectiveCmd != 'sm_map';
    final prompt = willKickAll
        ? 'Change the level of $_server to $mapName (kick all players)?'
        : 'Change the level of $_server to $mapName?';
    if (await _ask('Change level', prompt, 'Change level')) {
      await _c.changeMap(mapName, kickAll: willKickAll, overrideCmd: override.isEmpty ? null : override);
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
        if ('${b.kind}|${b.value}' == _selectedBanKey) {
          return b;
        }
      }
    }
    return _ban >= 0 && _ban < _c.bans.length ? _c.bans[_ban] : null;
  }

  Future<void> _unban([RconBan? explicit]) async {
    final b = explicit ?? _chosenBan;
    if (b == null) {
      return;
    }
    if (await _ask('Unban', 'Lift the ban of ${b.value}?', 'Unban')) {
      await _c.unban(b);
    }
  }

  void _openUndocked() {
    unawaited(
      openUndockedConsoleWindow(
        context,
        controller: _c,
      ),
    );
  }

  void _redraw(VoidCallback f) => setState(f);

  @override
  Widget build(BuildContext context) {
    final old = oldLook(context);
    if (old != null) {
      return _old(context, old);
    }
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    return Container(
      key: const ValueKey<String>('rcon-band'),
      height: widget.height,
      color: c.list,
      child: ListenableBuilder(
        listenable: _c,
        builder: (context, _) => Stack(
          children: <Widget>[
            Positioned.fill(
              child: LayoutBuilder(
                builder: (context, box) {
                  final tightTabs = box.maxWidth < m.px(320);
                  final (Color? stDot, String stText) = switch (_c.state) {
                    RconState.connected => (_c.statusBad ? c.pingBad : c.pingGood, _c.status.isEmpty ? 'Connected' : _c.status),
                    RconState.connecting => (c.pingMedium, 'Connecting ...'),
                    RconState.off when _c.status.isNotEmpty => (_c.statusBad ? c.pingBad : c.textMuted, _c.status),
                    _ => (null, ''),
                  };
                  final needRowW = m.px(440 + (_c.needsUser ? 160 : 0) + (_c.needsPort ? 100 : 0) + (stDot != null ? 140 : 0));
                  final statusBelow = box.maxWidth < needRowW && stDot != null;
                  final header = Padding(
                    padding: EdgeInsets.only(left: m.px(4), right: m.px(8)),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: m.px(22)),
                      child: RconBandHeader(
                        controller: _c,
                        pwController: _pw,
                        userController: _user,
                        portController: _port,
                        omitStatus: statusBelow,
                        onCollapse: widget.onCollapse ?? () {},
                        onConnect: _connect,
                        onRememberChanged: _c.setRemember,
                      ),
                    ),
                  );
                  final t = RehlswTheme.textOf(context);
                  final tabs = Padding(
                    padding: EdgeInsets.symmetric(horizontal: m.px(8)),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: m.heightSegmented),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            for (var i = 0; i < rconTabs.length; i++) ...<Widget>[
                              if (i > 0) SizedBox(width: tightTabs ? 2 : m.px(2)),
                              if (tightTabs)
                                Interactive(
                                  key: ValueKey<String>('rcon-tab:${rconTabs[i]}'),
                                  onTap: () => _openTab(i),
                                  builder: (context, s) => Container(
                                    height: m.heightSegmented,
                                    padding: const EdgeInsets.symmetric(horizontal: 6),
                                    decoration: BoxDecoration(
                                      color: _tab == i ? c.accent : (s == Pointer.hover ? c.hover : c.secondaryButton),
                                      borderRadius: BorderRadius.circular(m.radiusButton),
                                    ),
                                    alignment: Alignment.center,
                                    child: Label(
                                      _tabTitle(i),
                                      style: _tab == i && c.toggleOnIsBold ? t.bodyBold : t.body,
                                      color: _tab == i ? c.onAccent : c.textSecondary,
                                    ),
                                  ),
                                )
                              else
                                SizedBox(
                                  height: m.heightSegmented,
                                  child: IntrinsicWidth(
                                    child: Segment(
                                      _tabTitle(i),
                                      key: ValueKey<String>('rcon-tab:${rconTabs[i]}'),
                                      selected: _tab == i,
                                      onTap: () => _openTab(i),
                                    ),
                                  ),
                                ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  );
                  final consoleInner = statusBelow
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Padding(
                              padding: EdgeInsets.fromLTRB(m.px(6), m.px(2), m.px(6), m.px(2)),
                              child: Row(
                                children: <Widget>[
                                  StatusDot(stDot),
                                  SizedBox(width: m.px(5)),
                                  Expanded(child: Label(stText, key: const ValueKey<String>('rcon:status'), style: t.body, color: c.textSecondary, ellipsis: true)),
                                ],
                              ),
                            ),
                            Expanded(child: _box(context)),
                          ],
                        )
                      : _box(context);
                  final console = Padding(
                    padding: EdgeInsets.symmetric(horizontal: m.px(8)),
                    child: Container(
                      key: const ValueKey<String>('rcon:console'),
                      decoration: BoxDecoration(color: _tab == 0 || _tab == 1 || _tab == 5 ? c.input : c.sidebar, borderRadius: BorderRadius.circular(m.px(4))),
                      clipBehavior: Clip.antiAlias,
                      child: consoleInner,
                    ),
                  );
                  final bottom = Padding(
                    padding: EdgeInsets.symmetric(horizontal: m.px(8)),
                    child: SizedBox(height: m.heightButton, child: ButtonBarHeight(height: m.heightButton, child: _bottom(context))),
                  );
                  final needMin = m.px(6) + m.px(22) + (box.maxWidth < needRowW ? m.px(26) : 0) + m.heightSegmented + m.heightButton + m.px(9) + m.px(48);
                  if (box.maxHeight < needMin) {
                    return SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          SizedBox(height: m.px(6)),
                          header,
                          SizedBox(height: math.max(0, m.px(32) - m.px(6) - m.px(22))),
                          tabs,
                          SizedBox(height: math.max(0, m.px(60) - m.px(32) - m.heightSegmented)),
                          SizedBox(height: m.px(60), child: console),
                          SizedBox(height: math.max(0, m.px(39) - m.px(9) - m.heightButton)),
                          bottom,
                          SizedBox(height: m.px(9)),
                        ],
                      ),
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      SizedBox(height: m.px(6)),
                      header,
                      SizedBox(height: math.max(0, m.px(32) - m.px(6) - m.px(22))),
                      tabs,
                      SizedBox(height: math.max(0, m.px(60) - m.px(32) - m.heightSegmented)),
                      Expanded(child: console),
                      SizedBox(height: math.max(0, m.px(39) - m.px(9) - m.heightButton)),
                      bottom,
                      SizedBox(height: m.px(9)),
                    ],
                  );
                },
              ),
            ),
            Positioned(left: 0, right: 0, top: 0, child: BandSplitter(onDrag: widget.onResize, onEnd: widget.onResizeEnd)),
          ],
        ),
      ),
    );
  }

  String _tabTitle(int i) {
    if (i == 1 && _c.unreadAdminAlerts > 0 && _tab != 1) {
      return 'Chat (${_c.unreadAdminAlerts})';
    }
    return rconTabs[i];
  }

  Widget _box(BuildContext context) {
    final on = _c.connected;
    switch (_tab) {
      case 0:
        return RconConsoleView(
          controller: _c,
          onUndock: _openUndocked,
          openSearchOnMount: _openConsoleSearchSeq > 0 && _openConsoleSearchSeq == _c.consoleSearchSeq,
        );
      case 1:
        return RconChatView(controller: _c);
      case 2:
        return RconPlayersTable(
          key: const ValueKey<String>('rcon:players-table'),
          controller: _c,
          selectedIndices: _selectedPlayers,
          onSelectionChanged: (sel) => setState(() {
            _selectedPlayers = sel;
            _player = sel.isEmpty ? -1 : sel.first;
          }),
          onContextMenu: _playersContextMenu,
          hint: !on ? 'Connect to list the players.' : (_c.players.isEmpty ? _c.playersHint : null),
        );
      case 3:
        final filtered = filteredRconMapNames(_c.allMaps, _mapsFilter.text);
        return RconMapsView(
          controller: _c,
          filterController: _mapsFilter,
          filteredNames: filtered,
          selectedName: _selectedMapName,
          onFilterChanged: _mapsFiltered,
          onSelect: (name) => setState(() {
            _selectedMapName = name;
            _map = _c.maps.indexWhere((x) => x.$2 == name);
          }),
          onOpen: (name) {
            setState(() {
              _selectedMapName = name;
              _map = _c.maps.indexWhere((x) => x.$2 == name);
            });
            unawaited(_change(name));
          },
        );
      case 4:
        return RconBansView(
          controller: _c,
          filterController: _bansFilter,
          filteredBans: _filteredBans,
          selectedBanKey: _selectedBanKey,
          onFilterChanged: _bansFiltered,
          onSelect: (b) => setState(() {
            _selectedBanKey = '${b.kind}|${b.value}';
            _ban = _c.bans.indexOf(b);
          }),
          onUnbanBan: (b) => unawaited(_unban(b)),
        );
      case 5:
        return RconLogView(
          controller: _c,
          bindPortController: _logBindPort,
          onClear: () => setState(_c.log.clear),
        );
      default:
        return RconStatsView(controller: _c);
    }
  }

  Widget _bottom(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    VoidCallback? when(bool ok, VoidCallback f) => ok ? f : null;
    switch (_tab) {
      case 0:
        return LayoutBuilder(
          builder: (ctx, bBox) {
            final showExtras = bBox.maxWidth >= m.px(320);
            return Row(
              children: <Widget>[
                Expanded(
                  child: SkinField(
                    key: const ValueKey<String>('rcon:input'),
                    controller: _input,
                    focusNode: _inputFocus,
                    placeholder: _c.connected ? 'Command' : '',
                    enabled: _c.connected,
                    maxLength: 500,
                    heightPx: m.heightButton,
                    onSubmitted: (_) {
                      _send();
                      _inputFocus.requestFocus();
                    },
                  ),
                ),
                if (showExtras) ...<Widget>[
                  SizedBox(width: m.px(4)),
                  SkinButton(
                    key: const ValueKey<String>('rcon:complete'),
                    label: 'Complete',
                    minWidth: 56,
                    onTap: when(_c.connected, () => applyRconCompletion(_c, _input)),
                  ),
                  SizedBox(width: m.px(4)),
                  Builder(
                    builder: (bCtx) => SkinButton(
                      key: const ValueKey<String>('rcon:history'),
                      label: 'History',
                      minWidth: 48,
                      onTap: when(_c.connected, () => showRconHistoryMenu(bCtx, _c, _input, _inputFocus)),
                    ),
                  ),
                ],
                SizedBox(width: m.px(4)),
                SkinButton(key: const ValueKey<String>('rcon:send'), label: 'Send', kind: ButtonKind.primary, minWidth: 60, onTap: when(_c.connected, _send)),
              ],
            );
          },
        );
      case 1:
        return RconChatBottomBar(controller: _c, input: _chatInput, focusNode: _chatFocus, onSend: _sendChat);
      case 2:
        return RconPlayersBottomBar(
          controller: _c,
          selectedCount: _chosenPlayers.length,
          minutesController: _minutes,
          onKick: () => unawaited(_kick()),
          onBan: () => unawaited(_banPlayer()),
        );
      case 3:
        return RconMapsBottomBar(
          controller: _c,
          hasSelection: _chosenMap.isNotEmpty,
          kickAll: _kickAll,
          selectedCommand: _mapCmdOverride,
          onKickAllChanged: (v) => setState(() => _kickAll = v),
          onCommandChanged: (cmd) => setState(() => _mapCmdOverride = cmd),
          onChangeLevel: () => unawaited(_change()),
        );
      case 4:
        return RconBansBottomBar(controller: _c, hasSelection: _chosenBan != null, onUnban: () => unawaited(_unban()));
      case 5:
        return RconLogBottomBar(controller: _c, logAddrController: _logAddr, onToggleLog: _toggleLog);
      default:
        return ClipRow(
          children: <Widget>[
            SkinButton(
              key: const ValueKey<String>('rcon:log'),
              label: _c.logging ? 'Stop log' : 'Start log',
              onTap: when(_c.connected && _c.canLog, _toggleLog),
            ),
            SizedBox(width: m.spaceButtonGap),
            SkinButton(key: const ValueKey<String>('rcon:csv'), label: 'Export CSV', onTap: when(_c.match != null, () => _c.exportCsv())),
            Padding(
              padding: EdgeInsets.only(left: m.px(8)),
              child: Label(_c.match == null ? '' : counted(_c.match!.players.length, 'player'), style: t.secondary, color: c.textMuted),
            ),
          ],
        );
    }
  }
}
