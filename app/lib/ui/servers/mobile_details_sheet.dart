import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart'
    show GameDef, LiveResult, PlayerInfo, cvarRows, detailLines, rankingOf;

import '../../core/band_data.dart';
import '../../core/geo_service.dart';
import '../../core/host_caps.dart' show hostHasQueries, needsDesktopQueriesNote;
import '../../core/lang.dart';
import '../../core/rows.dart';
import '../../core/servers_model.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/desktop_app.dart' show DesktopQueryHint;
import '../widgets/menus.dart';
import '../widgets/paint.dart';
import 'bottom_parts.dart' show footerTr;
import 'country_flag.dart';
import 'details_band.dart' show DetailsController, bandGameText;
import 'mobile_game_picker.dart' show MobileDragHandle, MobileSheetCloseButton, MobileSheetFrame, compactMutedInk;
import 'server_list.dart' show ServerName;

/// Slide-up bottom sheet showing full server details, actions, players, and cvars on mobile.
class MobileDetailsSheet extends StatefulWidget {
  const MobileDetailsSheet({
    super.key,
    required this.row,
    required this.model,
    required this.controller,
    required this.onClose,
    required this.onConnect,
    required this.onCopyAddress,
    required this.onCopyLink,
    required this.onAddedToList,
  });

  final ListRow row;
  final ServersModel model;
  final DetailsController controller;
  final VoidCallback onClose;
  final ValueChanged<ListRow> onConnect;
  final ValueChanged<ListRow> onCopyAddress;
  final ValueChanged<ListRow> onCopyLink;
  final void Function(String list, List<ListRow> rows) onAddedToList;

  @override
  State<MobileDetailsSheet> createState() => _MobileDetailsSheetState();
}

class _MobileDetailsSheetState extends State<MobileDetailsSheet> {
  int _tab = 0;
  double _dragDy = 0;
  Timer? _noteWake;
  final GlobalKey _addToListKey = GlobalKey();

  @override
  void dispose() {
    _noteWake?.cancel();
    super.dispose();
  }

  ListRow _resolveRow(ServersModel model) {
    final key = widget.row.key;
    final sel = model.selected;
    if (sel != null && sel.key == key) {
      return sel;
    }
    for (final candidate in model.view) {
      if (candidate.key == key) {
        return candidate;
      }
    }
    return widget.row;
  }

  void _wakeNote(ServersModel model) {
    _noteWake?.cancel();
    final left = model.noteLeft;
    _noteWake = left == null
        ? null
        : Timer(left + const Duration(milliseconds: 1), () {
            if (mounted) {
              setState(() {});
            }
          });
  }

  void _openAddToListMenu() {
    final box = _addToListKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) {
      return;
    }
    final model = widget.model;
    final row = _resolveRow(model);
    showMenuAt(
      context,
      box.localToGlobal(Offset(0, box.size.height + 2)),
      <MenuEntry>[
        for (final l in model.lists.names)
          MenuEntry(l, raw: true, onTap: () => widget.onAddedToList(l, <ListRow>[row])),
        const MenuEntry.separator(),
        MenuEntry(
          'New list...',
          onTap: () {
            final n = model.newList();
            if (n != null) {
              widget.onAddedToList(n, <ListRow>[row]);
            }
          },
        ),
      ],
      minWidth: 180,
      anchorRect: box.localToGlobal(Offset.zero) & box.size,
      openerToken: _addToListKey,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final t = RehlswTheme.textOf(context);
    return MobileSheetFrame(
      sheetKey: const ValueKey<String>('mobile:details-sheet'),
      maxHeightFactor: 0.84,
      minHeight: 240,
      onClose: widget.onClose,
      child: ListenableBuilder(
        listenable: Listenable.merge(<Listenable>[
          widget.controller,
          widget.model,
          widget.model.rowsTick,
          GeoService.instance,
        ]),
        builder: (context, _) => _buildContent(c, t),
      ),
    );
  }

