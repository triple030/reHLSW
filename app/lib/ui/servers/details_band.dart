import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderProxyBox;
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import '../../core/band_data.dart';
import '../../core/bands.dart';
import '../../core/clipboard.dart';
import '../../core/host_bridge.dart' show RconController, RconControllerAdmin;
import '../../core/host_caps.dart';
import '../../core/lang.dart' show Lang, tr, trValue;
import '../../core/map_preview.dart';
import '../../core/rows.dart';
import '../../core/ui_settings.dart';
import '../../theme/theme.dart';
import '../../web/web_layout.dart';
import '../widgets/controls.dart';
import '../widgets/desktop_app.dart' show DesktopQueryHint;
import '../widgets/field.dart';
import '../widgets/menus.dart';
import '../widgets/paint.dart';
import '../widgets/scroll_lane.dart';
import 'bands.dart';
import 'country_flag.dart';
import 'details_controller.dart';
import 'details_ping_graph.dart';
import 'details_tables.dart';
import 'fake_player_fade.dart';
import 'lists_parts.dart' show showSkinDialog;
import 'map_preview_panel.dart';

export 'details_controller.dart';
export 'details_ping_graph.dart';
export 'details_tables.dart';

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
/// ping line, Game, Players, Map, Limits, Version, AddOns, Anticheat), Players and Cvars panels with column grips.
class DetailsBand extends StatefulWidget {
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
    this.gameDirs,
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

  /// Optional resolver returning configured local install directories for a game key.
  final List<String> Function(String gameKey)? gameDirs;

  @override
  State<DetailsBand> createState() => _DetailsBandState();
}

class _DetailsBandState extends State<DetailsBand> {
  RconController? _subRcon;
  String _subKey = '';
  Listenable? _rconSub;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
    widget.ui.addListener(_onBandChange);
    _syncRconSubscription();
  }

  @override
  void didUpdateWidget(DetailsBand oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
    }
    if (oldWidget.ui != widget.ui) {
      oldWidget.ui.removeListener(_onBandChange);
      widget.ui.addListener(_onBandChange);
    }
    _syncRconSubscription();
  }

  void _syncRconSubscription() {
    final explicit = widget.rcon;
    final key = explicit == null ? (widget.controller.row?.key ?? '') : '';
    if (identical(_subRcon, explicit) && _subKey == key && (_rconSub != null || (explicit == null && key.isEmpty))) {
      return;
    }
    _rconSub?.removeListener(_onBandChange);
    _subRcon = explicit;
    _subKey = key;
    if (explicit != null) {
      _rconSub = explicit.previewChanges;
    } else if (key.isNotEmpty) {
      _rconSub = RconController.previewChangesFor(key);
    } else {
      _rconSub = null;
    }
    _rconSub?.addListener(_onBandChange);
  }

  void _onControllerChanged() {
    _syncRconSubscription();
    if (mounted) {
      setState(() {});
    }
  }

  void _onBandChange() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    widget.ui.removeListener(_onBandChange);
    _rconSub?.removeListener(_onBandChange);
    _rconSub = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final controller = widget.controller;
    final r = controller.row;
    final live = r != null && controller.canLiveQuery(r);
    final header = Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        BandToggle('Preview', key: const ValueKey<String>('details:toggle'), onTap: widget.onCollapse),
        if (r != null) ...<Widget>[
          SizedBox(width: m.px(6)),
          // rows out of a feed are minutes old
          if (live) ...<Widget>[
            StatusDot(
              !controller.trackingWanted
                  ? c.offline
                  : (controller.answered ? c.pingGood : (controller.tried ? c.pingBad : c.offline)),
              key: const ValueKey<String>('details:live'),
            ),
            SizedBox(width: m.px(4)),
            if (!controller.trackingWanted)
              Flexible(
                child: Label(
                  'Paused',
                  key: const ValueKey<String>('details:paused'),
                  style: t.secondary,
                  color: c.textMuted,
                  ellipsis: true,
                ),
              )
            else if (controller.tried && !controller.answered)
              Flexible(child: Label('No answer', style: t.secondary, color: c.textMuted, ellipsis: true))
            else if (!controller.tried && !controller.answered)
              Flexible(
                child: Label(
                  'Querying...',
                  key: controller.queryingSlow ? const ValueKey<String>('details:querying') : null,
                  style: t.secondary,
                  color: c.textMuted,
                  ellipsis: true,
                ),
              )
            else
              Flexible(child: Label('Live', style: t.secondary, color: c.textMuted, ellipsis: true)),
          ] else
            Flexible(
              child: Label(
                'Snapshot',
                key: const ValueKey<String>('details:snapshot'),
                style: t.secondary,
                color: c.textMuted,
                ellipsis: true,
              ),
            ),
        ],
      ],
    );
    return Container(
      key: const ValueKey<String>('details-band'),
      height: widget.height,
      // one step lighter than the list (sidebar grey), so the band does not sink into the list
      color: c.sidebar,
      child: Stack(
        children: <Widget>[
          if (r == null) ...<Widget>[
            Positioned(left: m.px(4), top: m.px(6), child: header),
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
                ui: widget.ui,
                onJoin: widget.onJoin,
                rcon: widget.rcon,
                gameDirs: widget.gameDirs,
                header: header,
              ),
            ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: BandSplitter(onDrag: widget.onResize, onEnd: widget.onResizeEnd),
          ),
        ],
      ),
    );
  }
}

class DetailsBody extends StatefulWidget {
  const DetailsBody({super.key, required this.controller, required this.ui, this.onJoin, this.rcon, this.gameDirs, this.header});

  final DetailsController controller;
  final UiSettings ui;

  /// With it the info column ends with the quick actions Join, Copy address, Favorite (06 S12).
  final void Function(ListRow row)? onJoin;

  /// Optional explicit [RconController] for inline CVAR editing and RCON players fallback.
  final RconController? rcon;

  /// Optional resolver returning configured local install directories for a game key.
  final List<String> Function(String gameKey)? gameDirs;

  /// The band's header over the info column: never wider than it, so it ends before the Players panel.
  final Widget? header;

  @override
  State<DetailsBody> createState() => _BodyState();
}

class _BodyState extends State<DetailsBody> with SingleTickerProviderStateMixin {
  late final FakePlayerFadeTracker _fadeTracker = FakePlayerFadeTracker(
    vsync: this,
    onTick: () {
      if (mounted) {
        setState(() {});
      }
    },
  );
  // Raw widths while a grip is dragged.
  double? _dragInfo, _dragPlayers, _dragCvars;
  String _preProofOrderRowKey = '';
  Map<String, int> _preProofOrder = const <String, int>{};
  String _lastRulesSig = '';
  Object? _detailLinesKey;
  List<(String, String)> _detailLinesCache = const <(String, String)>[];
  Object? _cvarsCacheKey;
  List<(String, String)>? _cvarsCacheRawRules;
  List<List<String>> _cvarsCache = const <List<String>>[];
  Set<String> _metaNamesCache = const <String>{};
  List<List<(String, bool, bool)>> _cvarTableRowsCache = const <List<(String, bool, bool)>>[];
  int _compactTab = 0;
  ui.Image? _previewImage;
  String _previewKey = '';
  String _previewRowKey = '';
  int _previewGen = 0;
  bool _previewLoading = false;
  bool _canFitMap = false;
  bool _mapSyncScheduled = false;
  String _pendingMapGame = '';
  String _pendingMapName = '';
  String _pendingMapSky = '';

