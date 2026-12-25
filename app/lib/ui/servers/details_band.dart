import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/gestures.dart'
    show GestureDisposition, OneSequenceGestureRecognizer, PointerScrollEvent, kPrimaryMouseButton, kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import '../../core/band_data.dart';
import '../../core/bands.dart';
import '../../core/clipboard.dart';
import '../../core/host_bridge.dart' show RconController, RconControllerAdmin, rconJoinRowHook;
import '../../core/host_caps.dart';
import '../../core/lang.dart' show Lang, tr, trValue;
import '../../core/rows.dart';
import '../../core/servers_model.dart';
import '../../core/ui_settings.dart';
import '../../theme/theme.dart';
import '../../web/web_layout.dart';
import '../widgets/controls.dart';
import '../widgets/desktop_app.dart' show DesktopQueryHint;
import '../widgets/field.dart';
import '../widgets/kit_box.dart';
import '../widgets/menus.dart';
import '../widgets/paint.dart';
import '../widgets/scroll_lane.dart';
import 'bands.dart';
import 'lists_parts.dart' show showSkinDialog;
import 'server_list.dart';

/// The server of the details band (area 06 S13): follows the selection and tracks it while the band is open and the window
/// shown: a tick 1 s after each answer (the core's [ServerTracker], through the gate), slower when silent, the rules every 30 s.
/// Nothing while [paused] says so (Auto-retry on the same server, a game started from here runs on it).
class DetailsController extends ChangeNotifier with WidgetsBindingObserver {
  DetailsController(this.model, {this.tick = const Duration(seconds: detailsTickSeconds), this.paused, this.queries = hostHasQueries}) {
    WidgetsBinding.instance.addObserver(this);
  }

  final ServersModel model;

  /// The host sends queries of its own ([hostHasQueries]). A page does not: its rows come out of a feed.
  final bool queries;

  /// Ticks of a network without tracking (tests).
  final Duration tick;

  /// True: no query for this row now.
  final bool Function(ListRow row)? paused;
  ListRow? row;
  LiveResult? live;
  bool answered = false;

  /// The first query of the shown row has ended, answered or not (06 S9b); until then the tables say nothing.
  bool tried = false;
  bool asking = false;
  bool _polling = false;
  int _ticks = 0;
  Timer? _timer;
  bool _open = false;
  bool _shown = true;
  bool _disposed = false;
  ServerTracker? _tracker;

  static const int liveCacheCapacity = 64;
  static const Duration liveCacheTtl = Duration(seconds: 60);
  final LinkedHashMap<String, (LiveResult, Duration)> _cache = LinkedHashMap<String, (LiveResult, Duration)>();
  bool _tickSampled = false;

  void clearCache() => _cache.clear();
  void evictCache(String key) => _cache.remove(key);

  void _cachePut(String key, LiveResult res) {
    if (res.info == null) {
      return;
    }
    _cache.remove(key);
    _cache[key] = (res, model.mono());
    while (_cache.length > liveCacheCapacity) {
      _cache.remove(_cache.keys.first);
    }
  }

  LiveResult? _cacheGet(String key) {
    final hit = _cache[key];
    if (hit == null) {
      return null;
    }
    if (model.mono() - hit.$2 > liveCacheTtl) {
      _cache.remove(key);
      return null;
    }
    _cache.remove(key);
    _cache[key] = hit;
    return hit.$1;
  }

  GameDef? get game => row == null ? null : model.catalog.byName(row!.rec.game);

  /// The hint of an empty Players table; null while the first query is out (06 S9b).
  String? playersHint(int players) {
    if (!tried) {
      return null;
    }
    if (row != null && model.isWardogsRow(row!)) {
      return 'The server does not list its players.';
    }
    if (!queries) {
      return needsDesktopQueriesNote;
    }
    return playerListHint(answered: answered, players: players);
  }

  /// The hint of an empty Cvars table; null while the first query is out (06 S9b).
  String? cvarsHint() => !tried
      ? null
      : !queries && !(row != null && model.isWardogsRow(row!))
      ? needsDesktopQueriesNote
      : (!answered ? cvarHintNoAnswer : bandNoCvars);

  /// Nobody pings [r] here: a row of a page, or one of WARDOGS. Its Preview has no latency graph and no Ping line.
  bool unpinged(ListRow r) => !queries || model.isWardogsRow(r);

  /// The player times of the tracked server (S13); null without tracking.
  PlayerTimes? get times => _tracker?.times;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // minimized or hidden: no tracking (S13); a window without focus stays tracked
    final shown = state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
    if (shown != _shown) {
      _shown = shown;
      _check();
    }
  }

  bool _pinned = false;

  void _selectRow(ListRow? next) {
    _stopTracking();
    _refreshGen++;
    asking = false;
    _tickSampled = false;
    row = next;
    final inviteOnly = next != null && next.rec.host.isEmpty && next.rec.invite.isNotEmpty;
    final wardogs = next != null && model.isWardogsRow(next);
    final cached = next == null ? null : _cacheGet(next.key);
    if (inviteOnly) {
      live = cached ?? (LiveResult()..info = next.rec);
      answered = true;
      tried = !wardogs || cached != null;
    } else if (cached != null) {
      live = cached;
      answered = true;
      tried = true;
    } else {
      live = null;
      answered = false;
      tried = game == null;
    }
    _ticks = 0;
    _notify();
    if (wardogs) {
      unawaited(_fetchWardogs(next, gen: _refreshGen));
    }
  }

  Future<void> _fetchWardogs(ListRow r, {required int gen, bool forceRefresh = false}) async {
    try {
      final detail = await model.fetchWardogsDetail(r, forceRefresh: forceRefresh);
      if (_disposed || gen != _refreshGen || !identical(r, row)) {
        return;
      }
      if (detail != null) {
        final res = detail.toLiveResult()..info = r.rec;
        live = res;
        answered = true;
        _cachePut(r.key, res);
      }
    } finally {
      if (!_disposed && gen == _refreshGen && identical(r, row)) {
        tried = true;
        _notify();
      }
    }
  }

  /// A Server info window (06 S0): this row only, tracked while the window is open; the selection is not followed.
  void pin(ListRow r) {
    _pinned = true;
    if (!identical(r, row)) {
      _selectRow(r);
    }
    _open = true;
    _check();
  }

  /// Called when the selection or the band changes.
  int _refreshGen = 0;

  void follow(bool open) {
    if (_pinned) {
      return;
    }
    _open = open;
    final sel = open ? model.selected : null;
    if (!identical(sel, row)) {
      _selectRow(sel);
    }
    _check();
  }

  bool get _wanted =>
      _open && _shown && row != null && !(row!.rec.host.isEmpty && row!.rec.invite.isNotEmpty) && paused?.call(row!) != true;

  /// Starts or stops the tracking as the state asks; a check every second sees pauses begin and end.
  void _check() {
    if (_disposed) {
      return;
    }
    final r = row;
    if (!_wanted) {
      _stopTracking();
      if (r != null && _open) {
        _timer ??= Timer.periodic(const Duration(seconds: 1), (_) => _check());
      } else {
        _timer?.cancel();
        _timer = null;
      }
      return;
    }
    if (_tracker != null) {
      return;
    }
    final d = game;
    final t = d == null
        ? null
        : model.net.tracker(
            d,
            r!.rec.host,
            r.rec.port,
            r.rec.queryPort,
            onPartial: (partial) => _tookPartial(r, partial),
          );
    if (t != null) {
      _tracker = t;
      t.onPartial ??= (partial) => _tookPartial(r!, partial);
      t.onAnswer = (res, ok) => _took(r!, res, ok);
      unawaited(t.start());
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 1), (_) => _check());
      return;
    }
    // a network without tracking: the old ticks
    if (_timer == null) {
      if (model.net.canAsk(d)) {
        unawaited(refresh());
      } else {
        tried = true;
        _notify();
      }
      // without queries the row is looked up once, its feed changes every few minutes
      _timer = queries ? Timer.periodic(tick, (_) => unawaited(_tick())) : Timer.periodic(const Duration(seconds: 1), (_) => _check());
    }
  }

  void _stopTracking() {
    _tracker?.stop();
    _tracker = null;
    _timer?.cancel();
    _timer = null;
  }

  /// Zandronum answers one query per address in 10 s (06 S13a): a silent detail query within 10 s of the row's last
  /// answer shows that answer, no error and the row stays online.
  bool _reuse(ListRow r, GameDef? d) {
    // running time (05 L32a): a clock set back must not hold a detail back for the size of the correction
    final at = r.answeredMono;
    if (d == null || at == null || (model.mono() - at).inMilliseconds >= zanQuietMs) {
      return false;
    }
    if (!askedAs(model.catalog, d).any((g) => g.family == 'zandronum')) {
      return false;
    }
    live ??= LiveResult()..info = r.rec;
    answered = true;
    tried = true;
    return true;
  }

  void _tookPartial(ListRow r, LiveResult partial) {
    if (_disposed || !identical(r, row) || partial.info == null) {
      return;
    }
    final d = game;
    if (d == null) {
      return;
    }
    final prev = live;
    if (tried && prev != null) {
      if (partial.players.isEmpty && prev.players.isNotEmpty) {
        partial.players = prev.players;
      }
      if (partial.rules.isEmpty && prev.rules.isNotEmpty) {
        partial.rules = prev.rules;
      }
    }
    live = partial;
    answered = true;
    final recordPing = !_tickSampled;
    _tickSampled = true;
    r.answer(
      partial.info!.copyWith(game: d.name, rehldsWon: partial.info!.rehldsWon ?? partial.rehldsWon),
      at: model.now(),
      mono: model.mono(),
      recordPing: recordPing,
    );
    if (partial.players.isNotEmpty) {
      r.setPlayers(partial.players, reportedCount: partial.info!.players);
    }
    model.rowTouched(r);
    _notify();
  }

  void _took(ListRow r, LiveResult res, bool ok) {
    if (_disposed || !identical(r, row)) {
      return;
    }
    final alreadySampled = _tickSampled;
    _tickSampled = false;
    tried = true;
    final d = game;
    if (!ok && _reuse(r, d)) {
      _notify();
      return;
    }
    if (ok && d != null && res.info != null) {
      live = res;
      answered = true;
      _cachePut(r.key, res);
      r.answer(
        res.info!.copyWith(game: d.name, rehldsWon: res.info!.rehldsWon ?? res.rehldsWon),
        at: model.now(),
        mono: model.mono(),
        recordPing: !alreadySampled,
      );
      r.setPlayers(res.players, reportedCount: res.info!.players);
    } else {
      _cache.remove(r.key);
      if (live == null) {
        answered = false;
      }
      if (!alreadySampled) {
        r.silent(at: model.now(), mono: model.mono());
      }
    }
    model.rowTouched(r);
    _notify();
  }

  Future<void> _tick() async {
    final r = row;
    if (!_wanted || r == null || asking || _polling) {
      return;
    }
    _ticks++;
    if (fullDetailsAt(_ticks)) {
      await refresh();
    } else {
      _polling = true;
      try {
        await refreshRow(r, full: false);
      } finally {
        _polling = false;
      }
    }
  }

  /// Refresh: the full details at once (players, cvars); while tracking the next tick now, with the rules.
  Future<void> refresh() async {
    final r = row;
    final d = game;
    if (r == null || d == null) {
      return;
    }
    if (model.isWardogsRow(r)) {
      final gen = ++_refreshGen;
      asking = true;
      _notify();
      try {
        await _fetchWardogs(r, gen: gen, forceRefresh: true);
      } finally {
        if (!_disposed && gen == _refreshGen) {
          asking = false;
          _notify();
        }
      }
      return;
    }
    final t = _tracker;
    if (t != null) {
      t.now();
      return;
    }
    final gen = ++_refreshGen;
    asking = true;
    _notify();
    try {
      final res = await model.net.live(d, r.rec.host, r.rec.port, r.rec.queryPort);
      if (_disposed || gen != _refreshGen || !identical(r, row)) {
        return;
      }
      final info = res.info;
      if (info == null && _reuse(r, d)) {
        return;
      }
      tried = true;
      live = res;
      answered = info != null;
      if (info != null) {
        _cachePut(r.key, res);
        r.answer(info.copyWith(game: d.name, rehldsWon: info.rehldsWon ?? res.rehldsWon), at: model.now(), mono: model.mono());
        r.setPlayers(res.players, reportedCount: info.players);
      } else {
        _cache.remove(r.key);
        r.silent(at: model.now(), mono: model.mono());
      }
      model.touched();
    } on Object {
      if (_disposed || gen != _refreshGen || !identical(r, row)) {
        return;
      }
      tried = true;
      // without queries the feed failed, not the server: its row stays as it was
      if (!_reuse(r, d) && queries) {
        r.silent(at: model.now(), mono: model.mono());
      }
    } finally {
      if (!_disposed && gen == _refreshGen) {
        asking = false;
        _notify();
      }
    }
  }

  /// Another part asked the row's server (Auto-retry): its detail shows here without a query of its own.
  void took(ListRow r, LiveResult res) {
    if (!identical(r, row) || res.info == null) {
      return;
    }
    tried = true;
    live = res;
    answered = true;
    _cachePut(r.key, res);
    r.setPlayers(res.players, reportedCount: res.info?.players ?? -1);
    _notify();
  }

  /// A status query of one row (graph, Refresh server of the row menu).
  Future<void> refreshRow(ListRow r, {bool full = true}) async {
    if (full && identical(r, row)) {
      return refresh();
    }
    if (model.isWardogsRow(r)) {
      await model.fetchWardogsDetail(r, forceRefresh: true);
      _notify();
      return;
    }
    final d = model.catalog.byName(r.rec.game);
    try {
      final f = await model.net.probe(d, r.rec.host, r.rec.port, r.rec.queryPort);
      if (_disposed) {
        return;
      }
      if (f != null) {
        r.answer(f.copyWith(game: d?.name ?? f.game), at: model.now(), mono: model.mono());
      } else {
        r.silent(at: model.now(), mono: model.mono());
      }
    } on Object {
      if (_disposed) {
        return;
      }
      r.silent(at: model.now(), mono: model.mono());
    }
    model.touched();
    _notify();
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _stopTracking();
    super.dispose();
  }
}