  Widget _buildContent(RehlswColors c, RehlswTextStyles t) {
    final model = widget.model;
    final ctl = widget.controller;
    final r = _resolveRow(model);
    final f = r.rec;
    final d = model.catalog.byName(f.game);
    final live = ctl.row?.key == r.key ? ctl.live : null;
    final muted = compactMutedInk(c);
    _wakeNote(model);
    final note = model.note;
    final family = d?.family ?? '';
    final details = d != null && live != null && live.info != null
        ? detailLines(model.catalog, d, live)
        : (r.asked && r.online ? baselineDetailLines(model.catalog, d, f) : const <(String, String)>[]);
    String? detail(String k) => details.where((x) => x.$1 == k).map((x) => x.$2).firstOrNull;
    final rwBaseGame = (live?.rehldsWon ?? f.rehldsWon)?.baseVersionNormalized ?? '';
    final gameText = rwBaseGame.isNotEmpty
        ? rwBaseGame
        : bandGameText(
            model.catalog,
            d,
            model.gameCellOf(r),
            detail('Mod') ?? (d?.family == 'q3' ? f.folder : ''),
            detail('Mode') ?? '',
            f.mode,
          );
    final countryCode = model.countryCodeOf(r);
    final showFlag = countryCode.isNotEmpty && (GeoService.instance.enabled || model.isWardogsRow(r));
    final wardogs = model.isWardogsRow(r);
    final isFav = model.isFavorite(r);
    final isLists = model.tab == ServersTab.lists;
    final isHistory = model.tab == ServersTab.history;

    final players = live?.players ?? const <PlayerInfo>[];
    final cells = playerCells(family, players, times: ctl.times);
    final cvars = cvarRows(family, live?.rules ?? const <(String, String)>[]);
    final playersTabLabel = players.isNotEmpty
        ? '${tr('Players')} (${players.length})'
        : (ctl.tried && ctl.queries ? '${tr('Players')} (0)' : tr('Players'));
    final cvarsTabLabel = cvars.isNotEmpty
        ? '${tr('Cvars')} (${cvars.length})'
        : (ctl.tried && (ctl.queries || wardogs) ? '${tr('Cvars')} (0)' : tr('Cvars'));

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragStart: (_) => _dragDy = 0,
          onVerticalDragUpdate: (d) => _dragDy += d.delta.dy,
          onVerticalDragEnd: (_) {
            if (_dragDy > 48) {
              widget.onClose();
            }
            _dragDy = 0;
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const MobileDragHandle(),
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          ServerName(
                            r.row.name,
                            key: const ValueKey<String>('mobile-details:name'),
                            style: t.name.copyWith(fontSize: 14, height: 1.3),
                            color: c.text,
                            red: c.q3red,
                            wrap: true,
                          ),
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: <Widget>[
                              GameIcon(model.iconOfRow(r)),
                              Label(gameText, style: t.secondary, color: c.textSecondary, raw: true),
                              if (showFlag) CountryFlag(code: countryCode, width: 18, height: 12, listen: false),
                              Label(r.address, style: t.secondary, color: muted, raw: true),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    MobileSheetCloseButton(
                      key: const ValueKey<String>('mobile-details:close'),
                      onTap: widget.onClose,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
          child: Row(
            children: <Widget>[
              SkinButton(
                key: const ValueKey<String>('mobile-details:connect'),
                label: 'Connect',
                icon: RehlswIcon.connect,
                kind: ButtonKind.primary,
                heightPx: 40,
                onTap: () => widget.onConnect(r),
              ),
              const SizedBox(width: 8),
              SkinButton(
                key: const ValueKey<String>('mobile-details:copy'),
                label: wardogs ? 'Copy join code' : 'Copy IP address',
                heightPx: 40,
                onTap: () => widget.onCopyAddress(r),
              ),
              const SizedBox(width: 8),
              SkinButton(
                key: const ValueKey<String>('mobile-details:favorite'),
                label: 'Favorite',
                icon: isFav ? RehlswIcon.star : RehlswIcon.starOutline,
                toggle: true,
                on: isFav,
                heightPx: 40,
                onTap: () => model.toggleFavorite(r),
              ),
              const SizedBox(width: 8),
              if (isLists)
                SkinButton(
                  key: const ValueKey<String>('mobile-details:remove-list'),
                  label: 'Remove from list',
                  heightPx: 40,
                  onTap: () {
                    model.removeFromList(<ListRow>[r]);
                    widget.onClose();
                  },
                )
              else
                SkinButton(
                  key: _addToListKey,
                  label: 'Add to list',
                  icon: RehlswIcon.add,
                  heightPx: 40,
                  onTap: _openAddToListMenu,
                ),
              const SizedBox(width: 8),
              SkinButton(
                key: const ValueKey<String>('mobile-details:copy-link'),
                label: 'Copy server link',
                heightPx: 40,
                onTap: () => widget.onCopyLink(r),
              ),
              const SizedBox(width: 8),
              SkinButton(
                key: const ValueKey<String>('mobile-details:refresh'),
                label: 'Refresh',
                icon: RehlswIcon.refresh,
                heightPx: 40,
                onTap: () => unawaited(ctl.refresh()),
              ),
              if (!isLists) ...<Widget>[
                const SizedBox(width: 8),
                SkinButton(
                  key: const ValueKey<String>('mobile-details:ignore'),
                  label: 'Ignore server',
                  heightPx: 40,
                  onTap: () {
                    model.ignore(<ListRow>[r]);
                    widget.onClose();
                  },
                ),
              ],
              if (isHistory) ...<Widget>[
                const SizedBox(width: 8),
                SkinButton(
                  key: const ValueKey<String>('mobile-details:remove-history'),
                  label: 'Remove server',
                  heightPx: 40,
                  onTap: () {
                    model.removeFromHistory(<ListRow>[r]);
                    widget.onClose();
                  },
                ),
              ],
            ],
          ),
        ),
        if (note.isNotEmpty)
          Container(
            key: const ValueKey<String>('mobile-details:note'),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(
              color: c.sidebar,
              border: Border(top: BorderSide(color: c.separator)),
            ),
            child: Label(footerTr(note), style: t.secondary, color: c.textSecondary, ellipsis: true, raw: true),
          ),
        DecoratedBox(
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.separator))),
          child: Row(
            children: <Widget>[
              _UnderlineTab(
                key: const ValueKey<String>('mobile-details:tab-info'),
                label: tr('Info'),
                active: _tab == 0,
                onTap: () => setState(() => _tab = 0),
              ),
              _UnderlineTab(
                key: const ValueKey<String>('mobile-details:tab-players'),
                label: playersTabLabel,
                active: _tab == 1,
                onTap: () => setState(() => _tab = 1),
              ),
              _UnderlineTab(
                key: const ValueKey<String>('mobile-details:tab-cvars'),
                label: cvarsTabLabel,
                active: _tab == 2,
                onTap: () => setState(() => _tab = 2),
              ),
            ],
          ),
        ),
        Flexible(
          child: ColoredBox(
            color: c.list,
            child: switch (_tab) {
              0 => _buildInfoTab(c, t, r, gameText, detail, d, live),
              1 => _buildPlayersTab(c, t, family, players, cells, ctl.playersHint(f.players), wardogs),
              _ => _buildCvarsTab(c, t, cvars, ctl.cvarsHint(), wardogs),
            },
          ),
        ),
      ],
    );
  }

  Widget _buildInfoTab(
    RehlswColors c,
    RehlswTextStyles t,
    ListRow r,
    String gameText,
    String? Function(String) detail,
    GameDef? d,
    LiveResult? live,
  ) {
    final f = r.rec;
    final infoRows = <(String, String)>[
      ('Game', gameText),
      ('Players', r.row.playersWithQueue),
      if (f.map.isNotEmpty) ('Map', f.map),
      (widget.model.isWardogsRow(r) ? 'Join Code' : 'IP address', r.address),
      for (final k in const <String>['Limits', 'Version', 'Clients', 'AddOns', 'Mutators', 'Anticheat'])
        if (detail(k) ?? (k == 'Version' ? detail('Server version') : null) case final String v)
          if (v.isNotEmpty) (k, trValue(v)),
    ];
    if (d != null && live != null && live.info != null) {
      final rank = rankingOf(widget.model.catalog, d, live);
      if (rank.isNotEmpty) {
        infoRows.add(('Ranking', trValue(rank)));
      }
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (final (k, v) in infoRows)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 7),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.separator))),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  SizedBox(width: 96, child: Label(k, style: t.body, color: compactMutedInk(c), ellipsis: true)),
                  const SizedBox(width: 8),
                  Expanded(child: PText(v, raw: true, style: t.body.copyWith(color: c.text), softWrap: true)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildEmptyHint(Widget child) => LayoutBuilder(
    builder: (context, box) => SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: box.maxHeight > 40 ? box.maxHeight - 40 : 0),
        child: Center(child: child),
      ),
    ),
  );

  Widget _buildPlayersTab(
    RehlswColors c,
    RehlswTextStyles t,
    String family,
    List<PlayerInfo> players,
    List<PlayerCells> cells,
    String? hint,
    bool wardogs,
  ) {
    if (players.isEmpty) {
      if (!hostHasQueries && !wardogs || hint == needsDesktopQueriesNote) {
        return _buildEmptyHint(const DesktopQueryHint());
      }
      return _buildEmptyHint(
        PText(hint ?? 'Nobody is playing.', textAlign: TextAlign.center, style: t.body.copyWith(color: compactMutedInk(c))),
      );
    }
    final withPing = pingColumn(family, players);
    final withTeam = teamColumn(cells);
    final withDeaths = deathsColumn(cells);
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      itemCount: cells.length,
      itemBuilder: (context, i) {
        final p = cells[i];
        final meta = <String>[
          if (withTeam && p.team.isNotEmpty) p.team,
          if (p.score.isNotEmpty) p.score,
          if (withDeaths && p.deaths.isNotEmpty) p.deaths,
          if (p.time.isNotEmpty) p.time,
          if (withPing && p.ping.isNotEmpty) '${p.ping} ms',
        ].join('  ');
        return Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.separator))),
          child: Row(
            children: <Widget>[
              Expanded(
                child: ServerName(p.name, style: t.body, color: c.text, red: c.q3red, tidy: true, ellipsis: true),
              ),
              if (meta.isNotEmpty) ...<Widget>[
                const SizedBox(width: 8),
                Label(meta, style: t.secondary, color: c.textSecondary, raw: true),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildCvarsTab(
    RehlswColors c,
    RehlswTextStyles t,
    List<List<String>> cvars,
    String? hint,
    bool wardogs,
  ) {
    if (cvars.isEmpty) {
      if (!hostHasQueries && !wardogs || hint == needsDesktopQueriesNote) {
        return _buildEmptyHint(const DesktopQueryHint());
      }
      return _buildEmptyHint(
        PText(hint ?? 'This server sends no cvars.', textAlign: TextAlign.center, style: t.body.copyWith(color: compactMutedInk(c))),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      itemCount: cvars.length,
      itemBuilder: (context, i) {
        final cv = cvars[i];
        return Container(
          padding: const EdgeInsets.symmetric(vertical: 7),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.separator))),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SizedBox(width: 132, child: Label(cv[1], style: t.body, color: c.textSecondary, ellipsis: true, raw: true)),
              const SizedBox(width: 8),
              Expanded(child: PText(cv[2], raw: true, style: t.body.copyWith(color: c.text), softWrap: true)),
            ],
          ),
        );
      },
    );
  }
}

class _UnderlineTab extends StatelessWidget {
  const _UnderlineTab({super.key, required this.label, required this.active, required this.onTap});

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final t = RehlswTheme.textOf(context);
    return Expanded(
      child: Interactive(
        onTap: onTap,
        builder: (context, s) => Container(
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: s == Pointer.hover ? c.hover : null,
            border: Border(bottom: BorderSide(color: active ? c.indicator : c.fixedTransparent, width: 2)),
          ),
          child: Label(label, style: active ? t.bodyBold : t.body, color: active ? c.text : c.textSecondary, ellipsis: true, raw: true),
        ),
      ),
    );
  }
}