  UiSettings get _ui => widget.ui;

  String _previewGameId() {
    final d = widget.controller.game;
    if (d != null && d.key.isNotEmpty) return d.key;
    return widget.controller.row?.rec.game ?? '';
  }

  String _previewSky() => widget.controller.row?.rec.raw?['wardogs_sky'] ?? '';

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onPreviewSourceChanged);
    widget.controller.model.rowsTick.addListener(_onPreviewSourceChanged);
    widget.ui.addListener(_onPreviewSourceChanged);
  }

  @override
  void didUpdateWidget(DetailsBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onPreviewSourceChanged);
      oldWidget.controller.model.rowsTick.removeListener(_onPreviewSourceChanged);
      widget.controller.addListener(_onPreviewSourceChanged);
      widget.controller.model.rowsTick.addListener(_onPreviewSourceChanged);
    }
    if (oldWidget.ui != widget.ui) {
      oldWidget.ui.removeListener(_onPreviewSourceChanged);
      widget.ui.addListener(_onPreviewSourceChanged);
    }
  }

  void _onPreviewSourceChanged() {
    if (!mounted) return;
    final row = widget.controller.row;
    if (row == null || !_canFitMap || !_ui.mapPreviewPanel) {
      if (_previewKey.isNotEmpty || _previewImage != null || _previewLoading) {
        _syncMapPreview('', '');
      }
      return;
    }
    _syncMapPreview(_previewGameId(), row.displayMap, sky: _previewSky());
  }

  void _setPreviewImage(ui.Image? next) {
    if (identical(_previewImage, next)) return;
    _previewImage?.dispose();
    _previewImage = next;
  }

  void _scheduleMapPreviewSync(String game, String map, {String sky = '', required bool canFit}) {
    _canFitMap = canFit;
    _pendingMapGame = canFit ? game : '';
    _pendingMapName = canFit ? map : '';
    _pendingMapSky = canFit ? sky : '';
    final wantKey = canFit && hostHasGames && _ui.mapPreviewPanel && map.isNotEmpty && MapPreviewLoader.supportsGame(game)
        ? '${game.trim().toLowerCase()}|${map.trim().toLowerCase()}|${sky.trim().toLowerCase()}'
        : '';
    if (wantKey == _previewKey || _mapSyncScheduled) return;
    _mapSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _mapSyncScheduled = false;
      if (!mounted) return;
      _syncMapPreview(_pendingMapGame, _pendingMapName, sky: _pendingMapSky);
    });
  }

  void _syncMapPreview(String game, String map, {String sky = ''}) {
    final eligible =
        hostHasGames && _ui.mapPreviewPanel && _canFitMap && map.isNotEmpty && MapPreviewLoader.supportsGame(game);
    final key = eligible ? '${game.trim().toLowerCase()}|${map.trim().toLowerCase()}|${sky.trim().toLowerCase()}' : '';
    if (key == _previewKey) return;
    final rowKeyNow = widget.controller.row?.key ?? '';
    final sameRowUpgrade = eligible && rowKeyNow.isNotEmpty && rowKeyNow == _previewRowKey && _previewImage != null;
    _previewKey = key;
    _previewRowKey = eligible ? rowKeyNow : '';
    final gen = ++_previewGen;
    if (!eligible) {
      if (_previewImage != null || _previewLoading) {
        setState(() {
          _previewLoading = false;
          _setPreviewImage(null);
        });
      }
      return;
    }
    final hit = MapPreviewLoader.cached(game, map, sky: sky);
    if (hit != null) {
      setState(() {
        _previewLoading = false;
        _setPreviewImage(hit);
      });
      return;
    }
    final keepLoadingSlot = MapPreviewLoader.hasLocalAssets(game);
    if (!sameRowUpgrade && (_previewImage != null || _previewLoading != keepLoadingSlot)) {
      setState(() {
        _previewLoading = keepLoadingSlot;
        _setPreviewImage(null);
      });
    } else if (sameRowUpgrade && !_previewLoading) {
      setState(() => _previewLoading = true);
    }
    final canonical = resolveMapshotGameKey(game) ?? game;
    final dirs = widget.gameDirs?.call(canonical) ?? const <String>[];
    unawaited(
      MapPreviewLoader.load(game, map, sky: sky, candidateDirs: dirs).then(
        (img) {
          if (!mounted || gen != _previewGen) {
            img?.dispose();
            return;
          }
          if (img != null) {
            setState(() {
              _previewLoading = false;
              _setPreviewImage(img);
            });
          } else if (_previewLoading || _previewImage != null) {
            setState(() {
              _previewLoading = false;
              _setPreviewImage(null);
            });
          }
        },
        onError: (Object _) {
          if (mounted && gen == _previewGen && _previewLoading) {
            setState(() => _previewLoading = false);
          }
        },
      ),
    );
  }

  @override
  void dispose() {
    _fadeTracker.dispose();
    widget.controller.removeListener(_onPreviewSourceChanged);
    widget.controller.model.rowsTick.removeListener(_onPreviewSourceChanged);
    widget.ui.removeListener(_onPreviewSourceChanged);
    _previewGen++;
    _setPreviewImage(null);
    super.dispose();
  }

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

  static const List<String> _infoKeys = <String>['Game', 'Players', 'Map', 'Limits', 'PvP', 'Whitelist', 'Last wipe', 'Version', 'Clients', 'AddOns', 'Mutators', 'Anticheat', 'Ranking'];

  static bool _isReadOnlyDisplayCvar(String gameKey, String cvarName) {
    final name = cvarName.toLowerCase();
    return switch (gameKey) {
      'projectzomboid' || 'rust' => name == 'description',
      'vrising' => name == 'description' || name == 'desc',
      'unturned' => name == 'browser_desc_hint' || name == 'browser_desc_full',
      _ => false,
    };
  }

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
    final p = _ui.playersPanel, cv = _ui.cvarsPanel, mp = _ui.mapPreviewPanel;
    final model = widget.controller.model;
    final game = _previewGameId();
    final showMapToggle = hostHasGames && MapPreviewLoader.supportsGame(game);
    showMenuAt(context, at, <MenuEntry>[
      MenuEntry('Players', key: const ValueKey<String>('panel:Players'), checked: p, enabled: !p || cv, onTap: () => _ui.setPlayersPanel(!p)),
      MenuEntry('Cvars', key: const ValueKey<String>('panel:Cvars'), checked: cv, enabled: !cv || p, onTap: () => _ui.setCvarsPanel(!cv)),
      if (showMapToggle)
        MenuEntry('Map', key: const ValueKey<String>('panel:Map'), checked: mp, onTap: () => _ui.setMapPreviewPanel(!mp)),
      const MenuEntry.separator(),
      MenuEntry(
        'Hide fake players',
        key: const ValueKey<String>('panel:Hide fake players'),
        checked: model.hideFakePlayers,
        onTap: () => model.setHideFakePlayers(!model.hideFakePlayers),
      ),
    ], minWidth: 165);
  }

  /// 06 S12: Connect, Copy IP address and Favorite at the foot of the info column.
  /// Compact fallbacks shorten Favorite to a star and Copy IP address to Copy IP or Copy so buttons never clip.
  Widget quickActions(ListRow r, RehlswMetrics m, {required bool starOnly, bool shortCopy = false, bool copyWordOnly = false}) {
    final model = widget.controller.model;
    final isWardogs = model.isWardogsRow(r);
    final direct = hasDirectEndpoint(r);
    final copyTarget = direct || r.rec.invite.isNotEmpty ? r.address : '';
    final fullCopyLabel = isWardogs ? 'Copy join code' : (direct ? 'Copy IP address' : 'Copy address');
    final copyLabel = copyWordOnly
        ? 'Copy'
        : (shortCopy ? (direct && !isWardogs ? 'Copy IP' : 'Copy') : fullCopyLabel);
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
          label: copyLabel,
          tip: copyLabel == fullCopyLabel ? null : fullCopyLabel,
          height: 22,
          onTap: copyTarget.isEmpty
              ? null
              : () async {
                  if (await copyText(copyTarget) && mounted) {
                    model
                      ..note = 'Copied $copyTarget'
                      ..noteOnly();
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
    final wardogs = controller.model.isWardogsRow(r);
    final hasLiveRules = controller.queries || wardogs;
    final clusterCount = controller.model.l4d2ValveClusterCount(f.host);
    final detailKey = (
      r.key,
      hasLiveRules,
      d?.key ?? '',
      controller.model.catalog.generation,
      live,
      live?.info,
      live?.rules.length ?? 0,
      live?.os ?? '',
      live?.type ?? '',
      live?.protocol ?? 0,
      live?.wonProto ?? 0,
      live?.arma3,
      f,
      r.asked,
      clusterCount,
    );
    final List<(String, String)> details;
    if (_detailLinesKey == detailKey) {
      details = _detailLinesCache;
    } else {
      _detailLinesKey = detailKey;
      details = _detailLinesCache = d != null && hasLiveRules && live != null && live.info != null
          ? detailLines(controller.model.catalog, d, live, valveIpClusterCount: clusterCount)
          : (live?.info != null || r.asked || f.version.isNotEmpty || f.rehldsWon != null
              ? baselineDetailLines(
                  controller.model.catalog,
                  d,
                  live?.info ?? f,
                  answered: r.asked,
                  valveIpClusterCount: clusterCount,
                )
              : const <(String, String)>[]);
    }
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
            Flexible(
              child: value(
                controller.preProofHeldCount != null && f.max > 0
                    ? '${controller.preProofHeldCount} / ${f.max}'
                    : r.row.playersWithQueue,
              ),
            ),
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
    final mapShown = detailMapName(f.game, r.displayMap, folder: f.folder, name: f.name);
    if (mapShown.isNotEmpty) {
      rows.add(('Map', value(mapShown)));
    }
    for (final k in const ['Difficulty', 'Server', 'Limits', 'PvP', 'Whitelist', 'Last wipe', 'Anticheat', 'Version', 'Clients', 'AddOns', 'Mutators']) {
      final v = detail(k) ?? (k == 'Version' ? detail('Server version') : null);
      if (v != null && v.isNotEmpty) {
        if (k == 'Version' || k == 'AddOns') {
          final shown = trValue(v);
          rows.add((
            k,
            HoverTip(
              message: () => shown,
              raw: true,
              child: PText(
                shown,
                raw: true,
                style: valueStyle.copyWith(color: c.text),
                softWrap: true,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ));
        } else {
          rows.add((k, value(v)));
        }
      }
    }
    if (d != null && hasLiveRules && live != null && live.info != null) {
      final rank = rankingOf(controller.model.catalog, d, live);
      if (rank.isNotEmpty) {
        rows.add(('Ranking', value(rank)));
      }
    }
    final keyW = _keyWidth(t.list).clamp(lx(72), lx(112));
    final rawPlayers = controller.filteredRawPlayers;
    final hideFakes = controller.model.hideFakePlayers;
    final filtered = controller.filteredPlayers;
    final players = filtered.visible;
    final activeRcon = _activeRconFor(r);
    final useRconPlayers = (live?.players ?? const <PlayerInfo>[]).isEmpty && activeRcon != null && activeRcon.players.isNotEmpty;
    final gameKeyId = d?.key ?? f.gameKey;
    final rawCells = playerCells(
      family,
      players,
      times: controller.times,
      gameKey: gameKeyId,
      fakeIndices: hideFakes ? const <int>{} : filtered.hiddenIndices,
    );
    final List<PlayerCells> cells;
    if (hideFakes && filtered.checking && !filtered.bridging && !useRconPlayers) {
      if (_preProofOrderRowKey != r.key) {
        _preProofOrderRowKey = r.key;
        _preProofOrder = const <String, int>{};
      }
      cells = stabilizePreProofOrder(rawCells, _preProofOrder);
      _preProofOrder = <String, int>{for (var i = 0; i < cells.length; i++) cells[i].stableKey: i};
    } else {
      _preProofOrderRowKey = r.key;
      _preProofOrder = const <String, int>{};
      cells = rawCells;
    }
    final validLiveHidden = r.liveHiddenFakesAt(controller.model.mono());
    final serverOffline = !r.online || (controller.tried && !controller.answered);
    final canFade = _ui.playersPanel &&
        FakePlayerFadeTracker.canAnimate(context) &&
        hideFakes &&
        !serverOffline &&
        !useRconPlayers;
    final animateFade = canFade && !filtered.bridging;
    final hiddenCells = (animateFade && filtered.hiddenIndices.isNotEmpty)
        ? FakePlayerFadeTracker.hiddenCellsOf(family, rawPlayers, filtered.hiddenIndices, gameKey: gameKeyId)
        : const <PlayerCells>[];
    final renderedPlayers = _fadeTracker.sync(
      serverKey: r.key,
      animate: animateFade,
      visibleCells: cells,
      hiddenCells: hiddenCells,
      knownGhostNames: (animateFade && filtered.filtering) ? controller.knownGhostNames : const <String>{},
      allowNeutralExits: filtered.hidden > 0 || filtered.filtering,
      provenFiltering: filtered.filtering,
      neutralReleaseGen: controller.preProofNeutralReleaseGen,
      preserveExiting: canFade && filtered.bridging,
    );
    final renderedCells = <PlayerCells>[for (final rp in renderedPlayers) rp.cell];
    final hasFadingRows = _fadeTracker.isAnimating;
    final hasFakeRows = renderedCells.any((p) => p.isFake);
    final playerRowKeys = <String>[for (final p in renderedCells) p.stableKey];
    final playerRowExits = hasFadingRows
        ? <BandRowExit?>[
            for (final rp in renderedPlayers)
              rp.exiting ? (opacity: rp.opacity, heightFactor: rp.heightFactor) : null,
          ]
        : null;
    final playerRowSuffixes = hasFakeRows
        ? <String?>[for (final p in renderedCells) p.isFake ? fakePlayerSuffix : null]
        : null;
    final withTime = ownPlayTime(family);
    final withPing = pingColumn(family, players.isNotEmpty ? players : rawPlayers);
    // 06 S8: Team and Deaths only when the server sends them, the team line over the table
    final columnCells = cells.isNotEmpty ? cells : renderedCells;
    final withTeam = teamColumn(columnCells), withDeaths = deathsColumn(columnCells);
    String trTeam(String name) => switch (name) {
      'Red' || 'Blue' || 'Green' || 'Gold' => tr(name),
      _ => name,
    };
    final teams = teamLine(cells, trTeam: trTeam);
    final listedHumans = cells.where((p) => p.kind == PlayerKind.human).length;
    final classifiedBotRows = cells.where((p) => p.kind == PlayerKind.bot).length;
    final hasClassifiedNonHumans = listedHumans < cells.length;
    final hasFakeDeduction = filtered.hidden > 0 ||
        filtered.detected > 0 ||
        filtered.bridging ||
        (hideFakes && (f.extraBots > 0 || validLiveHidden > 0 || r.hasBackendOrSessionOverride));
    final fakeStatus = (useRconPlayers || serverOffline)
        ? const (kind: FakePlayerStatusKind.none, label: '', tooltip: '', count: 0, spinning: false)
        : fakePlayerHeaderStatus(
            filtered: filtered,
            hideFakePlayers: hideFakes,
            fading: _fadeTracker.isFiltering,
          );
    // 06 S8a: an empty list (no answer, players not listed) or active verification/deduction is no sign of anyone connecting
    final connecting = (rawPlayers.isEmpty || hasFakeDeduction || fakeStatus.spinning)
        ? ''
        : connectingText(
            f.players,
            r.bots,
            listedHumans,
            playersExcludeBots: f.playersExcludeBots,
            listedExcludesBots: hasClassifiedNonHumans,
          );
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
    final caretCodes = usesCaretColorCodes(d);
    final cvarColorCodes = family == 'q3' || family == 'd3' || family == 'qw';
    final infoForMeta = live?.info;
    final metaGamedir = (infoForMeta?.folder ?? '').isNotEmpty
        ? infoForMeta!.folder
        : (f.folder.isNotEmpty ? f.folder : (f.raw?['gamedir'] ?? ''));
    final metaSteamId = infoForMeta?.raw?['steamid'] ?? f.raw?['steamid'] ?? '';
    final metaAppId = f.appId > 0 ? f.appId : (infoForMeta?.appId ?? 0);
    final metaGameId = metaAppId > 0 ? '$metaAppId' : (infoForMeta?.raw?['game_id'] ?? f.raw?['game_id'] ?? '');
    final cvarKey = (r.key, family, gameKeyId, metaGamedir, metaSteamId, metaGameId, caretCodes, cvarColorCodes);
    final bool sameRulesContent;
    final prevRules = _cvarsCacheRawRules;
    if (identical(prevRules, rawRules)) {
      sameRulesContent = true;
    } else if (prevRules != null && prevRules.length == rawRules.length) {
      var eq = true;
      for (var i = 0; i < rawRules.length; i++) {
        if (prevRules[i].$1 != rawRules[i].$1 || prevRules[i].$2 != rawRules[i].$2) {
          eq = false;
          break;
        }
      }
      sameRulesContent = eq;
    } else {
      sameRulesContent = false;
    }
    final List<List<String>> cvars;
    final Set<String> metaNames;
    final List<List<(String, bool, bool)>> cvarTableRows;
    if (sameRulesContent && _cvarsCacheKey == cvarKey) {
      cvars = _cvarsCache;
      metaNames = _metaNamesCache;
      cvarTableRows = _cvarTableRowsCache;
    } else {
      cvars = cvarRows(family, rawRules, gameKey: gameKeyId);
      final metaRows = _metaCvarRows(r, live, cvars);
      final showMeta = cvars.isNotEmpty && metaRows.isNotEmpty;
      metaNames = <String>{for (final mr in metaRows) mr.$1};
      cvarTableRows = <List<(String, bool, bool)>>[
        // Q3/D3/QW cvar values and caret-coded hostnames keep their colours (design: Q3 red)
        for (final cv in cvars)
          <(String, bool, bool)>[
            (cv[1], false, false),
            (cv[2], false, cvarColorCodes || (caretCodes && cv[1].toLowerCase().endsWith('hostname'))),
          ],
        if (showMeta)
          for (final mr in metaRows) <(String, bool, bool)>[(mr.$1, true, false), (mr.$2, true, false)],
      ];
      _cvarsCacheKey = cvarKey;
      _cvarsCacheRawRules = List<(String, String)>.of(rawRules);
      _cvarsCache = cvars;
      _metaNamesCache = metaNames;
      _cvarTableRowsCache = cvarTableRows;
    }
    // a page asked no server for its cvars: no count of them there
    final cvarsSub = cvars.isNotEmpty
        ? '${cvars.length}'
        : (controller.tried && controller.answered && (controller.queries || wardogs) ? '0' : '');
    final withScore = !namesOnlyPlayers(d);
    final withPingLine = !controller.unpinged(r);
    final noPlayerProto = !useRconPlayers && rawPlayers.isEmpty && (family.isEmpty || !hasDirectEndpoint(r));
    final waitingFirstQuery = !controller.tried && controller.queries && controller.misses == 0 && !r.online && withPingLine;
    final headerSummary = playersHeaderSummary(
      rec: f,
      rowHumans: r.humans,
      rowBots: r.bots,
      listedHumans: listedHumans,
      classifiedBotRows: classifiedBotRows,
      hiddenFake: filtered.hidden,
      validLiveHidden: validLiveHidden,
      hideFakePlayers: hideFakes,
      hasBackendOrSessionOverride: r.hasBackendOrSessionOverride,
    );
    final fakeFooter = (useRconPlayers || serverOffline)
        ? const (label: '', tooltip: '')
        : fakePlayerFooterSummary(
            filtered: filtered,
            hideFakePlayers: hideFakes,
            hasVisiblePlayers: cells.isNotEmpty,
            spinning: fakeStatus.spinning,
          );
    final heldCount = !useRconPlayers && !serverOffline ? controller.preProofHeldCount : null;
    final playersCountPart = useRconPlayers
        ? '${activeRcon.players.length} (RCON)'
        : heldCount != null
        ? '$heldCount'
        : (!serverOffline && r.asked)
        ? (headerSummary.nonHiddenBots > 0
            ? tr('${headerSummary.shownHumans} + ${counted(headerSummary.nonHiddenBots, 'bot')}')
            : '${headerSummary.shownHumans}')
        : '';
    final playersConnPart = (!useRconPlayers && !serverOffline && connecting.isNotEmpty)
        ? tr(connecting.replaceAll(RegExp(r' (are|is) connecting'), ' connecting'))
        : '';
    final playersHead = useRconPlayers
        ? playersCountPart
        : serverOffline
        ? ''
        : <String>[
            if (playersCountPart.isNotEmpty) playersCountPart,
            if (fakeStatus.label.isNotEmpty) tr(fakeStatus.label),
            if (playersConnPart.isNotEmpty) playersConnPart,
          ].join(', ');
    final gameKey = d?.key ?? '';
    Widget? playersSubWidget(TextStyle st, Color col) {
      final counts = <String, int>{};
      for (final p in cells) {
        if (p.team.isNotEmpty) {
          counts[p.team] = (counts[p.team] ?? 0) + 1;
        }
      }
      final hasTeamFlags = counts.length >= 2 && counts.keys.any((name) => bf2TeamFlagCode(gameKey, name).isNotEmpty);
      if (!hasTeamFlags && !fakeStatus.spinning) {
        if (fakeStatus.tooltip.isEmpty || playersHead.isEmpty) {
          return null;
        }
        final fullSub = <String>[playersHead, teams].where((x) => x.isNotEmpty).join('   ');
        return HoverTip(
          message: () => tr(fakeStatus.tooltip),
          raw: true,
          child: Label(fullSub, style: st, color: col, ellipsis: true, raw: true),
        );
      }
      final spans = <InlineSpan>[];
      if (fakeStatus.spinning && fakeStatus.label.isNotEmpty) {
        if (playersCountPart.isNotEmpty) {
          spans.add(TextSpan(text: '$playersCountPart, '));
        }
        if (FakePlayerFadeTracker.canAnimate(context)) {
          spans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: EdgeInsets.only(right: m.px(4)),
                child: InlineSpinner(
                  key: const ValueKey<String>('details:players-spinner'),
                  size: m.px(10),
                  color: col,
                ),
              ),
            ),
          );
        }
        spans.add(TextSpan(text: tr(fakeStatus.label)));
        if (playersConnPart.isNotEmpty) {
          spans.add(TextSpan(text: ', $playersConnPart'));
        }
        if (hasTeamFlags) {
          spans.add(const TextSpan(text: '   '));
        } else if (teams.isNotEmpty) {
          spans.add(TextSpan(text: '   $teams'));
        }
      } else if (playersHead.isNotEmpty) {
        spans.add(TextSpan(text: '$playersHead   '));
      }
      if (hasTeamFlags) {
        final sorted = counts.entries.toList()..sort((a, b) => a.value != b.value ? b.value.compareTo(a.value) : a.key.compareTo(b.key));
        void addFlag(String team, {bool before = true}) {
          final code = bf2TeamFlagCode(gameKey, team);
          if (code.isEmpty) {
            return;
          }
          spans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: EdgeInsets.only(left: before ? 0 : 4, right: before ? 4 : 0),
                child: CountryFlag(
                  key: ValueKey<String>('team-flag:$code'),
                  code: code,
                  width: 15,
                  height: 10,
                  collapseWhenMissing: true,
                ),
              ),
            ),
          );
        }

        if (sorted.length == 2) {
          addFlag(sorted[0].key, before: true);
          spans.add(TextSpan(text: '${trTeam(sorted[0].key)} ${sorted[0].value} : ${sorted[1].value} ${trTeam(sorted[1].key)}'));
          addFlag(sorted[1].key, before: false);
        } else {
          var first = true;
          for (final e in sorted.take(4)) {
            if (!first) {
              spans.add(const TextSpan(text: ', '));
            }
            first = false;
            addFlag(e.key, before: true);
            spans.add(TextSpan(text: '${trTeam(e.key)} ${e.value}'));
          }
        }
      }
      final rich = Text.rich(
        TextSpan(style: st.copyWith(color: col), children: spans),
        maxLines: 1,
        softWrap: false,
        overflow: TextOverflow.ellipsis,
      );
      return fakeStatus.tooltip.isNotEmpty
          ? HoverTip(message: () => tr(fakeStatus.tooltip), raw: true, child: rich)
          : rich;
    }
    return LayoutBuilder(
      builder: (context, box) {
        final showP = _ui.playersPanel, showC = _ui.cvarsPanel;
        final isCompact = WebLayoutScope.maybeOf(context)?.isCompact == true;
        if (isCompact && box.maxWidth < 860) {
          final hasRight = showP || showC;
          final infoW = hasRight ? math.min(250.0, math.max(180.0, box.maxWidth * 0.38)) : box.maxWidth;
          final compactKeyW = math.min(keyW, lx(76));
          final compactGraphW = math.max(80.0, infoW - m.px(24));
          final pings = shownPings(controller.model, r, compactGraphW, queries: controller.queries);
          final displayPings = controller.hasLivePing ? visiblePings(controller.livePings, compactGraphW) : pings;
          final playersActive = showP && (_compactTab == 0 || !showC);
          Widget tabBtn(String title, String sub, bool active, VoidCallback onTap, {required Key key, bool rawSub = false, Widget? subWidget}) =>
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
                        if (subWidget != null) ...<Widget>[
                          SizedBox(width: m.px(5)),
                          Flexible(child: subWidget),
                        ] else if (sub.isNotEmpty) ...<Widget>[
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
                : noPlayerProto
                ? <BandColumn>[BandColumn('Name', lx(140), fill: true)]
                : <BandColumn>[
                    BandColumn(
                      'Name',
                      lx(140),
                      fitMax: lx(240),
                      fill: !withScore && !withTeam && !withDeaths && !withTime && !withPing,
                    ),
                    if (withTeam) BandColumn('Team', lx(54)),
                    if (withScore) BandColumn('Score', lx(52), right: true, sorted: true),
                    if (withDeaths) BandColumn('Deaths', lx(50), right: true),
                    if (withTime) BandColumn('Time', lx(68), right: true, tip: timeTip),
                    if (withPing) BandColumn('Ping', lx(44), fitMax: lx(74), right: true),
                  ],
            rows: useRconPlayers
                ? <List<(String, bool, bool)>>[
                    for (final rp in activeRcon.players)
                      <(String, bool, bool)>[(rp.name, false, caretCodes), (rp.id, false, false), (rp.ping, false, false)],
                  ]
                : <List<(String, bool, bool)>>[
                    for (final p in renderedCells)
                      () {
                        final dimRow = p.kind != PlayerKind.human || p.isFake;
                        final shownName = dimRow && caretCodes ? Q3Text.plain(p.name) : p.name;
                        return <(String, bool, bool)>[
                          (shownName, p.unnamed || dimRow, !p.unnamed && !dimRow && caretCodes),
                          if (withTeam) (p.team, dimRow, false),
                          if (withScore) (p.score, dimRow, false),
                          if (withDeaths) (p.deaths, dimRow, false),
                          if (withTime) (p.time, p.estimated || dimRow, false),
                          if (withPing) (p.ping, dimRow, false),
                        ];
                      }(),
                  ],
            rowKeys: useRconPlayers ? null : playerRowKeys,
            rowExits: useRconPlayers ? null : playerRowExits,
            rowSuffixes: useRconPlayers ? null : playerRowSuffixes,
            hint: !useRconPlayers && renderedCells.isEmpty ? controller.playersHint(f.players) : null,
            copyRow: playerRowText,
            rowMenu: const <(String, String Function(List<String>))>[('Copy name', playerName), ('Copy row', playerRowText)],
            onPanelMenu: _panelMenu,
          );
          final compactCvarsW = math.max(0.0, box.maxWidth - infoW - m.px(14) - 2 * BandWell.insetOf(context));
          final cvarsWidget = BandTable(
            key: const ValueKey<String>('table:cvars'),
            id: 'cvars',
            ui: _ui,
            columns: <BandColumn>[
              BandColumn('Name', math.max(lx(110), (compactCvarsW * 0.60).floorToDouble())),
              BandColumn('Value', lx(60), fitMax: lx(360), fill: true),
            ],
            rows: cvarTableRows,
            hint: cvars.isEmpty ? controller.cvarsHint() : null,
            copyRow: cvarRowText,
            extraRowMenu: activeRcon == null || !activeRcon.canEditCvars
                ? null
                : (selectedRows) {
                    final one = selectedRows.length == 1 ? selectedRows.first : null;
                    final isFbReadOnly = activeRcon.protocol == 'BF3' &&
                        one != null &&
                        const <String>{
                          'roundsplayed',
                          'roundstotal',
                          'onlinestate',
                          'ranked',
                          'punkbuster',
                          'password',
                          'uptime',
                          'roundtime',
                        }.contains(one[0].toLowerCase());
                    final isDisplayReadOnly = one != null && _isReadOnlyDisplayCvar(gameKeyId, one[0]);
                    final editable = one != null && one.length >= 2 && !metaNames.contains(one[0]) && !isFbReadOnly && !isDisplayReadOnly;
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
                              child: BandTitle(name: r.row.name, caretCodes: caretCodes),
                            ),
                            if (withPingLine) ...<Widget>[
                              BandGraph(pings: displayPings, width: compactGraphW, height: m.heightPingGraphBand),
                              SizedBox(height: lx(4)),
                              Row(
                                children: <Widget>[
                                  Label('Ping:', style: t.list, color: c.textMuted),
                                  SizedBox(width: lx(4)),
                                  Flexible(
                                    child: Label(
                                      waitingFirstQuery ? '' : (serverOffline ? 'no answer' : pingLine(displayPings)),
                                      key: const ValueKey<String>('details:ping'),
                                      style: t.list,
                                      color: serverOffline ? c.textMuted : c.textSecondary,
                                      ellipsis: true,
                                      raw: waitingFirstQuery || !serverOffline,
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
                            if (!controller.queries && !wardogs) ...<Widget>[
                              if (rows.isNotEmpty)
                                Container(
                                  margin: EdgeInsets.only(top: lx(6), bottom: lx(6)),
                                  height: 1,
                                  color: c.separator,
                                ),
                              DesktopQueryHint(
                                key: const ValueKey<String>('details:snapshot-hint'),
                                text: snapshotDetailsDesktopNote,
                                align: TextAlign.left,
                                ground: c.sidebar,
                                style: t.secondary.copyWith(color: c.kit != null ? c.text : c.textMuted),
                              ),
                            ],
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
                      key: ValueKey<Object>((controller.model.isWardogsRow(r), hasDirectEndpoint(r), Lang.changes.value)),
                      wide: quickActions(r, m, starOnly: false),
                      narrow: _FitNarrowActions(
                        maxWidth: math.max(0.0, infoW - m.px(18)),
                        first: quickActions(r, m, starOnly: true),
                        second: quickActions(r, m, starOnly: true, shortCopy: true),
                        third: quickActions(r, m, starOnly: true, copyWordOnly: true),
                      ),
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
                              subWidget: playersSubWidget(t.secondary, c.textMuted),
                            ),
                          if (showC)
                            tabBtn(
                              'Cvars',
                              cvarsSub,
                              !playersActive,
                              () => setState(() => _compactTab = 1),
                              key: const ValueKey<String>('details:compact-tab-cvars'),
                              rawSub: true,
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
                                  child: playersActive
                                      ? (fakeFooter.label.isEmpty
                                          ? playersWidget
                                          : Column(
                                              crossAxisAlignment: CrossAxisAlignment.stretch,
                                              children: <Widget>[
                                                Expanded(child: playersWidget),
                                                PlayersFooterStrip(
                                                  label: fakeFooter.label,
                                                  tooltip: fakeFooter.tooltip,
                                                  height: m.px(20),
                                                  horizontalPadding: m.px(6),
                                                  borderColor: c.separator,
                                                  textColor: c.textMuted,
                                                  style: t.secondary,
                                                  onSecondaryTapDown: (e) => _panelMenu(e.globalPosition),
                                                ),
                                              ],
                                            ))
                                      : cvarsWidget,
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
        final infoMin = (m.sizeBandInfoMin * ls).roundToDouble();
        final playersMin = (m.sizeBandPlayersMin * ls).roundToDouble();
        final cvarsMin = (m.sizeBandCvarsMin * ls).roundToDouble();
        final mapPreviewMin = lx(200);
        final mapPreviewDesign = lx(212);
        final previewGame = (d != null && d.key.isNotEmpty) ? d.key : f.game;
        final mapSupported = hostHasGames && _ui.mapPreviewPanel && f.map.isNotEmpty && MapPreviewLoader.supportsGame(previewGame);
        final previewImg = mapSupported ? _previewImage : null;
        final wantMapSlot = mapSupported && (previewImg != null || _previewLoading);
        final probeCols = mapSupported && !wantMapSlot
            ? bandColumns(
                w,
                players: showP,
                cvars: showC,
                mapPreview: true,
                info: _dragInfo ?? _ui.bandColumns['info'],
                playersW: _dragPlayers ?? _ui.bandColumns['players'],
                cvarsW: _dragCvars ?? _ui.bandColumns['cvars'],
                gap: gap,
                infoDesign: lx(316),
                playersDesign: lx(300),
                infoMin: infoMin,
                playersMin: playersMin,
                cvarsMin: cvarsMin,
                mapPreviewMin: mapPreviewMin,
                mapPreviewDesign: mapPreviewDesign,
                infoMax: bandGraphWidth(double.infinity),
              )
            : null;
        final cols = bandColumns(
          w,
          players: showP,
          cvars: showC,
          mapPreview: wantMapSlot,
          info: _dragInfo ?? _ui.bandColumns['info'],
          playersW: _dragPlayers ?? _ui.bandColumns['players'],
          cvarsW: _dragCvars ?? _ui.bandColumns['cvars'],
          gap: gap,
          infoDesign: lx(316),
          playersDesign: lx(300),
          infoMin: infoMin,
          playersMin: playersMin,
          cvarsMin: cvarsMin,
          mapPreviewMin: mapPreviewMin,
          mapPreviewDesign: mapPreviewDesign,
          // not wider than its graph (06 S10, 360 at most) unless dragged; no empty gap beside it
          infoMax: bandGraphWidth(double.infinity),
        );
        final canFitMap = mapSupported && (wantMapSlot ? cols.mapPreview > 2 : (probeCols?.mapPreview ?? 0) > 2);
        _scheduleMapPreviewSync(previewGame, r.displayMap, sky: f.raw?['wardogs_sky'] ?? '', canFit: canFitMap);
        final activePlayersMin = cols.mapPreview > 0 ? math.min(playersMin, lx(200)) : playersMin;
        final activeCvarsMin = cols.mapPreview > 0 ? math.min(cvarsMin, lx(180)) : cvarsMin;
        final activeParts = 1 + (showP ? 1 : 0) + (showC ? 1 : 0) + (cols.mapPreview > 0 ? 1 : 0);
        final activeAvail = w - gap * (activeParts - 1);
        final activeMapMin = cols.mapPreview > 0 ? mapPreviewMin : 0.0;
        final maxDragInfo = math.max(
          infoMin,
          activeAvail - (showP ? activePlayersMin : 0.0) - (showC ? activeCvarsMin : 0.0) - activeMapMin,
        );
        final maxDragPlayers = math.max(
          activePlayersMin,
          activeAvail - infoMin - (showC ? activeCvarsMin : 0.0) - activeMapMin,
        );
        final maxDragCvars = math.max(
          activeCvarsMin,
          activeAvail - infoMin - (showP ? activePlayersMin : 0.0) - activeMapMin,
        );
        final graphW = bandGraphWidth(cols.info);
        final pings = shownPings(controller.model, r, cols.info, queries: controller.queries);
        final displayPings = controller.hasLivePing ? visiblePings(controller.livePings, graphW) : pings;
        final x0 = m.px(12);
        final px = x0 + cols.info + gap;
        final cx = (showP ? px + cols.players + gap : px);
        final mx = showC ? cx + cols.cvars + gap : (showP ? px + cols.players + gap : px);
        final tableTop = m.px(32);
        final actionsH = m.px(34);
        final tableH = math.max(0.0, box.maxHeight - tableTop - m.px(36));
        Widget grip(double x, ValueChanged<double> drag, VoidCallback end) => Positioned(
          left: x - m.px(9) - 3,
          top: 3,
          bottom: 0,
          child: ColumnGrip(onDrag: drag, onEnd: end),
        );
        Widget panelHead(String title, String sub, double left, double width, {bool rawSub = false, Widget? subWidget}) => Positioned(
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
                    child: subWidget ?? Label(sub, style: t.secondary, color: c.textMuted, ellipsis: true, raw: rawSub),
                  ),
                ),
              ],
            ),
          ),
        );
        final mapInfo = wantMapSlot && cols.mapPreview > 2 && isL4d2GameName(previewGame) ? l4d2MapInfo(f.map) : null;
        final mapInnerW = math.max(0.0, cols.mapPreview - 2);
        final mapWellH = wantMapSlot && cols.mapPreview > 2 ? tableH : 0.0;
        final infoTop = m.px(30);
        final infoBottom = widget.onJoin == null ? m.px(4) : actionsH;
        final rawInfoH = math.max(0.0, box.maxHeight - infoTop - infoBottom);
        final bandGraphH = math.max(28.0, m.heightPingGraphBand - m.px(8));
        final compactInfoRowH = math.max(m.rowList, m.rowInfo - m.px(2));
        return Stack(
          children: <Widget>[
            if (widget.header != null)
              Positioned(left: m.px(4), top: m.px(6), width: cols.info + m.px(8), child: widget.header!),
            // Info column: name link, ping graph, ping line, label and value rows; scrolls when the band is low.
            Positioned(
              left: x0,
              top: infoTop,
              width: cols.info,
              height: rawInfoH,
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
                          height: lx(22),
                          child: Container(
                            alignment: Alignment.topLeft,
                            padding: EdgeInsets.only(top: m.px(1)),
                            // 06 S0: title style, no underline, one line with "...", the full name as tooltip
                            child: BandTitle(name: r.row.name, caretCodes: caretCodes),
                          ),
                        ),
                        if (withPingLine) ...<Widget>[
                          // S10: 3 px pitch, one bar a second, at most 360 px, left aligned under the name
                          BandGraph(pings: displayPings, width: graphW, height: bandGraphH),
                          SizedBox(height: lx(4)),
                          ConstrainedBox(
                            constraints: BoxConstraints(minHeight: m.rowInfo),
                            child: Row(
                              children: <Widget>[
                                Label('Ping:', style: t.list, color: c.textMuted),
                                SizedBox(width: lx(5)),
                                Flexible(
                                  child: Label(
                                    waitingFirstQuery ? '' : (serverOffline ? 'no answer' : pingLine(displayPings)),
                                    key: const ValueKey<String>('details:ping'),
                                    style: t.list,
                                    color: serverOffline ? c.textMuted : c.textSecondary,
                                    ellipsis: true,
                                    raw: waitingFirstQuery || !serverOffline,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          SizedBox(height: lx(4)),
                        ],
                        for (final (k, v) in rows)
                          ConstrainedBox(
                            constraints: BoxConstraints(minHeight: compactInfoRowH),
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
                        if (!controller.queries && !wardogs) ...<Widget>[
                          if (rows.isNotEmpty)
                            Container(
                              margin: EdgeInsets.only(top: lx(6), bottom: lx(6)),
                              height: 1,
                              color: c.separator,
                            ),
                          DesktopQueryHint(
                            key: const ValueKey<String>('details:snapshot-hint'),
                            text: snapshotDetailsDesktopNote,
                            align: TextAlign.left,
                            ground: c.sidebar,
                            style: t.secondary.copyWith(color: c.kit != null ? c.text : c.textMuted),
                          ),
                        ],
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
                // 06 S12a: where the names do not fit, fall back to star-only Favorite and shorter Copy IP labels
                child: FitFirst(
                  // another name on the copy button measures again
                  key: ValueKey<Object>((controller.model.isWardogsRow(r), hasDirectEndpoint(r), Lang.changes.value)),
                  wide: quickActions(r, m, starOnly: false),
                  narrow: _FitNarrowActions(
                    maxWidth: cols.info,
                    first: quickActions(r, m, starOnly: true),
                    second: quickActions(r, m, starOnly: true, shortCopy: true),
                    third: quickActions(r, m, starOnly: true, copyWordOnly: true),
                  ),
                ),
              ),
            if (showP && cols.players > 2 * BandWell.insetOf(context)) ...<Widget>[
              panelHead(
                'Players',
                <String>[playersHead, teams].where((x) => x.isNotEmpty).join('   '),
                px,
                cols.players,
                rawSub: true,
                subWidget: playersSubWidget(t.secondary, c.textMuted),
              ),
              // the table sits in a sunken well with the list background
              Positioned(left: px, top: tableTop, width: cols.players, height: tableH, child: const BandWell()),
              Positioned(
                left: px + BandWell.insetOf(context),
                top: tableTop + 1,
                width: cols.players - 2 * BandWell.insetOf(context),
                height: math.max(0.0, tableH - 2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Expanded(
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
                            : noPlayerProto
                            ? <BandColumn>[BandColumn('Name', lx(160), fill: true)]
                            : <BandColumn>[
                                BandColumn(
                                  'Name',
                                  lx(160),
                                  fitMax: lx(260),
                                  fill: !withScore && !withTeam && !withDeaths && !withTime && !withPing,
                                ),
                                if (withTeam) BandColumn('Team', lx(58)),
                                if (withScore) BandColumn('Score', lx(56), right: true, sorted: true),
                                if (withDeaths) BandColumn('Deaths', lx(54), right: true),
                                if (withTime) BandColumn('Time', lx(74), right: true, tip: timeTip),
                                if (withPing) BandColumn('Ping', lx(46), fitMax: lx(74), right: true),
                              ],
                        rows: useRconPlayers
                            ? <List<(String, bool, bool)>>[
                                for (final rp in activeRcon.players)
                                  <(String, bool, bool)>[
                                    (rp.name, false, caretCodes),
                                    (rp.id, false, false),
                                    (rp.ping, false, false),
                                  ],
                              ]
                            : <List<(String, bool, bool)>>[
                                for (final p in renderedCells)
                                  () {
                                    final dimRow = p.kind != PlayerKind.human || p.isFake;
                                    final shownName = dimRow && caretCodes ? Q3Text.plain(p.name) : p.name;
                                    return <(String, bool, bool)>[
                                      (shownName, p.unnamed || dimRow, !p.unnamed && !dimRow && caretCodes),
                                      if (withTeam) (p.team, dimRow, false),
                                      if (withScore) (p.score, dimRow, false),
                                      if (withDeaths) (p.deaths, dimRow, false),
                                      if (withTime) (p.time, p.estimated || dimRow, false),
                                      if (withPing) (p.ping, dimRow, false),
                                    ];
                                  }(),
                              ],
                        rowKeys: useRconPlayers ? null : playerRowKeys,
                        rowExits: useRconPlayers ? null : playerRowExits,
                        rowSuffixes: useRconPlayers ? null : playerRowSuffixes,
                        hint: !useRconPlayers && renderedCells.isEmpty ? controller.playersHint(f.players) : null,
                        copyRow: playerRowText,
                        rowMenu: const <(String, String Function(List<String>))>[('Copy name', playerName), ('Copy row', playerRowText)],
                        onPanelMenu: _panelMenu,
                      ),
                    ),
                    if (fakeFooter.label.isNotEmpty)
                      PlayersFooterStrip(
                        label: fakeFooter.label,
                        tooltip: fakeFooter.tooltip,
                        height: m.px(20),
                        horizontalPadding: m.px(6),
                        borderColor: c.separator,
                        textColor: c.textMuted,
                        style: t.secondary,
                        onSecondaryTapDown: (e) => _panelMenu(e.globalPosition),
                      ),
                  ],
                ),
              ),
            ],
            if (showC && cols.cvars > 2 * BandWell.insetOf(context)) ...<Widget>[
              panelHead('Cvars', cvarsSub, cx, cols.cvars, rawSub: true),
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
                    BandColumn(
                      'Name',
                      math.max(lx(96), ((cols.cvars - 2 * BandWell.insetOf(context)) * 0.62).floorToDouble()),
                    ),
                    BandColumn('Value', lx(60), fitMax: lx(420), fill: true),
                  ],
                  rows: cvarTableRows,
                  // S9: one centred dim line in the band
                  hint: cvars.isEmpty ? controller.cvarsHint() : null,
                  copyRow: cvarRowText,
                  extraRowMenu: activeRcon == null || !activeRcon.canEditCvars
                      ? null
                      : (selectedRows) {
                          final one = selectedRows.length == 1 ? selectedRows.first : null;
                          final isFbReadOnly = activeRcon.protocol == 'BF3' &&
                              one != null &&
                              const <String>{
                                'roundsplayed',
                                'roundstotal',
                                'onlinestate',
                                'ranked',
                                'punkbuster',
                                'password',
                                'uptime',
                                'roundtime',
                              }.contains(one[0].toLowerCase());
                          final isDisplayReadOnly = one != null && _isReadOnlyDisplayCvar(gameKeyId, one[0]);
                          final editable = one != null && one.length >= 2 && !metaNames.contains(one[0]) && !isFbReadOnly && !isDisplayReadOnly;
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
            if (wantMapSlot && cols.mapPreview > 2) ...<Widget>[
              panelHead('Map', '', mx, cols.mapPreview),
              Positioned(
                left: mx,
                top: tableTop,
                width: cols.mapPreview,
                height: mapWellH,
                child: const BandWell(),
              ),
              Positioned(
                left: mx + 1,
                top: tableTop + 1,
                width: mapInnerW,
                height: math.max(0.0, mapWellH - 2),
                child: previewImg != null
                    ? MapPreviewPanel(
                        image: previewImg,
                        rawMap: f.map,
                        info: mapInfo,
                        onPanelMenu: _panelMenu,
                      )
                    : GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onSecondaryTapDown: (e) => _panelMenu(e.globalPosition),
                        child: const SizedBox.expand(),
                      ),
              ),
            ],
            if (showP)
              grip(px, (dx) {
                setState(() => _dragInfo = ((_dragInfo ?? cols.info) + dx).clamp(infoMin, maxDragInfo));
              }, () {
                final clamped = (_dragInfo ?? cols.info).clamp(infoMin, maxDragInfo);
                _ui.setBandColumn('info', clamped);
                setState(() => _dragInfo = null);
              }),
            if (showC)
              grip(
                cx,
                showP
                    ? (dx) => setState(() => _dragPlayers = ((_dragPlayers ?? cols.players) + dx).clamp(activePlayersMin, maxDragPlayers))
                    : (dx) => setState(() => _dragInfo = ((_dragInfo ?? cols.info) + dx).clamp(infoMin, maxDragInfo)),
                () {
                  if (showP) {
                    _ui.setBandColumn('players', (_dragPlayers ?? cols.players).clamp(activePlayersMin, maxDragPlayers));
                  } else {
                    _ui.setBandColumn('info', (_dragInfo ?? cols.info).clamp(infoMin, maxDragInfo));
                  }
                  setState(() => _dragPlayers = _dragInfo = null);
                },
              ),
            if (wantMapSlot && cols.mapPreview > 2)
              grip(
                mx,
                showC
                    ? (dx) => setState(() => _dragCvars = ((_dragCvars ?? cols.cvars) + dx).clamp(activeCvarsMin, maxDragCvars))
                    : showP
                    ? (dx) => setState(() => _dragPlayers = ((_dragPlayers ?? cols.players) + dx).clamp(activePlayersMin, maxDragPlayers))
                    : (dx) => setState(() => _dragInfo = ((_dragInfo ?? cols.info) + dx).clamp(infoMin, maxDragInfo)),
                () {
                  if (showC) {
                    _ui.setBandColumn('cvars', (_dragCvars ?? cols.cvars).clamp(activeCvarsMin, maxDragCvars));
                  } else if (showP) {
                    _ui.setBandColumn('players', (_dragPlayers ?? cols.players).clamp(activePlayersMin, maxDragPlayers));
                  } else {
                    _ui.setBandColumn('info', (_dragInfo ?? cols.info).clamp(infoMin, maxDragInfo));
                  }
                  setState(() => _dragCvars = _dragPlayers = _dragInfo = null);
                },
              ),
          ],
        );
      },
    );
  }
}

/// Multi-step fallback inside [FitFirst.narrow]: tries [first], then [second], then [third] against [maxWidth].
class _FitNarrowActions extends StatefulWidget {
  const _FitNarrowActions({required this.maxWidth, required this.first, required this.second, required this.third});

  final double maxWidth;
  final Widget first;
  final Widget second;
  final Widget third;

  @override
  State<_FitNarrowActions> createState() => _FitNarrowActionsState();
}

class _FitNarrowActionsState extends State<_FitNarrowActions> {
  double? _w1;
  double? _w2;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _w1 = null;
    _w2 = null;
  }

  void _noteW1(double w, double room) {
    if (_w1 == w) return;
    _w1 = w;
    if (w > room) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
  }

  void _noteW2(double w, double room) {
    if (_w2 == w) return;
    _w2 = w;
    if (w > room) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    RehlswTheme.metricsOf(context);
    final room = widget.maxWidth;
    if (_w1 != null && _w1! > room) {
      if (_w2 != null && _w2! > room) {
        return _MeasureActionWidth(onWidth: (_) {}, child: widget.third);
      }
      return _MeasureActionWidth(onWidth: (w) => _noteW2(w, room), child: widget.second);
    }
    return _MeasureActionWidth(onWidth: (w) => _noteW1(w, room), child: widget.first);
  }
}

class _MeasureActionWidth extends SingleChildRenderObjectWidget {
  const _MeasureActionWidth({required this.onWidth, super.child});

  final void Function(double width) onWidth;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderActionWidth(onWidth);

  @override
  void updateRenderObject(BuildContext context, _RenderActionWidth renderObject) => renderObject.onWidth = onWidth;
}

class _RenderActionWidth extends RenderProxyBox {
  _RenderActionWidth(this.onWidth);

  void Function(double width) onWidth;

  @override
  void performLayout() {
    final c = child!;
    c.layout(BoxConstraints(maxHeight: constraints.maxHeight), parentUsesSize: true);
    onWidth(c.size.width);
    size = constraints.constrain(c.size);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    context.pushClipRect(needsCompositing, offset, Offset.zero & size, (pc, o) => pc.paintChild(child!, o));
  }
}
