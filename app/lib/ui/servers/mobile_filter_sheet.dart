import 'package:flutter/widgets.dart';

import '../../core/host_caps.dart' show hostHasQueries;
import '../../core/servers_model.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/field.dart';
import '../widgets/menus.dart';
import '../widgets/paint.dart';
import 'filter_typing.dart';
import 'mobile_game_picker.dart' show MobileDragHandle, MobileSheetCloseButton, MobileSheetFrame, compactMutedInk;
import 'players_filter_box.dart';
import 'region_icon.dart';

/// Slide-up bottom sheet with touch-friendly filter controls bound to [ServersModel].
class MobileFilterSheet extends StatefulWidget {
  const MobileFilterSheet({
    super.key,
    required this.model,
    required this.onClose,
  });

  final ServersModel model;
  final VoidCallback onClose;

  @override
  State<MobileFilterSheet> createState() => _MobileFilterSheetState();
}

class _MobileFilterSheetState extends State<MobileFilterSheet> {
  late FilterTyping _typing = FilterTyping(widget.model);
  late PlayersRangeController _playersRange = PlayersRangeController(widget.model);
  double _dragDy = 0;

  void _close() {
    _typing.flush();
    _playersRange.flush();
    widget.onClose();
  }

  @override
  void didUpdateWidget(MobileFilterSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.model, widget.model)) {
      _typing
        ..flush()
        ..dispose();
      _typing = FilterTyping(widget.model);
      _playersRange
        ..flush()
        ..dispose();
      _playersRange = PlayersRangeController(widget.model);
    }
  }

  @override
  void dispose() {
    _typing.flush();
    _typing.dispose();
    _playersRange.flush();
    _playersRange.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final t = RehlswTheme.textOf(context);
    final md = widget.model;
    return MobileSheetFrame(
      sheetKey: const ValueKey<String>('mobile:filter-sheet'),
      maxHeightFactor: 0.82,
      minHeight: 260,
      onClose: _close,
      child: ListenableBuilder(
        listenable: Listenable.merge(<Listenable>[md, md.rowsTick]),
        builder: (context, _) => _buildBody(c, t, md),
      ),
    );
  }

  Widget _buildBody(RehlswColors c, RehlswTextStyles t, ServersModel md) {
    final count = md.view.length;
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
              _close();
            }
            _dragDy = 0;
          },
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.separator))),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const MobileDragHandle(),
                const SizedBox(height: 6),
                Row(
                  children: <Widget>[
                    Label('Filters', style: t.title, color: c.text),
                    const SizedBox(width: 8),
                    Label('($count)', style: t.secondary, color: compactMutedInk(c), raw: true),
                    const Spacer(),
                    MobileSheetCloseButton(
                      key: const ValueKey<String>('mobile-filter:close-x'),
                      onTap: _close,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _FieldRow(
                  label: 'Name',
                  child: SkinField(
                    key: const ValueKey<String>('mobile-filter:name'),
                    controller: _typing.name,
                    placeholder: 'any',
                    heightPx: 40,
                    maxLength: 100,
                    onChanged: _typing.typeName,
                    onSubmitted: _typing.submitName,
                  ),
                ),
                const SizedBox(height: 10),
                _FieldRow(
                  label: 'Map',
                  child: SkinField(
                    key: const ValueKey<String>('mobile-filter:map'),
                    controller: _typing.map,
                    placeholder: 'any',
                    heightPx: 40,
                    maxLength: 100,
                    onChanged: _typing.typeMap,
                    onSubmitted: _typing.submitMap,
                  ),
                ),
                const SizedBox(height: 10),
                _TouchChoiceRow(
                  key: const ValueKey<String>('mobile-filter:mode'),
                  label: 'Mode',
                  value: md.fMode.isEmpty ? 'All' : md.fMode,
                  choices: md.modes,
                  rawChoices: md.isWardogsGame,
                  onChanged: (v) => md.setFilters(mode: v == 'All' ? '' : v),
                ),
                if (md.geoRegionFilterAvailable) ...<Widget>[
                  const SizedBox(height: 10),
                  _TouchChoiceRow(
                    key: const ValueKey<String>('mobile-filter:region'),
                    label: md.geoCountryFilterActive ? 'Country' : 'Region',
                    value: md.geoCountryFilterActive ? md.selectedGeoCountry : md.selectedGeoRegion,
                    choices: md.geoCountryFilterActive ? md.geoCountries : md.geoRegions,
                    rawChoices: md.isWardogsGame || md.geoCountryFilterActive,
                    leadingOf: (c) => geoFilterLeading(c, byCountry: md.geoCountryFilterActive),
                    onChanged: md.geoCountryFilterActive
                        ? (v) => md.setFilters(geoCountry: v == 'All' ? '' : v)
                        : (v) => md.setFilters(geoRegion: v == 'All' ? '' : v),
                  ),
                ],
                const SizedBox(height: 10),
                _TouchChoiceRow(
                  key: const ValueKey<String>('mobile-filter:version'),
                  label: 'Version',
                  value: md.fVersion.isEmpty ? 'All' : md.fVersion,
                  choices: md.versions,
                  onChanged: (v) => md.setFilters(version: v == 'All' ? '' : v),
                ),
                const SizedBox(height: 10),
                _MobilePlayersRange(
                  model: md,
                  range: _playersRange,
                ),
                const SizedBox(height: 10),
                DecoratedBox(
                  decoration: BoxDecoration(border: Border(top: BorderSide(color: c.separator))),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      _TouchCheckRow(
                        key: const ValueKey<String>('mobile-filter:not-full'),
                        label: 'Server not full',
                        checked: md.fNotFull,
                        onChanged: (v) => md.setFilters(notFull: v),
                      ),
                      _TouchCheckRow(
                        key: const ValueKey<String>('mobile-filter:has-players'),
                        label: 'Has users playing',
                        checked: md.fHasPlayers,
                        onChanged: (v) => md.setFilters(hasPlayers: v),
                      ),
                      _TouchCheckRow(
                        key: const ValueKey<String>('mobile-filter:no-password'),
                        label: 'Is not password protected',
                        checked: md.fNoPassword,
                        onChanged: (v) => md.setFilters(noPassword: v),
                      ),
                      if (md.isWardogsGame) ...<Widget>[
                        _TouchCheckRow(
                          label: 'Limited Gear',
                          raw: true,
                          checked: md.fWdLimitedGear,
                          onChanged: (v) => md.setFilters(wdLimitedGear: v),
                        ),
                        _TouchCheckRow(
                          label: 'Infantry Only',
                          raw: true,
                          checked: md.fWdInfantryOnly,
                          onChanged: (v) => md.setFilters(wdInfantryOnly: v),
                        ),
                        _TouchCheckRow(
                          label: 'Hardcore',
                          raw: true,
                          checked: md.fWdHardcore,
                          onChanged: (v) => md.setFilters(wdHardcore: v),
                        ),
                      ] else ...<Widget>[
                        if (md.l4d2OfficialFilterAvailable)
                          _TouchCheckRow(
                            key: const ValueKey<String>('mobile-filter:l4d2-official'),
                            label: 'Official Valve servers',
                            checked: md.fL4d2Official,
                            onChanged: (v) => md.setFilters(l4d2Official: v),
                          )
                        else
                          _TouchCheckRow(
                            key: const ValueKey<String>('mobile-filter:no-bots'),
                            label: 'No bots',
                            checked: md.fNoBots,
                            onChanged: (v) => md.setFilters(noBots: v),
                          ),
                        _TouchCheckRow(
                          key: const ValueKey<String>('mobile-filter:hide-dead'),
                          label: 'Hide unresponsive',
                          checked: md.hideDead,
                          onChanged: (v) => md.setFilters(dead: v),
                        ),
                        if (md.tab == ServersTab.internet)
                          _TouchCheckRow(
                            key: const ValueKey<String>('mobile-filter:hide-fake'),
                            label: 'Hide fake servers',
                            checked: md.hideFake,
                            onChanged: (v) => md.setFilters(fake: v),
                          ),
                        if (hostHasQueries || md.tab == ServersTab.internet)
                          _TouchCheckRow(
                            key: const ValueKey<String>('mobile-filter:hide-fake-players'),
                            label: 'Hide fake players',
                            checked: md.hideFakePlayers,
                            onChanged: md.setHideFakePlayers,
                          ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          decoration: BoxDecoration(
            color: c.frame,
            border: Border(top: BorderSide(color: c.separator)),
          ),
          child: MediaQuery.textScalerOf(context).scale(1.0) >= 1.75
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    SkinButton(
                      key: const ValueKey<String>('mobile-filter:reset'),
                      label: 'Reset',
                      heightPx: 40,
                      onTap: md.filtersAtReset ? null : md.resetFilters,
                    ),
                    const SizedBox(height: 8),
                    SkinButton(
                      key: const ValueKey<String>('mobile-filter:close'),
                      label: 'Close',
                      kind: ButtonKind.primary,
                      heightPx: 40,
                      onTap: _close,
                    ),
                  ],
                )
              : Row(
                  children: <Widget>[
                    Expanded(
                      child: SkinButton(
                        key: const ValueKey<String>('mobile-filter:reset'),
                        label: 'Reset',
                        heightPx: 40,
                        onTap: md.filtersAtReset ? null : md.resetFilters,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: SkinButton(
                        key: const ValueKey<String>('mobile-filter:close'),
                        label: 'Close',
                        kind: ButtonKind.primary,
                        heightPx: 40,
                        onTap: _close,
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}

class _FieldRow extends StatelessWidget {
  const _FieldRow({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final t = RehlswTheme.textOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Label(label, style: t.secondary, color: c.textSecondary),
        const SizedBox(height: 4),
        child,
      ],
    );
  }
}

class _TouchChoiceRow extends StatefulWidget {
  const _TouchChoiceRow({
    super.key,
    required this.label,
    required this.value,
    required this.choices,
    required this.onChanged,
    this.rawChoices = false,
    this.leadingOf,
  });

  final String label;
  final String value;
  final List<String> choices;
  final ValueChanged<String> onChanged;
  final bool rawChoices;
  final Widget? Function(String choice)? leadingOf;

  @override
  State<_TouchChoiceRow> createState() => _TouchChoiceRowState();
}

class _TouchChoiceRowState extends State<_TouchChoiceRow> {
  final GlobalKey _anchor = GlobalKey();

  void _open() {
    final box = _anchor.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) {
      return;
    }
    final hasLeading = widget.leadingOf != null;
    showMenuAt(
      context,
      box.localToGlobal(Offset(0, box.size.height + 2)),
      <MenuEntry>[
        for (final ch in widget.choices)
          MenuEntry(
            ch,
            raw: widget.rawChoices && ch != 'All',
            checked: hasLeading ? null : ch == widget.value,
            selected: ch == widget.value,
            icon: widget.leadingOf?.call(ch),
            onTap: () => widget.onChanged(ch),
          ),
      ],
      minWidth: box.size.width,
      maxHeight: 280,
      anchorRect: box.localToGlobal(Offset.zero) & box.size,
      openerToken: this,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final t = RehlswTheme.textOf(context);
    final leading = widget.leadingOf?.call(widget.value);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Label(widget.label, style: t.secondary, color: c.textSecondary),
        const SizedBox(height: 4),
        Interactive(
          key: _anchor,
          onTap: _open,
          builder: (context, s) => Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: c.themedBox(
              color: c.input,
              radius: c.hasSharpCorners ? 0 : 4,
              borderColor: s == Pointer.rest ? c.inputBorder : c.inputBorderHover,
              raised: false,
            ),
            child: Row(
              children: <Widget>[
                if (leading != null) ...<Widget>[
                  IconTheme(data: IconThemeData(color: c.textSecondary), child: leading),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Label(
                    widget.value,
                    style: t.body,
                    color: c.text,
                    ellipsis: true,
                    raw: widget.rawChoices && widget.value != 'All',
                  ),
                ),
                SkinIcon(RehlswIcon.chevronDown, color: c.textSecondary),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _TouchCheckRow extends StatelessWidget {
  const _TouchCheckRow({
    super.key,
    required this.label,
    required this.checked,
    required this.onChanged,
    this.raw = false,
  });

  final String label;
  final bool checked;
  final ValueChanged<bool> onChanged;
  final bool raw;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final t = RehlswTheme.textOf(context);
    return Interactive(
      onTap: () => onChanged(!checked),
      builder: (context, s) => Container(
        constraints: const BoxConstraints(minHeight: 42),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        decoration: BoxDecoration(
          color: s == Pointer.hover ? c.hover : null,
          border: Border(bottom: BorderSide(color: c.separator)),
        ),
        child: Row(
          children: <Widget>[
            CheckBox(checked: checked, onChanged: onChanged, visualState: s),
            const SizedBox(width: 10),
            Expanded(child: Label(label, style: t.body, color: c.text, ellipsis: true, raw: raw)),
          ],
        ),
      ),
    );
  }
}

class _MobilePlayersRange extends StatelessWidget {
  const _MobilePlayersRange({required this.model, required this.range});

  final ServersModel model;
  final PlayersRangeController range;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final t = RehlswTheme.textOf(context);
    final curMin = model.fMinPlayers;
    final curMax = model.fMaxPlayers;
    final radius = c.hasSharpCorners ? 0.0 : 4.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Label('Players', style: t.secondary, color: c.textSecondary),
        const SizedBox(height: 4),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            for (final p in playersFilterPresets)
              Interactive(
                key: ValueKey<String>('mobile-filter:players-preset:${p.label}'),
                onTap: () => range.applyPreset(p.min, p.max),
                builder: (context, s) {
                  final active = curMin == p.min && curMax == p.max;
                  final bg = active
                      ? c.selection
                      : (s == Pointer.pressed ? c.selection : (s == Pointer.hover ? c.hover : c.input));
                  final fg = active || s == Pointer.pressed ? c.onSelection : c.text;
                  return Container(
                    height: 34,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: c.themedBox(
                      color: bg,
                      radius: radius,
                      borderColor: active ? c.selection : (s == Pointer.rest ? c.inputBorder : c.inputBorderHover),
                      raised: false,
                    ),
                    child: Center(
                      widthFactor: 1,
                      child: Label(p.label, style: t.body, color: fg, raw: p.min != null || p.max != null),
                    ),
                  );
                },
              ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Expanded(
              child: _FieldRow(
                label: 'Min',
                child: SkinField(
                  key: const ValueKey<String>('mobile-filter:players-min'),
                  controller: range.min,
                  placeholder: 'any',
                  heightPx: 40,
                  digitsOnly: true,
                  maxLength: 3,
                  onChanged: range.typeMin,
                  onSubmitted: range.submitMin,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _FieldRow(
                label: 'Max',
                child: SkinField(
                  key: const ValueKey<String>('mobile-filter:players-max'),
                  controller: range.max,
                  placeholder: 'any',
                  heightPx: 40,
                  digitsOnly: true,
                  maxLength: 3,
                  onChanged: range.typeMax,
                  onSubmitted: range.submitMax,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