/// The collapsed Preview band (06 S0b): its tab at the list foot, the off state of the Preview button (design window-02).
class PreviewTab extends StatelessWidget {
  const PreviewTab({super.key, required this.onOpen});

  final VoidCallback onOpen;

  /// How high the tab stands over the list's foot (05 L34b).
  static double heightOf(BuildContext context) => RehlswTheme.metricsOf(context).heightInfoTab;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    return Interactive(
      key: const ValueKey<String>('info-tab'),
      onTap: onOpen,
      builder: (context, s) {
        final fg = switch (s) {
          Pointer.rest => c.toggleOffText,
          Pointer.hover => c.textSecondary,
          Pointer.pressed => c.text,
        };
        return Container(
          constraints: BoxConstraints(minWidth: m.px(100)),
          height: m.heightInfoTab,
          padding: EdgeInsets.only(left: m.px(4), right: m.px(8)),
          decoration: BoxDecoration(
            color: switch (s) {
              Pointer.rest => c.toggleOff,
              Pointer.hover => c.toggleOffHover,
              Pointer.pressed => c.toggleOffPressed,
            },
            borderRadius: BorderRadius.only(topRight: Radius.circular(m.px(4))),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: EdgeInsets.only(top: m.px(1)),
                child: SkinIcon(RehlswIcon.chevronUp, color: fg),
              ),
              SizedBox(width: m.px(2)),
              Padding(
                padding: EdgeInsets.only(top: m.px(1)),
                child: Label('Preview', style: t.secondary, color: fg),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Preview band (06 S0, S0b): splitter and header (toggle, Live mark), info column (name link, ping graph,
/// ping line, Game, Players, Map, Limits, Version, AddOns, Anticheat), Players and Cvars panels with column grips, Refresh.
class DetailsBand extends StatelessWidget {
  const DetailsBand({
    super.key,
    required this.controller,
    required this.ui,
    required this.height,
    required this.onResize,
    this.onResizeEnd,
    required this.onCollapse,
    this.onJoin,
    this.rcon,
  });

  final DetailsController controller;
  final UiSettings ui;
  final double height;
  final ValueChanged<double> onResize;
  final VoidCallback? onResizeEnd;
  final VoidCallback onCollapse;

  /// Join of the quick actions (06 S12), as a double click on the row.
  final void Function(ListRow row)? onJoin;

  /// Optional explicit [RconController] (defaults to active controller for the selected server).
  final RconController? rcon;

  @override
  Widget build(BuildContext context) {
    if (onJoin != null) {
      rconJoinRowHook = (dynamic row) {
        if (row is ListRow) {
          onJoin!(row);
        }
      };
    }
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    return Container(
      key: const ValueKey<String>('details-band'),
      height: height,
      // one step lighter than the list (sidebar grey), so the band does not sink into the list
      color: c.sidebar,
      child: ListenableBuilder(
        listenable: Listenable.merge(<Listenable>[controller, ui, if (rcon != null) rcon! else RconController.activeChanges]),
        builder: (context, _) {
          final r = controller.row;
          final live = r != null && (controller.queries || controller.model.isWardogsRow(r));
          Widget header({bool iconOnly = false}) => Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              BandToggle('Preview', key: const ValueKey<String>('details:toggle'), onTap: onCollapse),
              if (r != null) ...<Widget>[
                SizedBox(width: m.px(6)),
                // rows out of a feed are minutes old
                if (live) ...<Widget>[
                  StatusDot(controller.answered ? c.pingGood : c.offline, key: const ValueKey<String>('details:live')),
                  SizedBox(width: m.px(4)),
                  Label('Live', style: t.secondary, color: c.textMuted),
                  SizedBox(width: m.px(10)),
                ],
                // next to Live, not alone in the corner
                SkinButton(
                  key: const ValueKey<String>('details:refresh'),
                  label: 'Refresh',
                  icon: RehlswIcon.refresh,
                  height: 20,
                  iconOnly: iconOnly,
                  onTap: () => unawaited(controller.refresh()),
                ),
              ],
            ],
          );
          return Stack(
            children: <Widget>[
              if (r == null) ...<Widget>[
                Positioned(left: m.px(4), top: m.px(6), child: header()),
                Positioned(
                  left: m.px(12),
                  top: m.px(36),
                  child: Label('Choose a server in the list.', style: t.body, color: c.textMuted),
                ),
              ] else
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  bottom: 0,
                  child: DetailsBody(
                    controller: controller,
                    ui: ui,
                    onJoin: onJoin,
                    rcon: rcon,
                    header: FitFirst(key: ValueKey<Object>((live, Lang.changes.value)), wide: header(), narrow: header(iconOnly: true)),
                  ),
                ),
              Positioned(
                left: 0,
                right: 0,
                top: 0,
                child: BandSplitter(onDrag: onResize, onEnd: onResizeEnd),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// The answers a ping graph [width] wide shows for [r]. Nobody pings a WARDOGS row or any row of a browser: the zeros
/// such a row carries are no lost answers, its graph stays empty.
List<int> shownPings(ServersModel model, ListRow r, double width, {bool queries = hostHasQueries}) =>
    queries && !model.isWardogsRow(r) ? visiblePings(r.pings, width) : const <int>[];

/// The band content (06 S0): info column, Players and Cvars with their grips; the band and the Server info window.
/// The Game row of the band (06 S0): "Game - mod" when the server runs a mod (the Mod line, else the Mode line, else the
/// row's mode), named by the mod table; the game's own folder is no mod.
String bandGameText(Catalog c, GameDef? d, String game, String mod, String mode, String rowMode) {
  if (d?.key == 'wardogs') return game;
  final raw = mod.isNotEmpty ? mod : (mode.isNotEmpty ? mode : rowMode);
  final jt = JoinTemplates(c);
  if (raw.isEmpty || jt.isBaseFolder(d, raw)) return game;
  final sub = jt.modNameFor(d, raw);
  return sub.isEmpty || game.toLowerCase().contains(sub.toLowerCase()) ? game : '$game - $sub';
}

class DetailsBody extends StatefulWidget {
  const DetailsBody({super.key, required this.controller, required this.ui, this.onJoin, this.rcon, this.header});

  final DetailsController controller;
  final UiSettings ui;

  /// With it the info column ends with the quick actions Join, Copy address, Favorite (06 S12).
  final void Function(ListRow row)? onJoin;

  /// Optional explicit [RconController] for inline CVAR editing and RCON players fallback.
  final RconController? rcon;

  /// The band's header over the info column: never wider than it, so it ends before the Players panel.
  final Widget? header;

  @override
  State<DetailsBody> createState() => _BodyState();
}

class _BodyState extends State<DetailsBody> {
  // Raw widths while a grip is dragged.
  double? _dragInfo, _dragPlayers;
  String _lastRulesSig = '';
  int _compactTab = 0;

  UiSettings get _ui => widget.ui;

  RconController? _activeRconFor(ListRow r) {
    final candidate = widget.rcon ?? RconController.controllerFor(r.key);
    if (candidate != null && candidate.connected && candidate.row?.key == r.key) {
      return candidate;
    }
    return null;
  }

  void _editCvar(RconController rcon, String name, String currentValue) {
    final ctl = TextEditingController(text: currentValue);
    showSkinDialog(
      context,
      title: 'Change CVAR value',
      width: 400,
      onClosed: ctl.dispose,
      body: (ctx, close) {
        final c = RehlswTheme.of(ctx);
        final m = RehlswTheme.metricsOf(ctx);
        final t = RehlswTheme.textOf(ctx);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Label(name, key: const ValueKey<String>('cvar-edit:name'), style: t.bodyBold, color: c.text, raw: true),
            SizedBox(height: m.px(6)),
            SkinField(
              key: const ValueKey<String>('cvar-edit:value'),
              controller: ctl,
              autofocus: true,
              maxLength: 256,
              onSubmitted: (v) {
                close();
                unawaited(_applyCvar(rcon, name, v));
              },
            ),
          ],
        );
      },
      submit: (close) {
        final v = ctl.text;
        close();
        unawaited(_applyCvar(rcon, name, v));
      },
      buttons: const <(String, bool, VoidCallback?)>[
        ('Save', true, null),
        ('Cancel', false, null),
      ],
    );
  }

  Future<void> _applyCvar(RconController rcon, String name, String value) async {
    final ok = await rcon.setCvar(name, value);
    if (ok && mounted) {
      await widget.controller.refresh();
    }
  }

  /// Server meta rows appended to the Cvars table when present on the server (`gamedir`, `steamid`, `game_id`).
  static List<(String, String)> _metaCvarRows(ListRow r, LiveResult? live, List<List<String>> realCvars) {
    final existing = <String>{for (final cv in realCvars) cv[1].toLowerCase()};
    final f = r.rec;
    final info = live?.info;
    final gamedir = (info?.folder ?? '').isNotEmpty
        ? info!.folder
        : (f.folder.isNotEmpty ? f.folder : (f.raw?['gamedir'] ?? ''));
    final steamid = info?.raw?['steamid'] ?? f.raw?['steamid'] ?? '';
    final appId = f.appId > 0 ? f.appId : (info?.appId ?? 0);
    final gameId = appId > 0 ? '$appId' : (info?.raw?['game_id'] ?? f.raw?['game_id'] ?? '');
    return <(String, String)>[
      if (gamedir.isNotEmpty && !existing.contains('gamedir')) ('gamedir', gamedir),
      if (steamid.isNotEmpty && !existing.contains('steamid')) ('steamid', steamid),
      if (gameId.isNotEmpty && !existing.contains('game_id')) ('game_id', gameId),
    ];
  }

  static const List<String> _infoKeys = <String>['Game', 'Players', 'Map', 'Limits', 'Version', 'Clients', 'AddOns', 'Mutators', 'Anticheat', 'Ranking'];

  Object? _keyWidthFor;
  double _keyWidthNow = 0;

  /// Width of the longest name of an info row in the language in use, the same for every server.
  double _keyWidth(TextStyle style) {
    final key = (style, Lang.changes.value, PixelFont.smooth);
    if (_keyWidthFor != key) {
      _keyWidthFor = key;
      _keyWidthNow = 0;
      for (final k in _infoKeys) {
        final tp = TextPainter(
          text: TextSpan(text: tr(k), style: PixelFont.resolve(style)),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout();
        _keyWidthNow = math.max(_keyWidthNow, tp.width.ceilToDouble());
        tp.dispose();
      }
    }
    return _keyWidthNow;
  }

  void _panelMenu(Offset at) {
    final p = _ui.playersPanel, cv = _ui.cvarsPanel;
    showMenuAt(context, at, <MenuEntry>[
      MenuEntry('Players', key: const ValueKey<String>('panel:Players'), checked: p, enabled: !p || cv, onTap: () => _ui.setPlayersPanel(!p)),
      MenuEntry('Cvars', key: const ValueKey<String>('panel:Cvars'), checked: cv, enabled: !cv || p, onTap: () => _ui.setCvarsPanel(!cv)),
    ], minWidth: 150);
  }

  /// 06 S12: Connect, Copy IP address and Favorite at the foot of the info column; [starOnly] is the short form of 06 S12a.
  Widget quickActions(ListRow r, RehlswMetrics m, {required bool starOnly}) {
    final model = widget.controller.model;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        SkinButton(
          key: const ValueKey<String>('details:join'),
          label: 'Connect',
          icon: RehlswIcon.connect,
          kind: ButtonKind.primary,
          height: 22,
          onTap: () => widget.onJoin!(r),
        ),
        SizedBox(width: m.px(6)),
        SkinButton(
          key: const ValueKey<String>('details:copy'),
          // the code is what the game asks for: the address of such a row is no IP address
          label: model.isWardogsRow(r) ? 'Copy join code' : 'Copy IP address',
          height: 22,
          onTap: () async {
            if (await copyText(r.address) && mounted) {
              model
                ..note = 'Copied ${r.address}'
                ..touched();
            }
          },
        ),
        SizedBox(width: m.px(6)),
        SkinButton(
          key: const ValueKey<String>('details:favorite'),
          label: 'Favorite',
          icon: model.isFavorite(r) ? RehlswIcon.star : RehlswIcon.starOutline,
          height: 22,
          iconOnly: starOnly,
          onTap: () => setState(() => model.toggleFavorite(r)),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final controller = widget.controller;
    final r = controller.row!;
    final d = controller.game;
    final live = controller.live;
    final f = r.rec;
    final family = d?.family ?? '';
    final details = d != null && live != null && live.info != null
        ? detailLines(controller.model.catalog, d, live)
        : (r.asked && r.online ? baselineDetailLines(controller.model.catalog, d, f) : const <(String, String)>[]);
    String? detail(String k) => details.where((x) => x.$1 == k).map((x) => x.$2).firstOrNull;
    final rwBaseGame = (live?.rehldsWon ?? f.rehldsWon)?.baseVersionNormalized ?? '';
    final game = rwBaseGame.isNotEmpty
        ? rwBaseGame
        : bandGameText(controller.model.catalog, d, controller.model.gameCellOf(r), detail('Mod') ?? (d?.family == 'q3' ? f.folder : ''), detail('Mode') ?? '', f.mode);
    final rows = <(String, Widget)>[];
    final ls = RehlswTheme.listScaleOf(context);
    double lx(double v) => (m.px(v) * ls).roundToDouble();
    final iconTop = ((m.rowList - 16) / 2).clamp(0.0, 8.0);
    // Same list text size as the rest of the app; scales with size preset and zoom.
    final valueStyle = t.list;
    // the server's data: only our own fixed words translated (13 S65)
    Widget value(String s) => PText(trValue(s), raw: true, style: valueStyle.copyWith(color: c.text), softWrap: true);
    rows
      ..add((
        'Game',
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Padding(
              padding: EdgeInsets.only(top: iconTop),
              child: GameIcon(controller.model.iconOfRow(r)),
            ),
            SizedBox(width: lx(5)),
            Flexible(child: value(game)),
          ],
        ),
      ))
      ..add((
        'Players',
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Flexible(child: value(r.row.playersWithQueue)),
            if (f.password) ...<Widget>[
              SizedBox(width: lx(5)),
              Padding(
                padding: EdgeInsets.only(top: iconTop),
                child: SkinIcon(RehlswIcon.lock, key: const ValueKey<String>('details:lock'), color: c.textMuted),
              ),
            ],
          ],
        ),
      ));
    if (f.map.isNotEmpty) {
      rows.add(('Map', value(f.map)));
    }
    for (final k in const ['Limits', 'Version', 'Clients', 'AddOns', 'Mutators', 'Anticheat']) {
      final v = detail(k) ?? (k == 'Version' ? detail('Server version') : null);
      if (v != null && v.isNotEmpty) {
        rows.add((k, value(v)));
      }
    }
    if (d != null && live != null && live.info != null) {
      final rank = rankingOf(controller.model.catalog, d, live);
      if (rank.isNotEmpty) {
        rows.add(('Ranking', value(rank)));
      }
    }
    final keyW = _keyWidth(t.list).clamp(lx(72), lx(112));
    final players = live?.players ?? const <PlayerInfo>[];
    final activeRcon = _activeRconFor(r);
    final useRconPlayers = players.isEmpty && activeRcon != null && activeRcon.players.isNotEmpty;
    final cells = playerCells(family, players, times: controller.times);
    final withPing = pingColumn(family, players);
    // 06 S8: Team and Deaths only when the server sends them, the team line over the table
    final withTeam = teamColumn(cells), withDeaths = deathsColumn(cells);
    String trTeam(String name) => switch (name) {
      'Red' || 'Blue' || 'Green' || 'Gold' => tr(name),
      _ => name,
    };
    final teams = teamLine(cells, trTeam: trTeam);
    // 06 S8a: an empty list (no answer, players not listed) is no sign of anyone connecting
    final connecting = players.isEmpty ? '' : connectingText(f.players, f.bots, players.length);
    final rawRules = live?.rules ?? const <(String, String)>[];
    if (activeRcon != null && rawRules.isNotEmpty) {
      final sig = '${r.key}:${rawRules.length}:${Object.hashAll(rawRules)}';
      if (sig != _lastRulesSig) {
        _lastRulesSig = sig;
        final map = <String, String>{for (final kv in rawRules) kv.$1: kv.$2};
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            activeRcon.updateServerRules(r.key, map);
          }
        });
      }
    }
    final cvars = cvarRows(family, rawRules);
    final metaRows = _metaCvarRows(r, live, cvars);
    final showMeta = cvars.isNotEmpty && metaRows.isNotEmpty;
    final totalCvarCount = cvars.length + (showMeta ? metaRows.length : 0);
    final metaNames = <String>{for (final mr in metaRows) mr.$1};
    final wardogs = controller.model.isWardogsRow(r);
    // a page asked no server for its cvars: no count of them there
    final cvarsSub = totalCvarCount > 0
        ? counted(totalCvarCount, 'cvar')
        : (controller.tried && controller.answered && (controller.queries || wardogs) ? '0 cvars' : '');
    final withPingLine = !controller.unpinged(r);
    final playersHead = useRconPlayers
        ? tr('${counted(activeRcon.players.length, 'player')} (RCON)')
        : <String>[
            // design rules T6: "12 + 1 bot", "1 player"
            if (r.asked)
              f.bots > 0
                  ? tr('${r.humans} + ${counted(f.bots, 'bot')}')
                  : (f.players == 1 ? tr('1 player') : '${r.humans}'),
            if (connecting.isNotEmpty) tr(connecting.replaceAll(RegExp(r' (are|is) connecting'), ' connecting')),
          ].join(', ');
    return LayoutBuilder(
      builder: (context, box) {
        final showP = _ui.playersPanel, showC = _ui.cvarsPanel;
        final isCompact = WebLayoutScope.maybeOf(context)?.isCompact == true;
        if (isCompact && box.maxWidth < 860) {
          final hasRight = showP || showC;
          final infoW = hasRight ? math.min(250.0, math.max(180.0, box.maxWidth * 0.38)) : box.maxWidth;
          final compactKeyW = math.min(keyW, lx(76));
          final pings = shownPings(controller.model, r, infoW - m.px(16), queries: controller.queries);
          final playersActive = showP && (_compactTab == 0 || !showC);
          Widget tabBtn(String title, String sub, bool active, VoidCallback onTap, {required Key key, bool rawSub = false}) =>
              Expanded(
                child: Interactive(
                  key: key,
                  onTap: onTap,
                  builder: (context, s) => Container(
                    height: m.px(28),
                    padding: EdgeInsets.symmetric(horizontal: m.px(8)),
                    alignment: Alignment.centerLeft,
                    decoration: BoxDecoration(
                      color: s == Pointer.hover ? c.hover : null,
                      border: Border(
                        bottom: BorderSide(color: active ? c.indicator : c.separator, width: active ? 2 : 1),
                      ),
                    ),
                    child: Row(
                      children: <Widget>[
                        Label(title, style: active ? t.bodyBold : t.body, color: active ? c.text : c.textSecondary, ellipsis: true),
                        if (sub.isNotEmpty) ...<Widget>[
                          SizedBox(width: m.px(5)),
                          Flexible(
                            child: Label(sub, style: t.secondary, color: c.textMuted, ellipsis: true, raw: rawSub),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              );
          final playersWidget = BandTable(
            key: const ValueKey<String>('table:players'),
            id: 'players',
            ui: _ui,
            columns: useRconPlayers
                ? <BandColumn>[
                    BandColumn('Name', lx(140), fitMax: lx(240)),
                    BandColumn('ID', lx(120)),
                    BandColumn('Ping', lx(44), right: true),
                  ]
                : <BandColumn>[
                    BandColumn('Name', lx(140), fitMax: lx(240)),
                    if (withTeam) BandColumn('Team', lx(54)),
                    BandColumn('Score', lx(52), right: true, sorted: true),
                    if (withDeaths) BandColumn('Deaths', lx(50), right: true),
                    BandColumn('Time', lx(58), right: true, tip: timeTip),
                    if (withPing) BandColumn('Ping', lx(44), right: true),
                  ],
            rows: useRconPlayers
                ? <List<(String, bool, bool)>>[
                    for (final rp in activeRcon.players)
                      <(String, bool, bool)>[(rp.name, false, true), (rp.id, false, false), (rp.ping, false, false)],
                  ]
                : <List<(String, bool, bool)>>[
                    for (final p in cells)
                      <(String, bool, bool)>[
                        (p.name, false, true),
                        if (withTeam) (p.team, false, false),
                        (p.score, false, false),
                        if (withDeaths) (p.deaths, false, false),
                        (p.time, p.estimated, false),
                        if (withPing) (p.ping, false, false),
                      ],
                  ],
            hint: !useRconPlayers && players.isEmpty ? controller.playersHint(f.players) : null,
            copyRow: playerRowText,
            rowMenu: const <(String, String Function(List<String>))>[('Copy name', playerName), ('Copy row', playerRowText)],
            onPanelMenu: _panelMenu,
          );
          final cvarsWidget = BandTable(
            key: const ValueKey<String>('table:cvars'),
            id: 'cvars',
            ui: _ui,
            columns: <BandColumn>[
              BandColumn('Name', lx(120)),
              BandColumn('Value', lx(110), fitMax: lx(360), fill: true),
            ],
            rows: <List<(String, bool, bool)>>[
              for (final cv in cvars) <(String, bool, bool)>[(cv[1], false, false), (cv[2], false, cv[1].toLowerCase().endsWith('hostname'))],
              if (showMeta)
                for (final mr in metaRows) <(String, bool, bool)>[(mr.$1, true, false), (mr.$2, true, false)],
            ],
            hint: totalCvarCount == 0 ? controller.cvarsHint() : null,
            copyRow: cvarRowText,
            extraRowMenu: activeRcon == null
                ? null
                : (selectedRows) {
                    final one = selectedRows.length == 1 ? selectedRows.first : null;
                    final editable = one != null && one.length >= 2 && !metaNames.contains(one[0]);
                    return <MenuEntry>[
                      MenuEntry(
                        'Change value...',
                        key: const ValueKey<String>('band-menu:cvars:Change value...'),
                        enabled: editable && !activeRcon.busy,
                        onTap: !editable ? null : () => _editCvar(activeRcon, one[0], one[1]),
                      ),
                    ];
                  },
            rowMenu: const <(String, String Function(List<String>))>[
              ('Copy name', playerName),
              ('Copy value', cvarValue),
              ('Copy name and value', cvarRowText),
            ],
            onPanelMenu: _panelMenu,
          );
          final infoWidget = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (widget.header != null)
                Padding(
                  padding: EdgeInsets.fromLTRB(m.px(4), m.px(6), m.px(6), m.px(4)),
                  child: widget.header!,
                )
              else
                SizedBox(height: m.px(8)),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: m.px(10)),
                  child: InfoText(
                    key: const ValueKey<String>('details:info'),
                    resetToken: r.key,
                    child: ScrollLane(
                      builder: (context, ctl) => SingleChildScrollView(
                        controller: ctl,
                        physics: const ClampingScrollPhysics(),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            SizedBox(
                              height: lx(24),
                              child: BandTitle(name: r.row.name),
                            ),
                            if (withPingLine) ...<Widget>[
                              BandGraph(pings: pings, width: math.max(80, infoW - m.px(24)), height: m.heightPingGraphBand),
                              SizedBox(height: lx(4)),
                              Row(
                                children: <Widget>[
                                  Label('Ping:', style: t.list, color: c.textMuted),
                                  SizedBox(width: lx(4)),
                                  Flexible(
                                    child: Label(
                                      pingLine(pings),
                                      key: const ValueKey<String>('details:ping'),
                                      style: t.list,
                                      color: c.textSecondary,
                                      ellipsis: true,
                                    ),
                                  ),
                                ],
                              ),
                              SizedBox(height: lx(6)),
                            ],
                            for (final (k, v) in rows)
                              ConstrainedBox(
                                constraints: BoxConstraints(minHeight: m.rowInfo),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    SizedBox(
                                      width: compactKeyW,
                                      child: PText(
                                        k,
                                        textAlign: TextAlign.right,
                                        maxLines: 1,
                                        style: t.list.copyWith(color: c.textMuted),
                                      ),
                                    ),
                                    SizedBox(width: lx(6)),
                                    Expanded(child: v),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (widget.onJoin != null)
                Padding(
                  padding: EdgeInsets.fromLTRB(m.px(10), m.px(4), m.px(8), m.px(8)),
                  child: SizedBox(
                    height: m.px(22),
                    child: FitFirst(
                      key: ValueKey<Object>((controller.model.isWardogsRow(r), Lang.changes.value)),
                      wide: quickActions(r, m, starOnly: false),
                      narrow: quickActions(r, m, starOnly: true),
                    ),
                  ),
                ),
            ],
          );
          return Row(
            key: const ValueKey<String>('details:two-pane'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (hasRight) SizedBox(width: infoW, child: infoWidget) else Expanded(child: infoWidget),
              if (hasRight) ...<Widget>[
                SizedBox(width: 1, child: ColoredBox(color: c.separator)),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          if (showP)
                            tabBtn(
                              'Players',
                              <String>[playersHead, teams].where((x) => x.isNotEmpty).join('   '),
                              playersActive,
                              () => setState(() => _compactTab = 0),
                              key: const ValueKey<String>('details:compact-tab-players'),
                              rawSub: true,
                            ),
                          if (showC)
                            tabBtn(
                              'Cvars',
                              cvarsSub,
                              !playersActive,
                              () => setState(() => _compactTab = 1),
                              key: const ValueKey<String>('details:compact-tab-cvars'),
                            ),
                        ],
                      ),
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(m.px(6), m.px(4), m.px(8), m.px(8)),
                          child: Stack(
                            children: <Widget>[
                              const Positioned.fill(child: BandWell()),
                              Positioned.fill(
                                child: Padding(
                                  padding: EdgeInsets.symmetric(horizontal: BandWell.insetOf(context), vertical: 1),
                                  child: playersActive ? playersWidget : cvarsWidget,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          );
        }
        final gap = lx(18);
        final w = box.maxWidth - m.px(12) - m.px(8);
        final cols = bandColumns(
          w,
          players: showP,
          cvars: showC,
          info: _dragInfo ?? _ui.bandColumns['info'],
          playersW: _dragPlayers ?? _ui.bandColumns['players'],
          gap: gap,
          infoDesign: lx(316),
          playersDesign: lx(300),
          infoMin: (m.sizeBandInfoMin * ls).roundToDouble(),
          playersMin: (m.sizeBandPlayersMin * ls).roundToDouble(),
          cvarsMin: (m.sizeBandCvarsMin * ls).roundToDouble(),
          // not wider than its graph (06 S10, 360 at most) unless dragged; no empty gap beside it
          infoMax: bandGraphWidth(double.infinity),
        );
        final pings = shownPings(controller.model, r, cols.info, queries: controller.queries);
        final x0 = m.px(12);
        final px = x0 + cols.info + gap;
        final cx = (showP ? px + cols.players + gap : px);
        final tableTop = m.px(32);
        final actionsH = m.px(34);
        final tableH = math.max(0.0, box.maxHeight - tableTop - m.px(36));
        Widget grip(double x, ValueChanged<double> drag, VoidCallback end) => Positioned(
          left: x - m.px(9) - 3,
          top: 3,
          bottom: 0,
          child: ColumnGrip(onDrag: drag, onEnd: end),
        );
        Widget panelHead(String title, String sub, double left, double width, {bool rawSub = false}) => Positioned(
          left: left,
          top: m.px(7),
          width: width,
          height: m.px(20),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onSecondaryTapDown: (e) => _panelMenu(e.globalPosition),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                // 13 S34a: in a panel squeezed by the text step the title ends with "..."
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: math.max(0.0, width - m.px(6))),
                  child: Label(title, style: t.bodyBold, color: c.text, ellipsis: true),
                ),
                SizedBox(width: math.min(m.px(6), math.max(0.0, width))),
                Flexible(
                  child: Padding(
                    padding: EdgeInsets.only(top: m.px(1)),
                    child: Label(sub, style: t.secondary, color: c.textMuted, ellipsis: true, raw: rawSub),
                  ),
                ),
              ],
            ),
          ),
        );
        final infoBottom = widget.onJoin == null ? m.px(4) : m.px(4) + actionsH;
        final rawInfoH = math.max(0.0, box.maxHeight - m.px(34) - infoBottom);
        // the name, then graph and Ping line where the row is pinged
        final infoHeaderH = lx(26) + (withPingLine ? m.heightPingGraphBand + lx(4) + m.rowInfo + lx(9) : 0);
        final extraInfoRows = rawInfoH - infoHeaderH;
        // Snap the info scroll viewport to whole row heights so narrow windows never leave a 1 px clipped line sliver.
        final snappedInfoH = extraInfoRows >= m.rowInfo
            ? infoHeaderH + (extraInfoRows / m.rowInfo).floor() * m.rowInfo
            : rawInfoH;
        return Stack(
          children: <Widget>[
            if (widget.header != null)
              Positioned(left: m.px(4), top: m.px(6), width: cols.info + m.px(8), child: widget.header!),
            // Info column: name link, ping graph, ping line, label and value rows; scrolls when the band is low.
            Positioned(
              left: x0,
              top: m.px(34),
              width: cols.info,
              height: snappedInfoH,
              child: InfoText(
                key: const ValueKey<String>('details:info'),
                resetToken: r.key,
                child: ScrollLane(
                  builder: (context, ctl) => SingleChildScrollView(
                    controller: ctl,
                    physics: const ClampingScrollPhysics(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        SizedBox(
                          height: lx(26),
                          child: Container(
                            alignment: Alignment.topLeft,
                            padding: EdgeInsets.only(top: m.px(1)),
                            // 06 S0: title style, no underline, one line with "...", the full name as tooltip
                            child: BandTitle(name: r.row.name),
                          ),
                        ),
                        if (withPingLine) ...<Widget>[
                          // S10: 3 px pitch, one bar a second, at most 360 px, left aligned under the name
                          BandGraph(pings: pings, width: bandGraphWidth(cols.info), height: m.heightPingGraphBand),
                          SizedBox(height: lx(4)),
                          ConstrainedBox(
                            constraints: BoxConstraints(minHeight: m.rowInfo),
                            child: Row(
                              children: <Widget>[
                                Label('Ping:', style: t.list, color: c.textMuted),
                                SizedBox(width: lx(5)),
                                Flexible(
                                  child: Label(
                                    pingLine(pings),
                                    key: const ValueKey<String>('details:ping'),
                                    style: t.list,
                                    color: c.textSecondary,
                                    ellipsis: true,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          SizedBox(height: lx(9)),
                        ],
                        for (final (k, v) in rows)
                          ConstrainedBox(
                            constraints: BoxConstraints(minHeight: m.rowInfo),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                SizedBox(
                                  width: keyW,
                                  child: Padding(
                                    padding: EdgeInsets.only(top: m.px(1)),
                                    child: PText(
                                      k,
                                      textAlign: TextAlign.right,
                                      maxLines: 1,
                                      style: t.list.copyWith(color: c.textMuted),
                                    ),
                                  ),
                                ),
                                SizedBox(width: lx(8)),
                                Expanded(
                                  child: Padding(
                                    padding: EdgeInsets.only(top: m.px(1)),
                                    child: v,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // 06 S12: quick actions at the foot of the info column
            if (widget.onJoin != null)
              Positioned(
                left: x0,
                width: cols.info,
                bottom: m.px(8),
                height: m.px(22),
                // 06 S12a: where the names do not fit, Favorite shows its star only (its name as the tip)
                child: FitFirst(
                  // another name on the copy button measures again
                  key: ValueKey<Object>((controller.model.isWardogsRow(r), Lang.changes.value)),
                  wide: quickActions(r, m, starOnly: false),
                  narrow: quickActions(r, m, starOnly: true),
                ),
              ),
            if (showP && cols.players > 2 * BandWell.insetOf(context)) ...<Widget>[
              panelHead('Players', <String>[playersHead, teams].where((x) => x.isNotEmpty).join('   '), px, cols.players, rawSub: true),
              // the table sits in a sunken well with the list background
              Positioned(left: px, top: tableTop, width: cols.players, height: tableH, child: const BandWell()),
              Positioned(
                left: px + BandWell.insetOf(context),
                top: tableTop + 1,
                width: cols.players - 2 * BandWell.insetOf(context),
                height: math.max(0.0, tableH - 2),
                child: BandTable(
                  key: const ValueKey<String>('table:players'),
                  id: 'players',
                  ui: _ui,
                  columns: useRconPlayers
                      ? <BandColumn>[
                          BandColumn('Name', lx(140), fitMax: lx(240)),
                          BandColumn('ID', lx(140)),
                          BandColumn('Ping', lx(44), right: true),
                        ]
                      : <BandColumn>[
                          BandColumn('Name', lx(160), fitMax: lx(260)),
                          if (withTeam) BandColumn('Team', lx(58)),
                          BandColumn('Score', lx(56), right: true, sorted: true),
                          if (withDeaths) BandColumn('Deaths', lx(54), right: true),
                          BandColumn('Time', lx(62), right: true, tip: timeTip),
                          if (withPing) BandColumn('Ping', lx(46), right: true),
                        ],
                  rows: useRconPlayers
                      ? <List<(String, bool, bool)>>[
                          for (final rp in activeRcon.players)
                            <(String, bool, bool)>[
                              (rp.name, false, true),
                              (rp.id, false, false),
                              (rp.ping, false, false),
                            ],
                        ]
                      : <List<(String, bool, bool)>>[
                          for (final p in cells)
                            <(String, bool, bool)>[
                              (p.name, false, true),
                              if (withTeam) (p.team, false, false),
                              (p.score, false, false),
                              if (withDeaths) (p.deaths, false, false),
                              (p.time, p.estimated, false),
                              if (withPing) (p.ping, false, false),
                            ],
                        ],
                  hint: !useRconPlayers && players.isEmpty ? controller.playersHint(f.players) : null,
                  copyRow: playerRowText,
                  rowMenu: const <(String, String Function(List<String>))>[('Copy name', playerName), ('Copy row', playerRowText)],
                  onPanelMenu: _panelMenu,
                ),
              ),
            ],
            if (showC && cols.cvars > 2 * BandWell.insetOf(context)) ...<Widget>[
              panelHead('Cvars', cvarsSub, cx, cols.cvars),
              // the table sits in a sunken well with the list background
              Positioned(left: cx, top: tableTop, width: cols.cvars, height: tableH, child: const BandWell()),
              Positioned(
                left: cx + BandWell.insetOf(context),
                top: tableTop + 1,
                width: cols.cvars - 2 * BandWell.insetOf(context),
                height: math.max(0.0, tableH - 2),
                child: BandTable(
                  key: const ValueKey<String>('table:cvars'),
                  id: 'cvars',
                  ui: _ui,
                  columns: <BandColumn>[
                    BandColumn('Name', lx(130)),
                    BandColumn('Value', lx(120), fitMax: lx(420), fill: true),
                  ],
                  rows: <List<(String, bool, bool)>>[
                    // the server name keeps its colours (design: Q3 red)
                    for (final cv in cvars) <(String, bool, bool)>[(cv[1], false, false), (cv[2], false, cv[1].toLowerCase().endsWith('hostname'))],
                    if (showMeta)
                      for (final mr in metaRows) <(String, bool, bool)>[(mr.$1, true, false), (mr.$2, true, false)],
                  ],
                  // S9: one centred dim line in the band
                  hint: totalCvarCount == 0 ? controller.cvarsHint() : null,
                  copyRow: cvarRowText,
                  extraRowMenu: activeRcon == null
                      ? null
                      : (selectedRows) {
                          final one = selectedRows.length == 1 ? selectedRows.first : null;
                          final editable = one != null && one.length >= 2 && !metaNames.contains(one[0]);
                          return <MenuEntry>[
                            MenuEntry(
                              'Change value...',
                              key: const ValueKey<String>('band-menu:cvars:Change value...'),
                              enabled: editable && !activeRcon.busy,
                              onTap: !editable ? null : () => _editCvar(activeRcon, one[0], one[1]),
                            ),
                          ];
                        },
                  rowMenu: const <(String, String Function(List<String>))>[
                    ('Copy name', playerName),
                    ('Copy value', cvarValue),
                    ('Copy name and value', cvarRowText),
                  ],
                  onPanelMenu: _panelMenu,
                ),
              ),
            ],
            if (showP)
              grip(px, (dx) => setState(() => _dragInfo = (_dragInfo ?? cols.info) + dx), () {
                _ui.setBandColumn('info', _dragInfo ?? cols.info);
                setState(() => _dragInfo = null);
              }),
            if (showC)
              grip(
                cx,
                showP
                    ? (dx) => setState(() => _dragPlayers = (_dragPlayers ?? cols.players) + dx)
                    : (dx) => setState(() => _dragInfo = (_dragInfo ?? cols.info) + dx),
                () {
                  if (showP) {
                    _ui.setBandColumn('players', _dragPlayers ?? cols.players);
                  } else {
                    _ui.setBandColumn('info', _dragInfo ?? cols.info);
                  }
                  setState(() => _dragPlayers = _dragInfo = null);
                },
              ),
          ],
        );
      },
    );
  }
}

/// A column of a band table: [width] 0 takes the rest.
class BandColumn {
  const BandColumn(this.title, this.width, {this.right = false, this.sorted = false, this.tip, this.fitMax, this.fill = false});
  final String title;

  /// Takes the width left in the panel unless dragged (Cvars Value).
  final bool fill;

  /// The width at start; with [fitMax] the least, grown to the longest text up to [fitMax] (06 S8, never stretched).
  final double width;
  final double? fitMax;
  final bool right;
  final bool sorted;
  final String? tip;
}

final RegExp _naturalRunsRx = RegExp(r'\d+|\D+');
final RegExp _startsWithDigitRx = RegExp(r'^\d');

/// Cells compared as a reader expects (06 S8b): runs of digits by their number, the rest without case; an empty cell
/// first.
int naturalCompare(String a, String b) {
  // two numbers (a score below zero too) by their value
  final an = double.tryParse(a.trim()), bn = double.tryParse(b.trim());
  if (an != null && bn != null) {
    return an.compareTo(bn);
  }
  final x = _naturalRunsRx.allMatches(a.toLowerCase()).map((m) => m.group(0)!).toList();
  final y = _naturalRunsRx.allMatches(b.toLowerCase()).map((m) => m.group(0)!).toList();
  for (var i = 0; i < x.length && i < y.length; i++) {
    final p = x[i], q = y[i];
    final pn = int.tryParse(p.length > 15 ? p.substring(0, 15) : p), qn = int.tryParse(q.length > 15 ? q.substring(0, 15) : q);
    final c = pn != null && qn != null && _startsWithDigitRx.hasMatch(p) && _startsWithDigitRx.hasMatch(q) ? pn.compareTo(qn) : p.compareTo(q);
    if (c != 0) {
      return c;
    }
  }
  return x.length.compareTo(y.length);
}

/// Players and Cvars tables (06 S0, S8): ListHeader 18 and list rows 17 like the server list; one left edge (x 0) for header
/// text, row text and underline; the last column flush right, ending 14 px before the edge (6 px gap, the 8 px scroll
/// track); no separator after the last column; only whole rows, the rest scrolls; a scroll bar only when rows overflow.
/// Right click on the header: the column menu; on an empty part: [onPanelMenu].
class BandTable extends StatefulWidget {
  const BandTable({
    super.key,
    required this.id,
    required this.ui,
    required this.columns,
    required this.rows,
    this.hint,
    this.copyRow,
    this.extraRowMenu,
    this.rowMenu = const [],
    this.onPanelMenu,
  });

  final String id;
  final UiSettings ui;
  final List<BandColumn> columns;

  /// Cells: text, dim, colour codes drawn.
  final List<List<(String, bool, bool)>> rows;
  final String? hint;

  /// Ctrl+C: the text of one row (cells without colour codes); the selected rows go one per line.
  final String Function(List<String> cells)? copyRow;

  /// Optional extra menu items prepended at the top of the row context menu (e.g. RCON inline CVAR editor).
  final List<MenuEntry> Function(List<List<String>> selectedRows)? extraRowMenu;

  /// Row menu (06 S8): label and the text of one row; on several selected rows each entry copies all, one per line.
  final List<(String, String Function(List<String> cells))> rowMenu;
  final ValueChanged<Offset>? onPanelMenu;

  @override
  State<BandTable> createState() => BandTableState();
}

class BandTableState extends State<BandTable> {
  /// 06 S8b: the column the rows are sorted by (a place in [BandTable.columns]; -1: the order given, the column marked
  /// sorted shows it) and its direction; a click on a title sorts by it, a second click turns the direction.
  int _sortCol = -1;
  bool _asc = true;

  /// The title of the sorted column: the columns of a table change with the server (Team, Deaths, Ping), so the place
  /// alone is not the column; a column that is no more there ends the sort.
  String _sortTitle = '';

  /// [_sortCol] kept on its column: the same title, else the order given.
  void _keepSort() {
    if (_sortCol < 0) {
      return;
    }
    final cols = widget.columns;
    if (_sortCol < cols.length && cols[_sortCol].title == _sortTitle) {
      return;
    }
    _sortCol = cols.indexWhere((c) => c.title == _sortTitle);
  }
  List<List<(String, bool, bool)>>? _sorted;
  Object? _sortedOf;
  (int, bool)? _sortedBy;

  /// The rows as shown: the given ones, or sorted by the chosen title.
  List<List<(String, bool, bool)>> get _rows {
    final given = widget.rows;
    _keepSort();
    if (_sortCol < 0) {
      return given;
    }
    if (_sorted != null && identical(_sortedOf, given) && _sortedBy == (_sortCol, _asc)) {
      return _sorted!;
    }
    final k = _sortCol;
    String cellOf(List<(String, bool, bool)> r) => k < r.length ? Q3Text.plain(r[k].$1) : '';
    final out = List<List<(String, bool, bool)>>.of(given);
    // a stable sort: rows of equal cells keep the order given
    final at = <List<(String, bool, bool)>, int>{for (var i = 0; i < given.length; i++) given[i]: i};
    out.sort((a, b) {
      final c = naturalCompare(cellOf(a), cellOf(b));
      return c != 0 ? (_asc ? c : -c) : at[a]!.compareTo(at[b]!);
    });
    _sorted = out;
    _sortedOf = given;
    _sortedBy = (_sortCol, _asc);
    return out;
  }

  /// The column a title shows as sorted.
  bool _isSorted(int col) {
    _keepSort();
    return _sortCol < 0 ? widget.columns[col].sorted : col == _sortCol;
  }

  /// A click on the title of [col]: sort by it, or turn the direction (06 S8b).
  void sortBy(int col) => setState(() {
    if (_sortCol == col) {
      _asc = !_asc;
    } else {
      _sortCol = col;
      _sortTitle = widget.columns[col].title;
      _asc = true;
    }
    _first = 0;
  });

  /// Where the header's last press went down (a click sorts, a drag on a column edge sizes).
  Offset? _headDown;
  /// Check runs: rows selected by their place, with or without the keyboard focus.
  void selectRows(Set<int> rows, {bool focus = false}) {
    final keys = _keys;
    setState(() {
      _sel
        ..clear()
        ..addAll([
          for (final i in rows)
            if (i >= 0 && i < keys.length) keys[i],
        ]);
    });
    if (focus) {
      _focus.requestFocus();
    }
  }

  /// Check runs: the row menu at [at] (global).
  void openRowMenu(Offset at) =>
      showMenuAt(context, at, <MenuEntry>[for (final (label, f) in widget.rowMenu) MenuEntry(label, onTap: () => _copy(f))], minWidth: 190);

  int _first = 0;

  /// Sideways offset when the columns are wider than the table (05 L25).
  double _x = 0;
  final Map<String, double> _drag = <String, double>{};

  /// Selected rows by their key (first cell, "#2" for a second of the same text), the anchor of Shift, the focus.
  final Set<String> _sel = <String>{};
  String? _anchor;

  /// The row the arrow keys go on from: the last one clicked or reached.
  String? _cursor;

  /// Whole rows shown by the last layout.
  int _fit = 0;
  late final FocusNode _focus = FocusNode(debugLabel: 'band ${widget.id}', onKeyEvent: _keyEvent)..addListener(_focusChanged);

  /// A right click a row or the header took (the panel menu takes only the rest).
  bool _taken = false;

  void _focusChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  List<String> get _keys {
    final n = <String, int>{};
    return [
      for (final r in _rows)
        () {
          final k = r.isEmpty ? '' : r.first.$1;
          final c = (n[k] ?? 0) + 1;
          n[k] = c;
          return c == 1 ? k : '$k#$c';
        }(),
    ];
  }

  /// The cells of the selected rows in the order shown, colour codes taken out.
  List<List<String>> get _selected {
    final keys = _keys;
    return [
      for (var i = 0; i < _rows.length; i++)
        if (_sel.contains(keys[i])) [for (final c in _rows[i]) Q3Text.plain(c.$1)],
    ];
  }

  /// The raw cells of the selected rows preserving game colour codes (used by inline CVAR editing).
  List<List<String>> get _selectedRaw {
    final keys = _keys;
    return [
      for (var i = 0; i < _rows.length; i++)
        if (_sel.contains(keys[i])) [for (final c in _rows[i]) c.$1],
    ];
  }

  void _copy(String Function(List<String> cells) f) {
    final rows = _selected;
    if (rows.isNotEmpty) {
      unawaited(Clipboard.setData(ClipboardData(text: rows.map(f).join(String.fromCharCodes(const [13, 10])))));
    }
  }

  /// Ctrl+C copies, Ctrl+A selects all, Up and Down move the selection; with Shift they stretch it from the anchor.
  KeyEventResult _keyEvent(FocusNode n, KeyEvent e) {
    if (e is KeyUpEvent) {
      return KeyEventResult.ignored;
    }
    final k = e.logicalKey;
    if (commandPressed) {
      if (e is KeyDownEvent && k == LogicalKeyboardKey.keyC && widget.copyRow != null) {
        _copy(widget.copyRow!);
        return KeyEventResult.handled;
      }
      if (e is KeyDownEvent && k == LogicalKeyboardKey.keyA) {
        setState(() => _sel.addAll(_keys));
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (k == LogicalKeyboardKey.arrowDown || k == LogicalKeyboardKey.arrowUp) {
      _step(k == LogicalKeyboardKey.arrowDown ? 1 : -1, stretch: HardwareKeyboard.instance.isShiftPressed);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// The selection one row further; the row it reaches comes into view.
  void _step(int by, {required bool stretch}) {
    final keys = _keys;
    if (keys.isEmpty) {
      return;
    }
    final from = _cursor == null ? -1 : keys.indexOf(_cursor!);
    final to = from < 0 ? (by > 0 ? 0 : keys.length - 1) : (from + by).clamp(0, keys.length - 1);
    final anchor = _anchor == null ? -1 : keys.indexOf(_anchor!);
    setState(() {
      _sel.clear();
      if (stretch && anchor >= 0) {
        _sel.addAll(keys.sublist(math.min(anchor, to), math.max(anchor, to) + 1));
      } else {
        _sel.add(keys[to]);
        _anchor = keys[to];
      }
      _cursor = keys[to];
      if (to < _first) {
        _first = to;
      } else if (_fit > 0 && to >= _first + _fit) {
        _first = to - _fit + 1;
      }
    });
  }

  /// Click, Ctrl+click, Shift+click (as the server list, L31); a right click outside the selection selects that row alone.
  void _press(int i, PointerDownEvent e) {
    final right = e.buttons == kSecondaryMouseButton;
    _taken = right;
    _focus.requestFocus();
    final keys = _keys;
    if (i < 0 || i >= keys.length) {
      return;
    }
    final k = keys[i];
    setState(() {
      _cursor = k;
      if (right) {
        if (!_sel.contains(k)) {
          _sel
            ..clear()
            ..add(k);
          _anchor = k;
        }
      } else if (HardwareKeyboard.instance.isShiftPressed && _anchor != null && keys.contains(_anchor)) {
        final a = keys.indexOf(_anchor!);
        _sel
          ..clear()
          ..addAll(keys.sublist(math.min(a, i), math.max(a, i) + 1));
      } else if (commandPressed) {
        _sel.contains(k) ? _sel.remove(k) : _sel.add(k);
        _anchor = k;
      } else {
        _sel
          ..clear()
          ..add(k);
        _anchor = k;
      }
    });
    if (right && (widget.rowMenu.isNotEmpty || widget.extraRowMenu != null)) {
      final extra = widget.extraRowMenu?.call(_selectedRaw) ?? const <MenuEntry>[];
      showMenuAt(context, e.position, <MenuEntry>[
        ...extra,
        if (extra.isNotEmpty && widget.rowMenu.isNotEmpty) const MenuEntry.separator(),
        for (final (label, f) in widget.rowMenu) MenuEntry(label, key: ValueKey<String>('band-menu:${widget.id}:$label'), onTap: () => _copy(f)),
      ], minWidth: 190);
    }
  }

  String _key(String col) => '${widget.id}.$col';

  /// Shown columns with their widths; the rest column takes what the others leave, the last one gives up 14 px.
  /// 06 S8: every column keeps its own width (dragged, kept, or its start width; a fitting column grows to
  /// its longest text up to its cap); extra width stays empty after the last column. Only when the columns do not fit the
  /// last one ends flush before the scroll lane ([reserve], 05 L34) and the fitting column gives way.
  List<(int, BandColumn, double)> _layout(double w, TextStyle body, double pad, double reserve) {
    final shown = <(int, BandColumn)>[
      for (var i = 0; i < widget.columns.length; i++)
        if (i == 0 || !widget.ui.hiddenTableColumns.contains(_key(widget.columns[i].title))) (i, widget.columns[i]),
    ];
    final widths = <double>[];
    for (final (i, col) in shown) {
      final kept = _drag[col.title] ?? widget.ui.tableColumns[_key(col.title)];
      if (kept != null) {
        widths.add(kept);
      } else if (col.fitMax != null) {
        var longest = 0.0;
        for (final r in _rows.take(300)) {
          if (i < r.length) {
            longest = math.max(longest, _textWidth(Q3Text.plain(r[i].$1), body));
          }
        }
        widths.add((longest + 2 * pad).ceilToDouble().clamp(col.width, math.max(col.width, col.fitMax!)));
      } else {
        widths.add(col.width);
      }
    }
    // too wide: the fitting column (names, values; they end with an ellipsis) gives way down to 40 px; what is still too
    // wide scrolls sideways (05 L25)
    final aw = w - reserve;
    final used = widths.fold<double>(0, (a, b) => a + b);
    final fill = shown.indexWhere((x) => x.$2.fill && (_drag[x.$2.title] ?? widget.ui.tableColumns[_key(x.$2.title)]) == null);
    if (fill >= 0 && used < aw) {
      widths[fill] += (aw - used).floorToDouble();
    }
    final fit = shown.indexWhere((x) => x.$2.fitMax != null);
    if (used > aw && fit >= 0) {
      final minFit = math.min(110.0, math.max(40.0, aw * 0.48));
      widths[fit] = math.max(minFit, widths[fit] - (used - aw));
    }
    return [for (var i = 0; i < shown.length; i++) (shown[i].$1, shown[i].$2, widths[i])];
  }

  final Map<String, double> _measured = <String, double>{};
  TextStyle? _measuredStyle;
  bool _measuredSmooth = false;

  double _textWidth(String s, TextStyle style) {
    // the face too: a zoomed page draws another one in the same style
    if (!identical(style, _measuredStyle) || _measuredSmooth != PixelFont.smooth || _measured.length > 4000) {
      _measuredStyle = style;
      _measuredSmooth = PixelFont.smooth;
      _measured.clear();
    }
    return _measured.putIfAbsent(s, () {
      final tp = TextPainter(
        text: TextSpan(text: s, style: PixelFont.resolve(style)),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      final x = tp.width;
      tp.dispose();
      return x;
    });
  }

  /// Check runs: the column menu at [at] (global).
  void openColumnMenu(Offset at) => _columnMenu(at);

  void _columnMenu(Offset at) {
    final ui = widget.ui;
    showMenuAt(context, at, <MenuEntry>[
      for (var i = 0; i < widget.columns.length; i++)
        MenuEntry(
          widget.columns[i].title,
          key: ValueKey<String>('column:${widget.id}:${widget.columns[i].title}'),
          checked: i == 0 || !ui.hiddenTableColumns.contains(_key(widget.columns[i].title)),
          enabled: i != 0,
          onTap: () => ui.setTableColumnShown(_key(widget.columns[i].title), ui.hiddenTableColumns.contains(_key(widget.columns[i].title))),
        ),
      const MenuEntry.separator(),
      MenuEntry('Reset column width', key: ValueKey<String>('column:${widget.id}:reset'), onTap: () => ui.resetTableColumns(widget.id)),
    ], minWidth: 190);
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final rowH = m.rowList;
        // the fitting column gives way to the width left of a row lane first
        final l0 = scrollLaneOf(context);
        final rowsFit = math.max(0, ((box.maxHeight - m.rowHeader) / rowH).floor());
        final cols = _layout(w, t.list, m.spaceCellPad, _rows.length > rowsFit ? l0 : 0);
        final total = cols.fold<double>(0, (a, b) => a + b.$3);
        // 05 L34 / L25: each bar has its own lane while its side overflows: rows at the right, columns at the bottom
        var hLane = total > w ? l0 : 0.0;
        var fit = math.max(0, ((box.maxHeight - m.rowHeader - hLane) / rowH).floor());
        var maxFirst = math.max(0, _rows.length - fit);
        final lane = maxFirst > 0 ? l0 : 0.0;
        if (hLane == 0 && total > w - lane) {
          hLane = l0;
          fit = math.max(0, ((box.maxHeight - m.rowHeader - hLane) / rowH).floor());
          maxFirst = math.max(0, _rows.length - fit);
        }
        final viewW = math.max(0.0, w - lane);
        final aw = math.min(total, viewW);
        final maxX = math.max(0.0, total - viewW);
        _x = _x.clamp(0.0, maxX);
        _first = _first.clamp(0, maxFirst);
        _fit = fit;
        final count = math.min(fit, _rows.length - _first);
        // a kit skin: the header cells are ListHeader parts with their label style (13 S87)
        final kit = c.kit;
        final headKit = kit?.pick('ListHeader', const <String, String>{'State': 'Rest'})?.text(c, 'Label');
        Widget cell(int k, String s, bool head, {bool dim = false, bool bold = false, bool codes = false, bool sel = false}) {
          final rc = sel && strongSelection(c) ? onStrongSelection(c) : c;
          final col = cols[k].$2;
          final first = k == 0, last = k == cols.length - 1;
          final style = head ? (headKit != null ? kitTextStyle(context, headKit, t.list) : (bold ? t.listBold : t.list)) : t.list;
          final color = head
              ? (headKit != null ? (style.color ?? rc.text) : (bold ? rc.text : rc.textSecondary))
              : (first ? rc.text : (dim ? rc.textMuted : rc.textSecondary));
          // a kit skin: the well's room moves into the first and last cells (BandWell.insetOf)
          final edge = kit != null ? BandWell.inset : 0.0;
          final lastPad = lane > 0 ? math.max(edge, m.spaceCellPad) : edge;
          final pl = first ? edge : m.spaceCellPad;
          final pr = last ? (_isSorted(cols[k].$1) && head ? m.px(20) : lastPad) : (_isSorted(cols[k].$1) && head ? m.px(20) : m.spaceCellPad);
          Widget text = head || !codes
              ? Label(s, style: style, color: color, align: col.right ? TextAlign.right : TextAlign.left, raw: !head, ellipsis: true)
              : ServerName(s, style: t.list, color: rc.text, red: rc.q3red, tidy: true, ellipsis: true);
          if (head && col.tip != null) {
            text = HoverTip(message: () => col.tip, child: text);
          }
          return SizedBox(
            width: cols[k].$3,
            height: head ? m.rowHeader : rowH,
            child: Padding(
              padding: EdgeInsets.only(left: pl, right: pr),
              child: Align(
                alignment: col.right ? Alignment.centerRight : Alignment.centerLeft,
                child: ClipRect(child: text),
              ),
            ),
          );
        }

        final header = Listener(
          key: ValueKey<String>('header:${widget.id}'),
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) {
            if (e.buttons == kSecondaryMouseButton) {
              _taken = true;
              _columnMenu(e.position);
            } else if (e.buttons == kPrimaryMouseButton) {
              _headDown = e.localPosition;
            }
          },
          // a click on a title sorts by its column (06 S8b, as the server list's titles); not a drag on a column edge
          onPointerUp: (e) {
            final down = _headDown;
            _headDown = null;
            if (down == null || (e.localPosition - down).distance > 4) {
              return;
            }
            var x = down.dx + _x;
            for (final (i, _, cw) in cols) {
              if (x < cw - 4) {
                if (x >= 3 || i == cols.first.$1) {
                  sortBy(i);
                }
                return;
              }
              x -= cw;
            }
          },
          child: SizedBox(
            height: m.rowHeader,
            child: ClipRect(
              child: Transform.translate(
                offset: Offset(-_x, 0),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: <Widget>[
                    if (kit != null)
                      OverflowBox(
                        alignment: Alignment.topLeft,
                        maxWidth: double.infinity,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            for (var k = 0; k < cols.length; k++)
                              KitBox(
                                set: 'ListHeader',
                                pick: kit.pick('ListHeader', <String, String>{'State': _isSorted(cols[k].$1) ? 'Sorted' : 'Rest'})!,
                                width: cols[k].$3,
                                height: m.rowHeader,
                              ),
                            // the header runs to the well's edge, over the scroll lane too; the filler's line marks the
                            // lane and is pushed out of sight at the edge (as the server list, 13 S92d)
                            if (w - lane > total)
                              KitBox(
                                set: 'ListHeader',
                                pick: kit.pick('ListHeader', const <String, String>{'State': 'Filler'})!,
                                width: w - lane - total + (lane > 0 ? 0 : 1),
                                height: m.rowHeader,
                              ),
                            if (lane > 0)
                              KitBox(
                                set: 'ListHeader',
                                pick: kit.pick('ListHeader', const <String, String>{'State': 'Filler'})!,
                                width: lane + 1,
                                height: m.rowHeader,
                              ),
                          ],
                        ),
                      ),
                    OverflowBox(alignment: Alignment.topLeft, maxWidth: double.infinity, child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[for (var k = 0; k < cols.length; k++) cell(k, cols[k].$2.title, true, bold: _isSorted(cols[k].$1))])),
                    // separators between columns, full header height (0 to 17), none after the last
                    if (kit == null)
                    for (var k = 0, x = 0.0; k < cols.length - 1; k++)
                      Positioned(
                        left: (x += cols[k].$3) - 1,
                        top: 0,
                        width: 1,
                        height: m.rowHeader - 1,
                        child: ColoredBox(color: c.separator),
                      ),
                    for (var k = 0; k < cols.length; k++)
                      if (_isSorted(cols[k].$1) && kit == null)
                        Positioned(
                          left: cols.take(k + 1).fold<double>(0, (a, b) => a + b.$3) - m.px(15),
                          top: ((m.rowHeader - 10) / 2).floorToDouble(),
                          width: 10,
                          height: 10,
                          child: IgnorePointer(
                            child: FittedBox(child: SkinIcon(_sortCol >= 0 && !_asc ? RehlswIcon.chevronDown : RehlswIcon.chevronUp, color: c.text)),
                          ),
                        ),
                    // the underline runs to the well's edge, not only under the columns
                    if (kit == null)
                    Positioned(
                      left: 0,
                      width: math.max(total, w - lane),
                      top: m.rowHeader - 1,
                      height: 1,
                      child: ColoredBox(color: c.separator),
                    ),
                    // resize handles on the column edges (not the last)
                    for (var k = 0, x = 0.0; k < cols.length - 1; k++)
                      Positioned(
                        left: (x += cols[k].$3) - 4,
                        top: 0,
                        width: 7,
                        height: m.rowHeader,
                        child: SplitHandle(
                          axis: Axis.horizontal,
                          onDrag: (dx) {
                            // the edge after a column sizes that column; the ones after it follow
                            final title = cols[k].$2.title;
                            final cur = _drag[title] ?? cols[k].$3;
                            setState(() => _drag[title] = math.max(minColumnWidth, cur + dx));
                          },
                          onEnd: () {
                            _drag.forEach((k2, v) => widget.ui.setTableColumn(_key(k2), v));
                            setState(_drag.clear);
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
        final keys = _keys;
        final focused = _focus.hasFocus;
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) {
            if (e.buttons == kSecondaryMouseButton && (_taken || widget.onPanelMenu != null)) {
              // the table opens its own menu here: a selectable text around it (Server info) opens none
              InfoText.claim(e);
            }
            if (e.buttons == kSecondaryMouseButton && !_taken) {
              widget.onPanelMenu?.call(e.position);
            }
            _taken = false;
          },
          child: Focus(
            focusNode: _focus,
            child: Listener(
              onPointerPanZoomStart: (_) => trackpadReset(this),
              onPointerPanZoomEnd: (_) => trackpadReset(this),
              onPointerPanZoomUpdate: (e) {
                if (maxFirst > 0 && e.panDelta.dy != 0) {
                  final step = trackpadRows(this, -e.panDelta.dy, rowH);
                  if (step != 0) {
                    setState(() => _first = (_first + step).clamp(0, maxFirst));
                  }
                }
              },
              onPointerSignal: (e) {
                if (e is PointerScrollEvent && maxFirst > 0) {
                  setState(() => _first = (_first + 3 * e.scrollDelta.dy.sign.toInt()).clamp(0, maxFirst));
                }
              },
              child: Stack(
                children: <Widget>[
                  Positioned(left: 0, right: 0, top: 0, child: header),
                  if (widget.hint != null)
                    // S9: the empty state, centred and dim, wraps
                    Positioned(
                      left: m.px(16),
                      right: m.px(16),
                      top: m.rowHeader,
                      bottom: 0,
                      child: Center(
                        // a page cannot ask the server: the hint links to the desktop app
                        child: widget.hint == needsDesktopQueriesNote
                            ? DesktopQueryHint(key: ValueKey<String>('hint:${widget.id}'))
                            : PText(
                                widget.hint!,
                                key: ValueKey<String>('hint:${widget.id}'),
                                textAlign: TextAlign.center,
                                style: t.body.copyWith(color: c.textMuted),
                              ),
                      ),
                    )
                  else
                    for (var i = 0; i < count; i++)
                      Positioned(
                        left: 0,
                        width: aw,
                        top: m.rowHeader + i * rowH,
                        height: rowH,
                        child: Listener(
                          behavior: HitTestBehavior.opaque,
                          onPointerDown: (e) => _press(_first + i, e),
                          child: Stack(
                            children: <Widget>[
                              // a kit skin: striped rows and the strong selection (13 S92)
                              if (c.kit?.pick('ListRow', <String, String>{
                                    'State': listRowState(selected: _sel.contains(keys[_first + i]) && focused),
                                  })
                                  case final band?)
                                Positioned.fill(
                                  key: _sel.contains(keys[_first + i]) ? ValueKey<String>('band-sel:${widget.id}:${keys[_first + i]}${focused ? '' : ':dim'}') : null,
                                  child: KitBox(set: 'ListRow', pick: band),
                                )
                              // selection (S8): the selection grey, the hover grey while the panel has no focus
                              else if (_sel.contains(keys[_first + i]))
                                Positioned.fill(
                                  child: DecoratedBox(
                                    key: ValueKey<String>('band-sel:${widget.id}:${keys[_first + i]}${focused ? '' : ':dim'}'),
                                    decoration: BoxDecoration(color: focused ? c.selection : c.hover, borderRadius: BorderRadius.circular(m.radiusRow)),
                                  ),
                                ),
                              ClipRect(
                                child: OverflowBox(
                                  alignment: Alignment.centerLeft,
                                  maxWidth: double.infinity,
                                  child: Transform.translate(
                                    offset: Offset(-_x, 0),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: <Widget>[
                                        for (var k = 0; k < cols.length; k++)
                                          if (cols[k].$1 < _rows[_first + i].length)
                                            cell(
                                              k,
                                              _rows[_first + i][cols[k].$1].$1,
                                              false,
                                              dim: _rows[_first + i][cols[k].$1].$2,
                                              codes: _rows[_first + i][cols[k].$1].$3,
                                              sel: _sel.contains(keys[_first + i]) && focused,
                                            )
                                          else
                                            cell(k, '', false),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  if (hLane > 0)
                    Positioned(
                      left: 0,
                      right: math.min(lane, w),
                      bottom: 0,
                      height: hLane,
                      child: LaneBar(
                        key: ValueKey<String>('hscroll:${widget.id}'),
                        axis: Axis.horizontal,
                        extent: total,
                        view: viewW,
                        offset: _x,
                        onTo: (v) => setState(() => _x = v.roundToDouble().clamp(0.0, maxX)),
                      ),
                    ),
                  if (lane > 0)
                    Positioned(
                      right: 0,
                      width: lane,
                      top: m.rowHeader,
                      bottom: hLane,
                      child: LaneBar(
                        key: ValueKey<String>('scroll:${widget.id}'),
                        extent: _rows.length.toDouble(),
                        view: fit.toDouble(),
                        offset: _first.toDouble(),
                        minThumb: 16,
                        onTo: (v) => setState(() => _first = v.round().clamp(0, maxFirst)),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Band ping graph (06 S10): full width, 40 high, one bar per answer at 3 px pitch, newest right, scale at
/// least 100 ms in 50 ms steps, green / amber / red at 60 / 120, a lost answer a 1 px mark; tooltip min, avg, max (S11).
class BandGraph extends StatelessWidget {
  const BandGraph({super.key, required this.pings, required this.width, required this.height});

  final List<int> pings;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final slots = bandGraphSlots(width);
    final last = pings.length > slots ? pings.sublist(pings.length - slots) : pings;
    return HoverTip(
      message: () => latencyTooltip(last),
      child: Container(
        key: const ValueKey<String>('latency-graph'),
        width: width,
        height: height,
        decoration: BoxDecoration(color: c.input, borderRadius: BorderRadius.circular(4)),
        child: CustomPaint(painter: BandGraphPainter(last, slots, c.pingGood, c.pingMedium, c.pingBad, c.raised)),
      ),
    );
  }
}

class BandGraphPainter extends CustomPainter {
  BandGraphPainter(this.pings, this.slots, this.good, this.medium, this.bad, this.mark);

  final List<int> pings;
  final int slots;
  final Color good, medium, bad, mark;

  @override
  void paint(Canvas canvas, Size size) {
    const top = 3.0;
    final foot = size.height - 3;
    final marks = Paint()..color = mark;
    final goodPaint = Paint()..color = good;
    final medPaint = Paint()..color = medium;
    final badPaint = Paint()..color = bad;
    for (var k = 0; k < slots; k++) {
      final bx = size.width - 3 - (slots - k) * 3 + 1;
      final si = k - (slots - pings.length);
      if (si < 0) {
        canvas.drawRect(Rect.fromLTWH(bx, foot - 1, 2, 1), marks);
        continue;
      }
      if (pings[si] <= 0) {
        // Recorded timeout / packet loss: full-height visible red loss bar.
        canvas.drawRect(Rect.fromLTWH(bx, top, 2, math.max(1.0, foot - top)), badPaint);
        continue;
      }
      final ms = pings[si];
      final bh = bandGraphBar(ms, foot - top);
      final paint = switch (latencyColour(ms)) {
        'green' => goodPaint,
        'amber' => medPaint,
        _ => badPaint,
      };
      canvas.drawRect(Rect.fromLTWH(bx, foot - bh, 2, bh), paint);
    }
  }

  @override
  bool shouldRepaint(BandGraphPainter old) {
    if (old.slots != slots || old.good != good || old.medium != medium || old.bad != bad || old.mark != mark || old.pings.length != pings.length) {
      return true;
    }
    for (var i = 0; i < pings.length; i++) {
      if (old.pings[i] != pings[i]) {
        return true;
      }
    }
    return false;
  }
}

/// Copied texts of the band rows (06 S8): the first cell, a whole Players row (cells by tabs), a cvar value, "key value".
String playerName(List<String> cells) => cells.isEmpty ? '' : cells.first;
String playerRowText(List<String> cells) => cells.where((x) => x.isNotEmpty).join('\t');
String cvarValue(List<String> cells) => cells.length > 1 ? cells[1] : '';
String cvarRowText(List<String> cells) => cells.length > 1 ? cvarCopy(cells[0], cells[1]) : playerName(cells);

/// The info column as selectable text (06 S8): drag selects, Ctrl+C copies, right click "Copy" / "Select all".
class InfoText extends StatefulWidget {
  const InfoText({super.key, required this.child, this.extraMenu, this.resetToken});

  final Widget child;
  final List<MenuEntry> Function()? extraMenu;

  /// When this changes (e.g. another server is selected), clears any active selection and closes an open menu.
  final Object? resetToken;

  static int? _claimed;

  /// A part inside takes this right click for its own menu (a players or cvars table): the text menu stays shut.
  static void claim(PointerDownEvent e) => _claimed = e.pointer;

  @override
  State<InfoText> createState() => InfoTextState();
}

class InfoTextState extends State<InfoText> {
  final GlobalKey<SelectableRegionState> _region = GlobalKey<SelectableRegionState>();
  final FocusNode _focus = FocusNode(debugLabel: 'info text');
  String _selected = '';
  VoidCallback? _closeMenu;

  /// Currently selected plain text inside this region (empty when nothing is selected).
  String get selectedText => _selected;

  @override
  void didUpdateWidget(InfoText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.resetToken != oldWidget.resetToken) {
      _closeMenu?.call();
      _closeMenu = null;
      _selected = '';
      _region.currentState?.clearSelection();
    }
  }

  @override
  void dispose() {
    _closeMenu?.call();
    _closeMenu = null;
    _focus.dispose();
    super.dispose();
  }

  void _copyText(String fallback) {
    final text = _selected.isNotEmpty ? _selected : fallback;
    if (text.isNotEmpty) {
      unawaited(Clipboard.setData(ClipboardData(text: text)));
    }
  }

  /// The text menu at [at] (global; check runs open it too).
  void openMenu(Offset at) {
    _closeMenu?.call();
    _closeMenu = null;
    final captured = _selected;
    final extra = widget.extraMenu?.call() ?? const <MenuEntry>[];
    late final VoidCallback close;
    close = showMenuAt(
      context,
      at,
      <MenuEntry>[
        MenuEntry(
          'Copy',
          key: const ValueKey<String>('info-menu:copy'),
          enabled: captured.isNotEmpty,
          onTap: () => _copyText(captured),
        ),
        MenuEntry(
          'Select all',
          key: const ValueKey<String>('info-menu:all'),
          onTap: () {
            if (!_focus.hasFocus) {
              _focus.requestFocus();
            }
            _region.currentState?.selectAll(SelectionChangedCause.keyboard);
          },
        ),
        if (extra.isNotEmpty) ...<MenuEntry>[const MenuEntry.separator(), ...extra],
      ],
      minWidth: extra.isNotEmpty ? 210 : 140,
      hostFocus: _focus,
      onClosed: () {
        if (identical(_closeMenu, close)) {
          _closeMenu = null;
        }
      },
    );
    _closeMenu = close;
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    return Listener(
      onPointerDown: (e) {
        if (e.buttons == kSecondaryMouseButton && InfoText._claimed != e.pointer) {
          openMenu(e.position);
        }
      },
      child: Actions(
        // Esc with no tool bar open: the region passes its DismissIntent up and throws when nobody above takes it
        actions: <Type, Action<Intent>>{DismissIntent: DoNothingAction(consumesKey: false)},
        child: DefaultSelectionStyle(
          selectionColor: c.selection,
          child: SelectableRegion(
            key: _region,
            focusNode: _focus,
            selectionControls: emptyTextSelectionControls,
            // the own menu above; no platform menu
            contextMenuBuilder: null,
            onSelectionChanged: (content) => _selected = content?.plainText ?? '',
            child: RawGestureDetector(
              behavior: HitTestBehavior.translucent,
              gestures: <Type, GestureRecognizerFactory>{
                _SecondaryTapBlocker: GestureRecognizerFactoryWithHandlers<_SecondaryTapBlocker>(
                  _SecondaryTapBlocker.new,
                  (_) {},
                ),
              },
              child: ClipRect(child: widget.child),
            ),
          ),
        ),
      ),
    );
  }
}

/// Claims secondary mouse button clicks inside [InfoText] before [SelectableRegion]'s own right-click recognizer
/// can collapse an active selection (or replace it with a single word on macOS).
class _SecondaryTapBlocker extends OneSequenceGestureRecognizer {
  @override
  bool isPointerAllowed(PointerDownEvent event) => event.buttons == kSecondaryMouseButton;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    startTrackingPointer(event.pointer, event.transform);
    resolve(GestureDisposition.accepted);
    stopTrackingPointer(event.pointer);
  }

  @override
  String get debugDescription => 'secondary tap blocker';

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  void handleEvent(PointerEvent event) {}
}

/// The empty Cvars panel of the band (06 S9, design band-long-name).
const String bandNoCvars = 'This server sends no cvars.';

/// The band title (06 S0): 13 bold in the text colour, no underline; one line with "..."; the full name as tooltip.
class BandTitle extends StatelessWidget {
  const BandTitle({super.key, required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final t = RehlswTheme.textOf(context);
    return HoverTip(
      message: () => Q3Text.plain(name).trim(),
      raw: true,
      child: ServerName(
        name,
        key: const ValueKey<String>('details:name'),
        style: t.name,
        color: c.text,
        red: c.q3red,
        ellipsis: true,
      ),
    );
  }
}

/// The sunken well behind a band table: the list background, a shadow edge top and left, a light
/// edge bottom and right.
class BandWell extends StatelessWidget {
  const BandWell({super.key});

  /// Room between each side of the well and the table text (the right aligned last column too).
  static const double inset = 6;

  /// The table's place in the well: [inset] under reHLSW; a kit skin fills its Panel inside the 1 px edge, the text room
  /// is in the cells, so the header reaches the frame on both sides.
  static double insetOf(BuildContext context) => RehlswTheme.of(context).kit != null ? 1 : inset;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    // a kit skin: the Panel List part (13 S87)
    final pick = c.kit?.pick('Panel', const <String, String>{'Kind': 'List'});
    if (pick != null) {
      return KitBox(key: const ValueKey<String>('band-well'), set: 'Panel', pick: pick);
    }
    return DecoratedBox(
      key: const ValueKey<String>('band-well'),
      decoration: BoxDecoration(
        color: c.list,
        border: Border(
          top: BorderSide(color: c.frame),
          left: BorderSide(color: c.frame),
          right: BorderSide(color: c.edge),
          bottom: BorderSide(color: c.edge),
        ),
      ),
    );
  }
}
