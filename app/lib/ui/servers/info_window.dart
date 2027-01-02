import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/services.dart' show KeyDownEvent, LogicalKeyboardKey;
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import '../../core/band_data.dart';
import '../../core/host_caps.dart';
import '../../core/lang.dart' show tr, trValue;
import '../../core/rows.dart';
import '../../core/servers_model.dart';
import '../../core/ui_settings.dart';
import '../../theme/theme.dart';
import '../classic/old_parts.dart';
import '../widgets/controls.dart';
import '../widgets/kit_box.dart';
import '../widgets/menus.dart';
import '../widgets/paint.dart' show GameIcon;
import '../widgets/scroll_lane.dart';
import '../widgets/two_lines.dart';
import '../window/native_window.dart';
import '../window/window_frame.dart';
import '../window/window_views.dart';
import 'details_band.dart';
import 'fake_player_fade.dart';
import 'info_window_2003.dart';
import 'server_list.dart' show nameRuns;

/// Title of the Server info window (06 S0): "Server info - NAME", colour codes left out.
String infoTitle(ListRow r) => 'Server info - ${infoName(r)}';

/// The server's name as the window shows it; its address while it never answered (06 S0d).
String infoName(ListRow r) {
  final n = Q3Text.plain(r.rec.name);
  return n.trim().isEmpty ? r.address : n;
}

/// The taskbar name of the Server info window (13 S45c): its words in the language in use, the server's name as it is.
String infoWindowTitle(ListRow r) => NativeWindow.taskbarName(infoWindowName, fill: infoWindowFill(r));

/// The taskbar name of the Server info window as asked: its words, then the server's name for `{server}`.
const String infoWindowName = 'Server info - {server}';
Map<String, String> infoWindowFill(ListRow r) => <String, String>{'server': infoName(r)};

/// Server info window (06 S0, design window-04): the old app's arrangement in the reHLSW look. Fields
/// Server, Game, IP Address, Map; Players, Latency and the ping graph; lines Limits, Friendly Fire, Version, AddOns,
/// Anticheat Tool; "Players on this server:" with # / Player / Score / Ping; Auto-retry; Cvars >> left, Connect, Refresh,
/// Close right. Cvars >> widens the window with # / Key / Value. Tracked every second while open (its own
/// [DetailsController] and core tracker). [onClose] null: a top-level window.
class ServerInfoWindow extends StatefulWidget {
  const ServerInfoWindow({
    super.key,
    required this.model,
    required this.ui,
    required this.row,
    this.onConnect,
    this.onConnectOther,
    this.canConnectOther,
    this.compatibleClientActions,
    this.onClose,
    this.paused,
    this.autoRetry,
    this.setAutoRetry,
    this.isRetrying,
    this.onCvars,
    this.queries = hostHasQueries,
    this.hasGames = hostHasGames,
  });

  final ServersModel model;
  final UiSettings ui;
  final ListRow row;
  final void Function(ListRow row)? onConnect;
  final void Function(ListRow row)? onConnectOther;
  final bool Function()? canConnectOther;
  final List<(String, String, VoidCallback)> Function(ListRow row)? compatibleClientActions;
  final VoidCallback? onClose;
  final bool Function(ListRow row)? paused;
  final bool Function()? autoRetry;
  final void Function(bool on)? setAutoRetry;
  final bool Function(ListRow row)? isRetrying;
  final bool queries;
  final bool hasGames;

  /// The Cvars part opened or closed (the window grows or shrinks by [UiSettings.infoCvarsWidth]).
  final ValueChanged<bool>? onCvars;

  @override
  State<ServerInfoWindow> createState() => _ServerInfoWindowState();
}

class _ServerInfoWindowState extends State<ServerInfoWindow> with SingleTickerProviderStateMixin {
  late final DetailsController _details = DetailsController(widget.model, paused: widget.paused, queries: widget.queries)..pin(widget.row);
  late final FakePlayerFadeTracker _fadeTracker = FakePlayerFadeTracker(
    vsync: this,
    onTick: () {
      if (mounted) {
        setState(() {});
      }
    },
  );

  final FocusScopeNode _keys = FocusScopeNode(debugLabel: 'info window keys');
  String _named = '';
  Map<String, int> _preProofOrder = const <String, int>{};

  /// This window's Cvars part (06 S0f): as the last choice was when it opened, then its own button's.
  late bool _cvarsOpen = widget.ui.infoCvars;
  (int, Duration)? _menuEvent;

  /// 06 S0e: a top-level window takes its taskbar name from the server's name as soon as that changes.
  void _rename() {
    final n = infoName(widget.row);
    if (n != _named && widget.onClose == null && mounted) {
      _named = n;
      unawaited(NativeWindow.of(context).rename(infoWindowName, fill: infoWindowFill(widget.row)));
    }
  }

