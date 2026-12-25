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
import 'details_band.dart';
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
/// Anticheat Tool; "Players on this server:" with # / Player / Score / Ping; Auto-retry; Cvars » left, Connect, Refresh,
/// Close right. Cvars » widens the window with # / Key / Value. Tracked every second while open (its own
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
    this.onCvars,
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

  /// The Cvars part opened or closed (the window grows or shrinks by [UiSettings.infoCvarsWidth]).
  final ValueChanged<bool>? onCvars;

  @override
  State<ServerInfoWindow> createState() => _ServerInfoWindowState();
}

class _ServerInfoWindowState extends State<ServerInfoWindow> {
  late final DetailsController _details = DetailsController(widget.model, paused: widget.paused)..pin(widget.row);

  final FocusScopeNode _keys = FocusScopeNode(debugLabel: 'info window keys');
  String _named = '';

  /// This window's Cvars part (06 S0f): as the last choice was when it opened, then its own button's.
  late bool _cvarsOpen = widget.ui.infoCvars;
  int _menuPointer = -1;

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
    // the window's own scope takes the keys unless a part inside has the focus already
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_keys.hasFocus) {
        _keys.requestFocus();
      }
    });
  }

  @override
  void dispose() {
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
    if (e.buttons != kSecondaryMouseButton || _menuPointer == e.pointer) {
      return;
    }
    _menuPointer = e.pointer;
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
      else if (hostHasGames)
        MenuEntry(
          'Connect using other client...',
          key: const ValueKey<String>('info-menu:other-client'),
          enabled: canOther,
          onTap: !canOther ? null : () => widget.onConnectOther!(widget.row),
        ),
      const MenuEntry.separator(),
      if (hostHasGames) MenuEntry(
        'Auto-retry',
        key: const ValueKey<String>('info-menu:auto-retry'),
        checked: widget.autoRetry?.call() ?? false,
        enabled: widget.setAutoRetry != null,
        onTap: widget.setAutoRetry == null ? null : () => setState(() => widget.setAutoRetry!(!(widget.autoRetry?.call() ?? false))),
      ),
      MenuEntry(
        'Refresh',
        key: const ValueKey<String>('info-menu:refresh'),
        onTap: () => unawaited(_details.refresh()),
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
        listenable: Listenable.merge(<Listenable>[_details, widget.ui]),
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

  /// 2003 Original: the old window (13 S97c).
  Widget _body2003(BuildContext context, BoxConstraints box) {
    final r = widget.row;
    final f = r.rec;
    final d = _details.game;
    final live = _details.live;
    final details = d != null && live != null && live.info != null
        ? detailLines(widget.model.catalog, d, live)
        : const <(String, String)>[];
    String detail(String k) => details.where((x) => x.$1 == k).map((x) => x.$2).firstOrNull ?? '';
    final shown = latencyShown(r.pings);
    final gameCell = widget.model.gameCellOf(r);
    final mod = detail('Mod');
    final ranking = d != null && live != null && live.info != null ? rankingOf(widget.model.catalog, d, live) : '';
    final players = live?.players ?? const <PlayerInfo>[];
    final cells = playerCells(d?.family ?? '', players, times: _details.times);
    final rwBaseGame = (live?.rehldsWon ?? f.rehldsWon)?.baseVersionNormalized ?? '';
    final game2003 = rwBaseGame.isNotEmpty
        ? rwBaseGame
        : bandGameText(widget.model.catalog, d, gameCell, mod.isNotEmpty ? mod : (d?.family == 'q3' ? f.folder : ''), detail('Mode'), f.mode);
    return InfoBody2003(
      look: oldLook(context) ?? '2003',
      width: box.maxWidth,
      height: box.maxHeight,
      titleBar: RehlswTheme.metricsOf(context).heightTitleBar,
      name: f.name.trim().isEmpty ? r.address : f.name,
      game: game2003,
      address: r.address,
      map: f.map,
      players: r.asked ? r.row.players : '',
      latency: shown.isNotEmpty && shown.last > 0 ? '${shown.last}' : (f.pingMs > 0 ? '${f.pingMs}' : ''),
      locked: f.password,
      pings: r.pings,
      lines: <(String, String)>[
        ('Limits', detail('Limits')),
        ('Friendly Fire', detail('Friendly Fire')),
        ('Version', detail('Version').isNotEmpty ? detail('Version') : detail('Server version')),
        if (detail('Clients').isNotEmpty) ('Clients', detail('Clients')),
        ('AddOns', detail('AddOns')),
        ('Anticheat Tool', detail('Anticheat')),
        if (ranking.isNotEmpty) ('Ranking', ranking),
      ],
      playerRows: <(String, String, String)>[for (final x in cells) (x.name, x.score, x.ping)],
      playersHint: players.isEmpty ? _details.playersHint(f.players) ?? '' : '',
      cvarsOpen: _cvarsOpen,
      cvars: cvarRows(d?.family ?? '', live?.rules ?? const <(String, String)>[]),
      cvarsHint: _details.cvarsHint() ?? '',
      autoRetry: widget.autoRetry?.call() ?? false,
      onAutoRetry: widget.setAutoRetry == null ? null : (v) => setState(() => widget.setAutoRetry!(v)),
      onCvars: _cvars,
      onJoin: widget.onConnect == null ? null : () => widget.onConnect!(r),
      onConnectMenu: (at) => _showConnectMenu(context, at),
      onRefresh: () => unawaited(_details.refresh()),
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
    final details = d != null && live != null && live.info != null
        ? detailLines(widget.model.catalog, d, live)
        : const <(String, String)>[];
    String detail(String k) => details.where((x) => x.$1 == k).map((x) => x.$2).firstOrNull ?? '';
    final shown = latencyShown(r.pings);
    final latency = shown.isNotEmpty && shown.last > 0 ? '${shown.last}' : (f.pingMs > 0 ? '${f.pingMs}' : '');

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
    final gameCell = widget.model.gameCellOf(r);
    final mod = detail('Mod');
    final rwBaseGame = (live?.rehldsWon ?? f.rehldsWon)?.baseVersionNormalized ?? '';
    final gameLabel = rwBaseGame.isNotEmpty
        ? rwBaseGame
        : bandGameText(widget.model.catalog, d, gameCell, mod.isNotEmpty ? mod : (d?.family == 'q3' ? f.folder : ''), detail('Mode'), f.mode);
    final fields = <(String, String)>[
      ('Server', infoName(r)),
      ('Game', gameLabel),
      ('IP Address', r.address),
      ('Map', f.map),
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
    final playersBoxW = (m.px(104) * row4Scale).floorToDouble();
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
                child: fieldBox('Players', r.asked ? r.row.players : ''),
              ),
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
                  child: BandGraph(pings: shownPings(widget.model, r, graphW), width: graphW, height: m.px(21)),
                ),
              ),
            ],
          ),
        ),
      );
    // detail lines: 10 px, labels right at 100, values at 108, 17 apart
    final ranking = d != null && live != null && live.info != null ? rankingOf(widget.model.catalog, d, live) : '';
    final lines = <(String, String)>[
      ('Limits', detail('Limits')),
      ('Friendly Fire', detail('Friendly Fire')),
      ('Version', detail('Version').isNotEmpty ? detail('Version') : detail('Server version')),
      if (detail('Clients').isNotEmpty) ('Clients', detail('Clients')),
      ('AddOns', detail('AddOns')),
      ('Anticheat Tool', detail('Anticheat')),
      if (ranking.isNotEmpty) ('Ranking', ranking),
    ];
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
    final players = live?.players ?? const <PlayerInfo>[];
    final cells = playerCells(d?.family ?? '', players, times: _details.times);
    final buttonsTop = box.maxHeight - m.px(33);
    final checkTop = hostHasGames ? box.maxHeight - m.px(69) : buttonsTop;
    String rowText(List<String> cells) => cells.skip(1).where((x) => x.isNotEmpty).join('\t');
    // short values keep the old places: lines from 155, the label at 260, the table at 278
    final linesTop = m.px(155), linesMin = m.px(105), labelH = m.px(18), tableMin = m.px(60);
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
                padding: EdgeInsets.only(left: m.px(20)),
                alignment: Alignment.topLeft,
                child: SizedBox(
                  height: m.px(17),
                  child: Label('Players on this server:', style: t.body, color: c.textSecondary),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: m.px(20)),
                  child: _panel(
                    c,
                    m,
                    BandTable(
                      key: const ValueKey<String>('table:info-players'),
                      id: 'info-players',
                      ui: widget.ui,
                      columns: <BandColumn>[
                        BandColumn('#', lx(23), right: true),
                        // Player takes what the others leave in the table (the old window's layout)
                        BandColumn(
                          'Player',
                          math.max(lx(80), leftW - m.px(48) - lx(23) - lx(70) - lx(66) - scrollLaneOf(context)),
                        ),
                        BandColumn('Score', lx(70), right: true),
                        BandColumn('Ping', lx(66), right: true),
                      ],
                      rows: <List<(String, bool, bool)>>[
                        for (var i = 0; i < cells.length; i++)
                          <(String, bool, bool)>[
                            ('${i + 1}', false, false),
                            (cells[i].name, false, true),
                            (cells[i].score, false, false),
                            (cells[i].ping, false, false),
                          ],
                      ],
                      hint: players.isEmpty ? _details.playersHint(f.players) : null,
                      copyRow: rowText,
                      rowMenu: <(String, String Function(List<String>))>[
                        ('Copy name', (cells) => cells.length > 1 ? cells[1] : ''),
                        ('Copy row', rowText),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
    final Widget? autoRetryCheck = hostHasGames
        ? CheckLabel(
            'Auto-retry when the server is full',
            key: const ValueKey<String>('info:auto-retry'),
            checked: widget.autoRetry?.call() ?? false,
            onChanged: widget.setAutoRetry == null ? null : (v) => setState(() => widget.setAutoRetry!(v)),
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
    final minStackH = linesTop + linesMin + labelH + tableMin + m.px(hostHasGames ? 78 : 42);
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
                SizedBox(
                  height: buttonsTop - checkTop,
                  child: Padding(
                    padding: EdgeInsets.only(left: m.px(20)),
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: SizedBox(height: m.px(17), child: autoRetryCheck),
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
      final cvars = cvarRows(d?.family ?? '', live?.rules ?? const <(String, String)>[]);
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
                    (cvars[i][2], false, cvars[i][1].toLowerCase().endsWith('hostname')),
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