  @override
  void initState() {
    super.initState();
    _named = infoName(widget.row);
    _details.addListener(_rename);
    if (DebugLog.enabled) {
      final r = widget.row;
      final d = _details.game;
      DebugLog.log(
        'detail',
        'open ${r.rec.host}:${r.rec.port} game=${d?.key ?? r.rec.game} '
        'seedPlayers=${_details.live?.players.length ?? 0} seedCvars=${_details.live?.rules.length ?? 0} '
        'rowPlayers=${r.rec.players}/${r.rec.max}',
      );
    }
    // the window's own scope takes the keys unless a part inside has the focus already
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_keys.hasFocus) {
        _keys.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _fadeTracker.dispose();
    _details.removeListener(_rename);
    _keys.dispose();
    // closed: the tracking stops
    _details.dispose();
    super.dispose();
  }

  void _close() {
    final f = widget.onClose;
    if (f != null) {
      f();
    } else {
      unawaited(NativeWindow.of(context).close());
    }
  }

  void _cvars() {
    final open = !_cvarsOpen;
    setState(() => _cvarsOpen = open);
    // remembered for the next window
    widget.ui.setInfoCvars(open);
    widget.onCvars?.call(open);
  }

  void _onSecondaryDown(BuildContext context, PointerDownEvent e) {
    final ev = (e.pointer, e.timeStamp);
    if (e.buttons != kSecondaryMouseButton || _menuEvent == ev) {
      return;
    }
    _menuEvent = ev;
    InfoText.claim(e);
    _showConnectMenu(context, e.position);
  }

  List<MenuEntry> _connectMenuEntries() {
    final canOther = widget.onConnectOther != null && (widget.canConnectOther?.call() ?? true);
    final compat = widget.compatibleClientActions?.call(widget.row) ?? const <(String, String, VoidCallback)>[];
    return <MenuEntry>[
      MenuEntry(
        'Connect',
        key: const ValueKey<String>('info-menu:connect'),
        enabled: widget.onConnect != null,
        onTap: widget.onConnect == null ? null : () => widget.onConnect!(widget.row),
      ),
      if (compat.length >= 2)
        MenuEntry(
          'Join with',
          key: const ValueKey<String>('info-menu:join-with'),
          submenu: <MenuEntry>[
            for (final (label, icon, act) in compat)
              MenuEntry(label, raw: true, icon: icon.isEmpty ? null : GameIcon(icon), onTap: act),
            const MenuEntry.separator(),
            MenuEntry(
              'Connect using other client...',
              key: const ValueKey<String>('info-menu:other-client'),
              enabled: canOther,
              onTap: !canOther ? null : () => widget.onConnectOther!(widget.row),
            ),
          ],
        )
      else if (widget.hasGames)
        MenuEntry(
          'Connect using other client...',
          key: const ValueKey<String>('info-menu:other-client'),
          enabled: canOther,
          onTap: !canOther ? null : () => widget.onConnectOther!(widget.row),
        ),
      if (_details.queries || widget.model.isWardogsRow(widget.row)) const MenuEntry.separator(),
      if (widget.hasGames && _details.queries) MenuEntry(
        'Auto-retry',
        key: const ValueKey<String>('info-menu:auto-retry'),
        checked: widget.autoRetry?.call() ?? false,
        enabled: widget.setAutoRetry != null,
        onTap: widget.setAutoRetry == null ? null : () => setState(() => widget.setAutoRetry!(!(widget.autoRetry?.call() ?? false))),
      ),
      if (_details.queries || widget.model.isWardogsRow(widget.row))
        MenuEntry(
          'Refresh',
          key: const ValueKey<String>('info-menu:refresh'),
          onTap: () => unawaited(_details.refresh()),
        ),
      const MenuEntry.separator(),
      MenuEntry(
        'Hide fake players',
        key: const ValueKey<String>('info-menu:hide-fake-players'),
        checked: widget.model.hideFakePlayers,
        onTap: () => widget.model.setHideFakePlayers(!widget.model.hideFakePlayers),
      ),
    ];
  }

  void _showConnectMenu(BuildContext context, Offset at) {
    showMenuAt(context, at, _connectMenuEntries(), minWidth: 210);
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    // 2003 Original: the old window (13 S97c)
    final old = oldLook(context);
    final window = ColoredBox(
      key: const ValueKey<String>('info-window'),
      color: c.frame,
      child: ListenableBuilder(
        listenable: Listenable.merge(<Listenable>[_details, widget.ui, WindowViews.instance]),
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // the title follows the server's name as answers come
            TitleBar(title: infoTitle(widget.row), onClose: widget.onClose, closeOnly: true),
            Expanded(child: LayoutBuilder(builder: old != null ? _body2003 : _body)),
          ],
        ),
      ),
    );
    // 06 S0c: Escape is Close, as in Settings and the questions
    return FocusScope(
      node: _keys,
      onKeyEvent: (n, e) {
        if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
          _close();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: window,
    );
  }

  /// Shared detail data for both modern and 2003 Server info layouts.
  ({
    bool wardogs,
    bool hasLiveRules,
    bool showLatency,
    bool withTime,
    String gameLabel,
    String latency,
    List<(String, String)> lines,
    List<PlayerInfo> players,
    List<FakeFadeRow> renderedPlayers,
    String statusLabel,
    String statusTip,
    bool statusSpinning,
    String footerLabel,
    String footerTip,
    int hidden,
    bool checking,
  }) _infoData(BuildContext context) {
    final r = widget.row;
    final f = r.rec;
    final d = _details.game;
    final live = _details.live;
    final wardogs = widget.model.isWardogsRow(r);
    final hasLiveRules = _details.queries || wardogs;
    final showLatency = _details.queries && !wardogs && (d == null || widget.model.hasUdpQuery(d));
    final clusterCount = widget.model.l4d2ValveClusterCount(f.host);
    final details = d != null && hasLiveRules && live != null && live.info != null
        ? detailLines(widget.model.catalog, d, live, valveIpClusterCount: clusterCount)
        : (live?.info != null || (r.asked && r.online) || f.version.isNotEmpty || f.rehldsWon != null
            ? baselineDetailLines(
                widget.model.catalog,
                d,
                live?.info ?? f,
                answered: r.asked,
                valveIpClusterCount: clusterCount,
              )
            : const <(String, String)>[]);
    String detail(String k) => details.where((x) => x.$1 == k).map((x) => x.$2).firstOrNull ?? '';
    final shown = showLatency ? latencyShown(r.pings) : const <int>[];
    final latency = showLatency ? (shown.isNotEmpty && shown.last > 0 ? '${shown.last} ms' : (f.pingMs > 0 ? '${f.pingMs} ms' : '')) : '';
    final gameCell = widget.model.gameCellOf(r);
    final mod = detail('Mod');
    final rwBaseGame = (live?.rehldsWon ?? f.rehldsWon)?.baseVersionNormalized ?? '';
    final gameLabel = rwBaseGame.isNotEmpty
        ? rwBaseGame
        : bandGameText(widget.model.catalog, d, gameCell, mod.isNotEmpty ? mod : (d?.family == 'q3' ? f.folder : ''), detail('Mode'), f.mode);
    final ranking = d != null && hasLiveRules && live != null && live.info != null ? rankingOf(widget.model.catalog, d, live) : '';
    final ver = detail('Version').isNotEmpty ? detail('Version') : detail('Server version');
    final ac = detail('Anticheat');
    final lines = hasLiveRules && !wardogs
        ? <(String, String)>[
            if (detail('Difficulty').isNotEmpty) ('Difficulty', detail('Difficulty')),
            if (detail('Server').isNotEmpty) ('Server', detail('Server')),
            ('Limits', detail('Limits')),
            if (detail('Friendly Fire').isNotEmpty) ('Friendly Fire', detail('Friendly Fire')),
            if (detail('PvP').isNotEmpty) ('PvP', detail('PvP')),
            if (detail('Whitelist').isNotEmpty) ('Whitelist', detail('Whitelist')),
            if (detail('Last wipe').isNotEmpty) ('Last wipe', detail('Last wipe')),
            ('Version', ver),
            if (detail('Clients').isNotEmpty) ('Clients', detail('Clients')),
            ('AddOns', detail('AddOns')),
            ('Anticheat Tool', ac),
            if (ranking.isNotEmpty) ('Ranking', ranking),
          ]
        : <(String, String)>[
            if (detail('Difficulty').isNotEmpty) ('Difficulty', detail('Difficulty')),
            if (detail('Server').isNotEmpty) ('Server', detail('Server')),
            if (detail('PvP').isNotEmpty) ('PvP', detail('PvP')),
            if (detail('Whitelist').isNotEmpty) ('Whitelist', detail('Whitelist')),
            if (detail('Last wipe').isNotEmpty) ('Last wipe', detail('Last wipe')),
            if (ver.isNotEmpty) ('Version', ver),
            if (detail('Clients').isNotEmpty) ('Clients', detail('Clients')),
            if (ac.isNotEmpty) ('Anticheat Tool', ac),
          ];
    final family = d?.family ?? '';
    final hideFakes = widget.model.hideFakePlayers;
    final filtered = _details.filteredPlayers;
    final players = filtered.visible;
    final rawPlayers = _details.filteredRawPlayers;
    final gameKeyId = d?.key ?? f.gameKey;
    final rawCells = playerCells(
      family,
      players,
      times: _details.times,
      gameKey: gameKeyId,
      fakeIndices: hideFakes ? const <int>{} : filtered.hiddenIndices,
    );
    final List<PlayerCells> cells;
    if (hideFakes && filtered.checking && !filtered.bridging) {
      cells = stabilizePreProofOrder(rawCells, _preProofOrder);
      _preProofOrder = <String, int>{for (var i = 0; i < cells.length; i++) cells[i].stableKey: i};
    } else {
      _preProofOrder = const <String, int>{};
      cells = rawCells;
    }
    final serverOffline = !r.online || (_details.tried && !_details.answered);
    final canFade = FakePlayerFadeTracker.canAnimate(context) && hideFakes && !serverOffline;
    final animateFade = canFade && !filtered.bridging;
    final hiddenCells = (animateFade && filtered.hiddenIndices.isNotEmpty)
        ? FakePlayerFadeTracker.hiddenCellsOf(family, rawPlayers, filtered.hiddenIndices, gameKey: gameKeyId)
        : const <PlayerCells>[];
    final renderedPlayers = _fadeTracker.sync(
      serverKey: r.key,
      animate: animateFade,
      visibleCells: cells,
      hiddenCells: hiddenCells,
      knownGhostNames: (animateFade && filtered.filtering) ? _details.knownGhostNames : const <String>{},
      allowNeutralExits: animateFade && (filtered.hidden > 0 || filtered.filtering),
      provenFiltering: animateFade && filtered.filtering,
      neutralReleaseGen: _details.preProofNeutralReleaseGen,
      preserveExiting: canFade && filtered.bridging,
    );
    final fakeStatus = serverOffline
        ? const (kind: FakePlayerStatusKind.none, label: '', tooltip: '', count: 0, spinning: false)
        : fakePlayerHeaderStatus(
            filtered: filtered,
            hideFakePlayers: hideFakes,
            fading: _fadeTracker.isFiltering,
          );
    final fakeFooter = serverOffline
        ? const (label: '', tooltip: '')
        : fakePlayerFooterSummary(
            filtered: filtered,
            hideFakePlayers: hideFakes,
            hasVisiblePlayers: cells.isNotEmpty,
            spinning: fakeStatus.spinning,
          );
    return (
      wardogs: wardogs,
      hasLiveRules: hasLiveRules,
      showLatency: showLatency,
      withTime: ownPlayTime(family),
      gameLabel: gameLabel,
      latency: latency,
      lines: lines,
      players: players,
      renderedPlayers: renderedPlayers,
      statusLabel: fakeStatus.label,
      statusTip: fakeStatus.tooltip,
      statusSpinning: fakeStatus.spinning,
      footerLabel: fakeFooter.label,
      footerTip: fakeFooter.tooltip,
      hidden: filtered.hidden,
      checking: filtered.checking,
    );
  }

  /// 2003 Original: the old window (13 S97c).
  Widget _body2003(BuildContext context, BoxConstraints box) {
    final r = widget.row;
    final f = r.rec;
    final d = _details.game;
    final live = _details.live;
    final data = _infoData(context);
    final retryingNow = (widget.isRetrying ?? WindowViews.instance.isRetrying)?.call(r) ?? false;
    return InfoBody2003(
      look: oldLook(context) ?? '2003',
      width: box.maxWidth,
      height: box.maxHeight,
      titleBar: RehlswTheme.metricsOf(context).heightTitleBar,
      name: f.name.trim().isEmpty ? r.address : f.name,
      game: data.gameLabel,
      address: r.address,
      map: detailMapName(f.game, r.displayMap, folder: f.folder, name: f.name),
      players: _details.preProofHeldCount != null && f.max > 0
          ? '${_details.preProofHeldCount} / ${f.max}'
          : (r.asked ? r.row.players : ''),
      latency: data.latency,
      locked: f.password,
      pings: data.showLatency ? r.pings : const <int>[],
      lines: data.lines,
      playerRows: <(String, String, String)>[
        for (final x in data.renderedPlayers) (x.cell.name, x.cell.score, data.withTime ? x.cell.time : x.cell.ping),
      ],
      playerRowMeta: <InfoPlayerRowMeta>[
        for (final x in data.renderedPlayers)
          (
            isFake: x.cell.isFake,
            opacity: x.opacity,
            heightFactor: x.heightFactor,
            exiting: x.exiting,
            stableKey: x.cell.stableKey,
          ),
      ],
      playerLastHeader: data.withTime ? 'Time' : 'Ping',
      playersHint: data.renderedPlayers.isEmpty ? _details.playersHint(f.players) ?? '' : '',
      hiddenFake: data.hidden,
      checking: data.checking,
      fakeStatus: data.statusLabel,
      fakeStatusTip: data.statusTip,
      fakeStatusSpinning: data.statusSpinning,
      fakeFooter: data.footerLabel,
      fakeFooterTip: data.footerTip,
      cvarsOpen: _cvarsOpen,
      cvars: cvarRows(d?.family ?? '', live?.rules ?? const <(String, String)>[], gameKey: d?.key ?? f.gameKey),
      cvarsHint: _details.cvarsHint() ?? '',
      autoRetry: widget.autoRetry?.call() ?? false,
      retrying: retryingNow,
      onAutoRetry: widget.setAutoRetry == null ? null : (v) => setState(() => widget.setAutoRetry!(v)),
      showLatency: data.showLatency,
      showAutoRetry: widget.hasGames && _details.queries,
      onCvars: _cvars,
      onJoin: widget.onConnect == null ? null : () => widget.onConnect!(r),
      onConnectMenu: (at) => _showConnectMenu(context, at),
      onRefresh: data.hasLiveRules ? () => unawaited(_details.refresh()) : null,
      onClose: _close,
      nameRuns: nameRuns,
    );
  }

  Widget _body(BuildContext context, BoxConstraints box) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final r = widget.row;
    final f = r.rec;
    final d = _details.game;
    final live = _details.live;
    final cvarsOpen = _cvarsOpen;
    // default column widths grow with the preset's list text
    final ls = RehlswTheme.listScaleOf(context);
    double lx(double v) => (m.px(v) * ls).roundToDouble();
    // the left part keeps its width while Cvars is open; the fields stretch with the window otherwise
    final leftW = cvarsOpen ? math.min(box.maxWidth, m.px(470)) : box.maxWidth;
    final x0 = m.px(88), fieldRight = leftW - m.px(28);
    final data = _infoData(context);
    final hasLiveRules = data.hasLiveRules;
    final showLatency = data.showLatency;
    final showAutoRetry = widget.hasGames && _details.queries;
    final latency = data.latency;
    final family = d?.family ?? '';
    final caretCodes = usesCaretColorCodes(d);
    final cvarColorCodes = family == 'q3' || family == 'd3' || family == 'qw';
    final withScore = !namesOnlyPlayers(d);

    Widget label(String s, double right, double top, double h, {TextStyle? style, Color? color}) => Positioned(
      left: 0,
      width: right,
      top: top,
      height: h,
      child: Align(
        alignment: Alignment.centerRight,
        child: Label(s, style: style ?? t.body, color: color ?? c.textSecondary),
      ),
    );
    Widget fieldBox(String key, String s) => Container(
      key: ValueKey<String>('info-field:$key'),
      padding: EdgeInsets.symmetric(horizontal: m.px(6)),
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(color: c.input, borderRadius: BorderRadius.circular(m.radiusField)),
      // the server's data: never translated (13 S65)
      child: Label(s, style: t.body, color: c.text, ellipsis: true, raw: true),
    );
    Widget field(String key, String s, double left, double top, double w) => Positioned(
      left: left,
      top: top,
      width: math.max(0, w),
      height: m.px(21),
      child: fieldBox(key, s),
    );

    final rows = <Widget>[];
    final fields = <(String, String)>[
      ('Server', infoName(r)),
      ('Game', data.gameLabel),
      ('IP Address', r.address),
      ('Map', detailMapName(f.game, r.displayMap, folder: f.folder, name: f.name)),
    ];
    for (var i = 0; i < fields.length; i++) {
      final y = m.px(14) + i * m.px(28);
      rows
        ..add(label('${fields[i].$1}:', m.px(84), y, m.px(21)))
        ..add(field(fields[i].$1, fields[i].$2, x0, y, fieldRight - x0));
    }
    final y4 = m.px(14) + 4 * m.px(28);
    final row4W = math.max(0.0, fieldRight - x0);
    // Responsive row spanning x0..fieldRight so Players and Latency never collide on narrow windows or long labels.
    final row4Scale = row4W > 0 ? math.min(1.0, row4W / m.px(354)) : 0.0;
    final playersBoxW = showLatency ? (m.px(104) * row4Scale).floorToDouble() : row4W;
    final latencyBoxW = (m.px(72) * row4Scale).floorToDouble();
    final graphW = (m.px(92) * row4Scale).floorToDouble();
    final gapMid = (m.px(6) * row4Scale).floorToDouble();
    final gapTight = (m.px(4) * row4Scale).floorToDouble();
    final gapGraph = (m.px(10) * row4Scale).floorToDouble();
    rows
      ..add(label('Players:', m.px(84), y4, m.px(21)))
      ..add(
        Positioned(
          left: x0,
          top: y4,
          width: row4W,
          height: m.px(21),
          child: Row(
            children: <Widget>[
              SizedBox(
                width: playersBoxW,
                height: m.px(21),
                child: fieldBox(
                  'Players',
                  _details.preProofHeldCount != null && f.max > 0
                      ? '${_details.preProofHeldCount} / ${f.max}'
                      : (r.asked ? r.row.players : ''),
                ),
              ),
              if (showLatency) ...<Widget>[
                SizedBox(width: gapMid),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Label('Latency:', style: t.body, color: c.textSecondary, ellipsis: true),
                  ),
                ),
                SizedBox(width: gapTight),
                SizedBox(
                  width: latencyBoxW,
                  height: m.px(21),
                  child: fieldBox('Latency', latency),
                ),
                SizedBox(width: gapGraph),
                SizedBox(
                  key: const ValueKey<String>('info-graph'),
                  width: graphW,
                  height: m.px(21),
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: c.input, borderRadius: BorderRadius.circular(m.radiusField)),
                    child: BandGraph(pings: shownPings(widget.model, r, graphW, queries: _details.queries), width: graphW, height: m.px(21)),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    final lines = data.lines;
    // 06 S0a: a value is never cut: it wraps, its line grows and the rest moves down
    Widget line((String, String) l) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SizedBox(
          width: math.min(m.px(100), math.max(0.0, leftW - m.px(80))),
          height: m.px(17),
          child: Align(
            alignment: Alignment.centerRight,
            child: Label(infoDetailLabel(l.$1), style: t.secondary, color: c.textMuted, raw: true),
          ),
        ),
        SizedBox(width: m.px(8)),
        Expanded(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: m.px(17)),
            child: Align(
              alignment: Alignment.centerLeft,
              child: PText(
                trValue(l.$2),
                raw: true,
                key: ValueKey<String>('info-line:${l.$1}'),
                softWrap: true,
                style: t.secondary.copyWith(color: c.textSecondary),
              ),
            ),
          ),
        ),
      ],
    );
    // the players table grows with the window; the foot keeps its place at the bottom
    final renderedPlayers = data.renderedPlayers;
    final hasFadingRows = _fadeTracker.isAnimating;
    final hasFakeRows = renderedPlayers.any((rp) => rp.cell.isFake);
    final buttonsTop = box.maxHeight - m.px(33);
    final checkTop = showAutoRetry ? box.maxHeight - m.px(69) : buttonsTop;
    String rowText(List<String> cells) => cells.skip(1).where((x) => x.isNotEmpty).join('\t');
    // short values keep the old places on desktop: lines from 155, label at 260, table at 278;
    // without live rules/latency fit the actual snapshot lines so no empty void remains
    final linesTop = m.px(155);
    final linesMin = showLatency ? m.px(105) : (lines.isEmpty ? m.px(8) : m.px(lines.length * 17 + 12));
    final labelH = m.px(18), tableMin = m.px(60);
    final blockH = math.max(checkTop - m.px(9) - linesTop, linesMin + labelH + tableMin);
    // 13 S34: the lines, the table, Auto-retry and the buttons in one column: at the old places at the usual text sizes;
    // where the buttons do not fit in one row (the largest text step) they go under each other at the right and the
    // table gives up the room, never a button over another
    final block = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              // lines taller than the room left scroll in their block
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: linesMin, maxHeight: blockH - labelH - tableMin),
                child: ScrollLane(
                  barKey: const ValueKey<String>('info-lines:bar'),
                  builder: (context, sc) => SingleChildScrollView(
                    key: const ValueKey<String>('info-lines'),
                    controller: sc,
                    padding: EdgeInsets.only(right: m.px(28)),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: <Widget>[for (final l in lines) line(l)]),
                  ),
                ),
              ),
              Container(
                height: labelH,
                padding: EdgeInsets.only(left: m.px(20), right: m.px(20)),
                alignment: Alignment.topLeft,
                child: SizedBox(
                  height: m.px(17),
                  child: Row(
                    children: <Widget>[
                      Label('Players on this server:', style: t.body, color: c.textSecondary),
                      if (data.statusLabel.isNotEmpty) ...<Widget>[
                        SizedBox(width: m.px(6)),
                        if (data.statusSpinning && FakePlayerFadeTracker.canAnimate(context)) ...<Widget>[
                          InlineSpinner(
                            key: const ValueKey<String>('info:players-spinner'),
                            size: m.px(10),
                            color: c.textMuted,
                          ),
                          SizedBox(width: m.px(4)),
                        ],
                        Flexible(
                          child: data.statusTip.isNotEmpty
                              ? HoverTip(
                                  message: () => tr(data.statusTip),
                                  raw: true,
                                  child: Label(
                                    tr(data.statusLabel),
                                    style: t.secondary,
                                    color: c.textMuted,
                                    ellipsis: true,
                                    raw: true,
                                  ),
                                )
                              : Label(
                                  tr(data.statusLabel),
                                  style: t.secondary,
                                  color: c.textMuted,
                                  ellipsis: true,
                                  raw: true,
                                ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: m.px(20)),
                  child: _panel(
                    c,
                    m,
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Expanded(
                          child: BandTable(
                            key: const ValueKey<String>('table:info-players'),
                            id: 'info-players',
                            ui: widget.ui,
                            columns: <BandColumn>[
                              BandColumn('#', lx(23), right: true),
                              // Player takes what the others leave in the table (the old window's layout)
                              BandColumn(
                                'Player',
                                math.max(
                                  lx(80),
                                  leftW - m.px(48) - lx(23) - (withScore ? lx(70) : 0) - lx(data.withTime ? 68 : 66) - scrollLaneOf(context),
                                ),
                              ),
                              if (withScore) BandColumn('Score', lx(70), right: true),
                              BandColumn(data.withTime ? 'Time' : 'Ping', lx(data.withTime ? 68 : 66), right: true, tip: data.withTime ? timeTip : null),
                            ],
                            rows: <List<(String, bool, bool)>>[
                              for (var i = 0; i < renderedPlayers.length; i++)
                                () {
                                  final p = renderedPlayers[i].cell;
                                  final dimRow = p.kind != PlayerKind.human || p.isFake;
                                  final shownName = dimRow && caretCodes ? Q3Text.plain(p.name) : p.name;
                                  return <(String, bool, bool)>[
                                    ('${i + 1}', dimRow, false),
                                    (shownName, p.unnamed || dimRow, !p.unnamed && !dimRow && caretCodes),
                                    if (withScore) (p.score, dimRow, false),
                                    (data.withTime ? p.time : p.ping, dimRow, false),
                                  ];
                                }(),
                            ],
                            rowKeys: <String>[for (final rp in renderedPlayers) rp.cell.stableKey],
                            rowExits: hasFadingRows
                                ? <BandRowExit?>[
                                    for (final rp in renderedPlayers)
                                      rp.exiting ? (opacity: rp.opacity, heightFactor: rp.heightFactor) : null,
                                  ]
                                : null,
                            rowSuffixes: hasFakeRows
                                ? <String?>[for (final rp in renderedPlayers) rp.cell.isFake ? fakePlayerSuffix : null]
                                : null,
                            suffixColumn: 1,
                            hint: renderedPlayers.isEmpty ? _details.playersHint(f.players) : null,
                            copyRow: rowText,
                            rowMenu: <(String, String Function(List<String>))>[
                              ('Copy name', (cells) => cells.length > 1 ? cells[1] : ''),
                              ('Copy row', rowText),
                            ],
                          ),
                        ),
                        if (data.footerLabel.isNotEmpty)
                          PlayersFooterStrip(
                            label: data.footerLabel,
                            tooltip: data.footerTip,
                            height: m.px(20),
                            horizontalPadding: m.px(6),
                            borderColor: c.separator,
                            textColor: c.textMuted,
                            style: t.secondary,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
    final retryingNow = (widget.isRetrying ?? WindowViews.instance.isRetrying)?.call(r) ?? false;
    final Widget? autoRetryCheck = showAutoRetry
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              SizedBox(
                height: m.px(17),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: CheckLabel(
                    'Auto-retry when the server is full',
                    key: const ValueKey<String>('info:auto-retry'),
                    checked: widget.autoRetry?.call() ?? false,
                    onChanged: widget.setAutoRetry == null ? null : (v) => setState(() => widget.setAutoRetry!(v)),
                  ),
                ),
              ),
              if (retryingNow)
                Padding(
                  padding: EdgeInsets.only(top: m.px(2)),
                  child: Label(
                    'Server is full - joining when a slot is free',
                    key: const ValueKey<String>('info:retrying'),
                    style: t.secondary,
                    color: c.textMuted,
                    ellipsis: true,
                  ),
                ),
            ],
          )
        : null;
    final footerButtons = Padding(
      padding: EdgeInsets.only(left: m.px(20)),
      child: SizedBox(
        width: math.max(0, fieldRight - m.px(20)),
        child: WrapBar(
          alignment: MainAxisAlignment.spaceBetween,
          spacing: 0,
          runSpacing: m.px(6),
          children: <Widget>[
            SkinButton(key: const ValueKey<String>('info:cvars'), label: '${tr('Cvars')} ${cvarsOpen ? '\u00ab' : '\u00bb'}', minWidth: 80, onTap: _cvars),
            WrapBar.inner(
              spacing: m.px(10),
              runSpacing: m.px(6),
              children: <Widget>[
                Listener(
                  onPointerDown: (e) => _onSecondaryDown(context, e),
                  child: SkinButton(
                    key: const ValueKey<String>('info:connect'),
                    label: 'Connect',
                    minWidth: 82,
                    onTap: widget.onConnect == null ? null : () => widget.onConnect!(r),
                  ),
                ),
                if (hasLiveRules)
                  SkinButton(
                    key: const ValueKey<String>('info:refresh'),
                    label: 'Refresh',
                    minWidth: 80,
                    onTap: () => unawaited(_details.refresh()),
                  ),
                SkinButton(key: const ValueKey<String>('info:close'), label: 'Close', kind: ButtonKind.primary, minWidth: 80, onTap: _close),
              ],
            ),
          ],
        ),
      ),
    );
    final minStackH = linesTop + linesMin + labelH + tableMin + m.px(showAutoRetry ? 78 : 42);
    if (box.maxHeight < minStackH) {
      final fieldRows = List<Widget>.of(rows);
      rows
        ..clear()
        ..add(
          Positioned(
            left: 0,
            top: 0,
            width: leftW,
            bottom: 0,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  SizedBox(height: linesTop, child: Stack(children: fieldRows)),
                  SizedBox(height: blockH, child: block),
                  SizedBox(height: m.px(9)),
                  if (autoRetryCheck != null) ...<Widget>[
                    Padding(
                      padding: EdgeInsets.only(left: m.px(20), right: m.px(28)),
                      child: Align(alignment: Alignment.centerLeft, child: autoRetryCheck),
                    ),
                    SizedBox(height: m.px(8)),
                  ],
                  Align(alignment: Alignment.topLeft, child: footerButtons),
                  SizedBox(height: m.px(12)),
                ],
              ),
            ),
          ),
        );
    } else {
      rows.add(
        Positioned(
          left: 0,
          top: linesTop,
          width: leftW,
          bottom: 0,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Expanded(
                child: LayoutBuilder(
                  // a window lower than the block's least height: the block keeps it and is cut at the bottom
                  builder: (context, b) => b.maxHeight >= blockH
                      ? block
                      : ClipRect(child: OverflowBox(alignment: Alignment.topCenter, minHeight: blockH, maxHeight: blockH, child: block)),
                ),
              ),
              SizedBox(height: m.px(9)),
              if (autoRetryCheck != null)
                ConstrainedBox(
                  constraints: BoxConstraints(minHeight: buttonsTop - checkTop),
                  child: Padding(
                    padding: EdgeInsets.only(left: m.px(20), right: m.px(28)),
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: autoRetryCheck,
                    ),
                  ),
                ),
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: box.maxHeight - buttonsTop),
                child: Align(alignment: Alignment.topLeft, child: footerButtons),
              ),
            ],
          ),
        ),
      );
    }
    if (cvarsOpen) {
      final cvars = cvarRows(d?.family ?? '', live?.rules ?? const <(String, String)>[], gameKey: d?.key ?? f.gameKey);
      String pair(List<String> cells) => cells.skip(1).join(' ');
      rows.add(
        Positioned(
          left: leftW + m.px(10),
          right: m.px(20),
          top: m.px(14),
          bottom: m.px(12),
          child: _panel(
            c,
            m,
            BandTable(
              key: const ValueKey<String>('table:info-cvars'),
              id: 'info-cvars',
              ui: widget.ui,
              columns: <BandColumn>[
                BandColumn('#', lx(23), right: true),
                BandColumn('Key', lx(166)),
                BandColumn('Value', lx(120), fitMax: lx(420)),
              ],
              rows: <List<(String, bool, bool)>>[
                for (var i = 0; i < cvars.length; i++)
                  <(String, bool, bool)>[
                    ('${i + 1}', false, false),
                    (cvars[i][1], false, false),
                    (cvars[i][2], false, cvarColorCodes || (caretCodes && cvars[i][1].toLowerCase().endsWith('hostname'))),
                  ],
              ],
              hint: cvars.isEmpty ? _details.cvarsHint() : null,
              copyRow: pair,
              rowMenu: <(String, String Function(List<String>))>[
                ('Copy name', (cells) => cells.length > 1 ? cells[1] : ''),
                ('Copy value', (cells) => cells.length > 2 ? cells[2] : ''),
                ('Copy name and value', pair),
              ],
            ),
          ),
        ),
      );
    }
    // design: the body on `content`, fields and graph on `input`, tables on `list`
    return ColoredBox(
      color: c.content,
      child: InfoText(extraMenu: _connectMenuEntries, child: Stack(children: rows)),
    );
  }

  /// A table on the list colour with the list's radius and a small inset (design: the table box).
  /// A kit skin: the Panel List part (13 S94).
  Widget _panel(RehlswColors c, RehlswMetrics m, Widget table) => c.kit != null
      ? ListWell(padding: EdgeInsets.fromLTRB(m.px(4), 0, m.px(4), m.px(2)), decoration: const BoxDecoration(), child: table)
      : Container(
          padding: EdgeInsets.fromLTRB(m.px(4), 0, m.px(4), m.px(2)),
          decoration: BoxDecoration(color: c.list, borderRadius: BorderRadius.circular(m.radiusCard)),
          clipBehavior: Clip.antiAlias,
          child: table,
        );
}
