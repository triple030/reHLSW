import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/widgets.dart';

import '../../core/host_caps.dart';
import '../../core/lang.dart';
import '../../core/servers_model.dart';
import '../../core/traffic.dart';
import '../../theme/theme.dart';
import '../../web/web_layout.dart';
import '../widgets/controls.dart';
import '../widgets/field.dart';
import '../widgets/menus.dart';
import '../widgets/paint.dart';
import '../widgets/scroll_lane.dart';
import 'bands.dart';
import 'filter_typing.dart';
import 'players_filter_box.dart';
import 'region_icon.dart';
import 'typeahead_dropdown.dart';

/// A combo box that opens its choices below (or above when [above] is true) itself.
class ChoiceBox extends StatefulWidget {
  const ChoiceBox({
    super.key,
    required this.value,
    required this.choices,
    required this.onChanged,
    required this.width,
    this.gameIcon,
    this.iconOf,
    this.leadingOf,
    this.labelOf,
    this.shownOf,
    this.indentOf,
    this.rawOf,
    this.maxMenuHeight,
    this.enabled = true,
    this.above = false,
  });

  /// Pixels a choice stands in from the others in the open list (null: none).
  final double Function(String choice)? indentOf;

  /// What a choice shows in the open list and in the box (null: the choice itself).
  final String Function(String choice)? labelOf;
  final String Function(String choice)? shownOf;

  /// Whether a choice label is raw data (e.g. font family names) and should not be translated.
  final bool Function(String choice)? rawOf;

  /// Optional maximum height of the open dropdown popup before scrolling.
  final double? maxMenuHeight;

  /// The icon name of a choice: the open list draws it before each entry (05 L14a).
  final String Function(String choice)? iconOf;

  /// Optional leading widget rendered before each choice in both the closed box and the open list.
  final Widget? Function(String choice)? leadingOf;

  final String value;
  final List<String> choices;
  final ValueChanged<String> onChanged;
  final double width;
  final String? gameIcon;
  final bool enabled;
  final bool above;

  /// Check runs only (`--show=filter-menu`, `settings-skin-menu`): the first box with this choice opens by itself.
  static String sample = '';

  @override
  State<ChoiceBox> createState() => _ChoiceBoxState();
}

class _ChoiceBoxState extends State<ChoiceBox> {
  final GlobalKey _box = GlobalKey();
  Timer? _sample;

  @override
  void initState() {
    super.initState();
    if (ChoiceBox.sample.isNotEmpty && widget.choices.contains(ChoiceBox.sample)) {
      ChoiceBox.sample = '';
      _sample = Timer(const Duration(seconds: 2), _open);
    }
  }

  @override
  void dispose() {
    _sample?.cancel();
    super.dispose();
  }

  void _open() {
    final r = _box.currentContext?.findRenderObject() as RenderBox?;
    if (r == null) {
      return;
    }
    final at = widget.above ? r.localToGlobal(const Offset(0, -2)) : r.localToGlobal(Offset(0, r.size.height + 2));
    final hasLeading = widget.iconOf != null || widget.leadingOf != null;
    showMenuAt(
      context,
      at,
      <MenuEntry>[
        // design skin-theme-open: the current choice checked and highlighted
        // a list with icons marks the current choice by the highlight alone (old app)
        for (final c in widget.choices)
          MenuEntry(
            widget.labelOf?.call(c) ?? c,
            selected: c == widget.value,
            checked: hasLeading ? null : c == widget.value,
            icon: widget.leadingOf != null
                ? widget.leadingOf!(c)
                : (widget.iconOf == null ? null : GameIcon(widget.iconOf!(c))),
            indent: widget.indentOf?.call(c) ?? 0,
            raw: widget.rawOf?.call(c) ?? false,
            onTap: () => widget.onChanged(c),
          ),
      ],
      above: widget.above,
      minWidth: widget.width,
      maxHeight: widget.maxMenuHeight,
      anchorRect: r.localToGlobal(Offset.zero) & r.size,
      openerToken: this,
    );
  }

  @override
  Widget build(BuildContext context) {
    final combo = ComboBox(
      widget.shownOf?.call(widget.value) ?? widget.value,
      key: _box,
      width: widget.width,
      gameIcon: widget.gameIcon,
      leading: widget.leadingOf?.call(widget.value),
      raw: widget.rawOf?.call(widget.value) ?? false,
      onTap: widget.enabled ? _open : null,
    );
    if (!widget.enabled) {
      return combo;
    }
    return TypeaheadDropdown(
      value: widget.value,
      choices: widget.choices,
      labelOf: (c) {
        final text = (widget.labelOf ?? widget.shownOf)?.call(c) ?? c;
        return (widget.rawOf?.call(c) ?? false) ? text : tr(text);
      },
      onChanged: widget.onChanged,
      onOpen: _open,
      child: combo,
    );
  }
}

/// [child] (the filter's Game box) with the game menu on a right click (05 L28b); null: as it is.
Widget gameMenuOn(ValueChanged<Offset>? menu, Widget child) => menu == null
    ? child
    : Listener(
        onPointerDown: (e) {
          if (e.buttons == kSecondaryMouseButton) {
            menu(e.position);
          }
        },
        child: child,
      );

/// 13 S100q: what a folded band of reHLSW Retro (Preview, Filters) leaves in its place under the list, one row high: the
/// band's header (Modern) or the look's push button (a Windows theme), the same part for both bands; [marked] while
/// the filters narrow the list (05 L2a).
class BandOpener extends StatelessWidget {
  const BandOpener(this.label, {super.key, this.marked = false, this.suffix, required this.onOpen});

  /// The band's name: `Preview` (06 S0b) or `Filters`.
  final String label;
  final bool marked;
  final String? suffix;
  final VoidCallback onOpen;

  /// The row's height: the band's toggle with 4 px over and under it; a Windows theme's push button keeps the old 8 pt
  /// face at every text step, so its row does not grow either (13 S100).
  static double heightOf(BuildContext context) => RehlswTheme.metricsOf(context).px(30);

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final h = heightOf(context);
    return Container(
      height: h,
      color: c.list,
      padding: EdgeInsets.only(left: m.px(4), top: m.px(4)),
      alignment: Alignment.topLeft,
      child: BandToggle(label, open: false, marked: marked, suffix: suffix, onTap: onOpen),
    );
  }
}

/// Filter band (L2 to L11): grip (splitter), field card, check card (stretches). Content stays at the top.
class FilterBand extends StatefulWidget {
  const FilterBand({
    super.key,
    required this.model,
    required this.height,
    this.onCollapse,
    this.mayStack = true,
    this.nameFocus,
    this.queries = hostHasQueries,
  });

  /// True when live UDP queries are available (false in Web Lite).
  final bool queries;

  /// Optional focus node for the Name field (Ctrl+F shortcut).
  final FocusNode? nameFocus;

  /// The cards may stand under each other where the band is narrow (false: the window has no room for the taller band;
  /// the field card is clipped as before).
  final bool mayStack;

  final ServersModel model;

  /// Always the design height, never resizable; taller where the cards stand under each other ([heightFor]).
  final double height;

  /// The band's width below which the two cards stand under each other (design px): compact side-by-side cards fit down
  /// to 780 design px on desktop, and narrower widths or larger text steps stack (13 S34, S53d).
  static const double stackBelow = 780;

  /// Compact web/tablet threshold so 780..820px tablet layouts stack cleanly without clipping.
  static const double compactStackBelow = 820;

  /// Base height for 2-row 64 px field card + 3-row 64 px check card with header Reset (96 px at 1x).
  static double baseHeight(RehlswMetrics m) => m.px(96);

  /// 13 S34, S53d: the band's height at [width]: the base height, or with a second row of cards where they do not
  /// fit side by side (narrow widths, large text steps). Never resized by the user.
  static double heightFor(RehlswMetrics m, double width, {bool compact = false}) {
    final base = baseHeight(m);
    return width < m.px(compact ? compactStackBelow : stackBelow) ? base + m.px(70) : base;
  }

  /// The header toggle: closes the band.
  final VoidCallback? onCollapse;

  @override
  State<FilterBand> createState() => _FilterBandState();
}

class _FilterBandState extends State<FilterBand> {
  late FilterTyping _typing;

  @override
  void initState() {
    super.initState();
    _typing = FilterTyping(widget.model);
  }

  @override
  void didUpdateWidget(FilterBand oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.model, widget.model)) {
      _typing.flush();
      _typing.dispose();
      _typing = FilterTyping(widget.model);
    }
  }

  @override
  void dispose() {
    _typing.flush();
    _typing.dispose();
    super.dispose();
  }

  double _measureText(BuildContext context, String text, TextStyle style) {
    final p = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    return p.width.ceilToDouble();
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final md = widget.model;
    final card = BoxDecoration(color: c.sidebar, borderRadius: BorderRadius.circular(6));
    Widget cardOf(EdgeInsets padding, Widget child, {double? minHeight}) => Container(
      constraints: minHeight == null ? null : BoxConstraints(minHeight: minHeight),
      decoration: card,
      padding: padding,
      child: child,
    );
    Widget check(String label, bool v, ValueChanged<bool> on, {bool raw = false}) => SizedBox(
      height: m.px(17),
      child: Align(
        alignment: Alignment.centerLeft,
        widthFactor: 1.0,
        child: CheckLabel(label, key: ValueKey<String>('check:$label'), checked: v, raw: raw, onChanged: on),
      ),
    );
    Widget labelCell(String text, double minWidth) => ConstrainedBox(
      constraints: BoxConstraints(minWidth: minWidth),
      child: SizedBox(
        height: m.heightField,
        child: Align(
          alignment: Alignment.centerRight,
          child: Label(text, style: t.body, color: c.textSecondary),
        ),
      ),
    );
    final latency = latencyChoices.firstWhere((x) => x.$2 == md.fLatency, orElse: () => latencyChoices.first).$1;
    final resetBtn = SmallButton(
      'Reset',
      key: const ValueKey<String>('filter:reset'),
      onTap: md.filtersAtReset ? null : md.resetFilters,
    );
    return Container(
      key: const ValueKey<String>('filter-band'),
      height: widget.height,
      color: c.list,
      child: Stack(
        children: <Widget>[
          Positioned(
            left: m.px(4),
            top: m.px(4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                BandToggle(
                  'Filters',
                  key: const ValueKey<String>('filters:toggle'),
                  suffix: md.activeFilterSuffix,
                  onTap: widget.onCollapse ?? () {},
                ),
                SizedBox(width: m.px(8)),
                resetBtn,
              ],
            ),
          ),
          Positioned(
            left: m.px(8),
            right: 0,
            top: m.px(28),
            bottom: 0,
            // Cards keep their natural size side by side. Compact and tight widths keep 2 checkbox columns
            // unclipped down to stackBelow, and narrower widths stack cleanly (13 S34, S53d).
            child: LayoutBuilder(
              builder: (context, box) {
                final innerW = math.max(0.0, box.maxWidth - m.px(8));
                final isCompactWeb = WebLayoutScope.maybeOf(context)?.isCompact == true;
                final stackAt = isCompactWeb ? FilterBand.compactStackBelow : FilterBand.stackBelow;
                final stacked = widget.mayStack && innerW < m.px(stackAt) - m.px(16);
                final showGeoRegion = md.geoRegionFilterAvailable;
                final byCountry = md.geoCountryFilterActive;
                final geoLabel = byCountry ? 'Country' : 'Region';
                const nameLabels = <String>['Name', 'Map'];
                const latLabels = <String>['Latency', 'Version'];
                final modeLabels = showGeoRegion ? <String>['Mode', geoLabel] : const <String>['Mode'];
                const col1CheckLabels = <String>['Server not full', 'Is not password protected'];
                final col2Labels = md.isWardogsGame
                    ? const <(String, bool)>[('Limited Gear', true), ('Infantry Only', true), ('Hardcore', true)]
                    : <(String, bool)>[
                        if (hostHasGames && md.tab != ServersTab.internet) ('Scan only installed games', false),
                        ('Hide unresponsive', false),
                        if (md.tab == ServersTab.internet) ('Hide fake servers', false),
                        if (md.l4d2OfficialFilterAvailable) ('Official Valve servers', false) else ('No bots', false),
                      ];

                double textW(String s, {bool raw = false}) => _measureText(context, raw ? s : tr(s), t.body);
                double labelBoxW(List<String> items, double minDesignW) {
                  var w = m.px(minDesignW);
                  for (final s in items) {
                    w = math.max(w, textW(s));
                  }
                  return w;
                }

                final nameLblW = labelBoxW(nameLabels, 31);
                final latLblW = labelBoxW(latLabels, 41);
                final modeLblW = labelBoxW(modeLabels, 36);
                final playersLblW = textW('Players');
                final checkPrefix = m.heightCheck + m.spaceCheckGap;
                var col1ChecksNatural = 0.0;
                for (final s in col1CheckLabels) {
                  col1ChecksNatural = math.max(col1ChecksNatural, textW(s) + checkPrefix);
                }
                var col2Natural = 0.0;
                for (final (s, raw) in col2Labels) {
                  col2Natural = math.max(col2Natural, textW(s, raw: raw) + checkPrefix);
                }

                final scale = math.max(1.0, m.px(100) / 100.0);
                var compact = false;
                var tight = false;
                var nameW = 150.0;
                var latW = 90.0;
                var modeW = showGeoRegion ? 114.0 : 96.0;
                var playersW = 96.0;
                var bothColsFit = true;

                if (!stacked) {
                  final col1Full = math.max(
                    math.max(m.px(164), col1ChecksNatural),
                    playersLblW + m.px(6) + m.px(96),
                  );
                  final fullGap1 = showGeoRegion ? 20.0 : 22.0;
                  final fullFieldW = m.px(18) +
                      2.0 +
                      nameLblW +
                      m.px(7) +
                      m.px(150) +
                      m.px(fullGap1) +
                      latLblW +
                      m.px(7) +
                      m.px(90) +
                      m.px(16) +
                      modeLblW +
                      m.px(7) +
                      m.px(modeW);
                  final fullCheckW = m.px(18) + 2.0 + col1Full + m.px(12) + col2Natural;
                  compact = fullFieldW + m.px(8) + fullCheckW > innerW;
                  if (compact) {
                    const compactNameW = 118.0;
                    const compactLatW = 78.0;
                    final compactModeW = showGeoRegion ? 100.0 : 88.0;
                    nameW = compactNameW;
                    latW = compactLatW;
                    modeW = compactModeW;
                    final col1Compact = math.max(col1ChecksNatural, playersLblW + m.px(6) + m.px(96));
                    final compactFieldW = m.px(14) +
                        2.0 +
                        nameLblW +
                        m.px(5) +
                        m.px(compactNameW) +
                        m.px(10) +
                        latLblW +
                        m.px(5) +
                        m.px(compactLatW) +
                        m.px(10) +
                        modeLblW +
                        m.px(5) +
                        m.px(compactModeW);
                    final compactCheckW = m.px(14) + 2.0 + col1Compact + m.px(8) + col2Natural;
                    if (compactFieldW + m.px(6) + compactCheckW > innerW) {
                      tight = true;
                      double tightCheckWFor(double pw) {
                        final c1 = math.max(col1ChecksNatural, playersLblW + m.px(5) + m.px(pw));
                        return m.px(12) + 2.0 + c1 + m.px(6) + col2Natural;
                      }

                      final tightOverhead = m.px(12) + 2.0 + nameLblW + latLblW + modeLblW + 3 * m.px(4) + 2 * m.px(6);
                      var tightCheckW = tightCheckWFor(playersW);
                      var availFields = innerW - m.px(5) - tightCheckW - tightOverhead;
                      final stdFields = m.px(compactNameW) + m.px(compactLatW) + m.px(compactModeW);
                      var deficitPx = math.max(0.0, stdFields - availFields);
                      var deficit = deficitPx / scale;
                      const maxCutName = 52.0;
                      const maxCutLat = 24.0;
                      final maxCutMode = showGeoRegion ? 34.0 : 28.0;
                      final maxFieldCut = maxCutName + maxCutLat + maxCutMode;
                      if (deficit > maxFieldCut && playersLblW + m.px(5) + m.px(96) > col1ChecksNatural) {
                        playersW = 78.0;
                        tightCheckW = tightCheckWFor(playersW);
                        availFields = innerW - m.px(5) - tightCheckW - tightOverhead;
                        deficitPx = math.max(0.0, stdFields - availFields);
                        deficit = deficitPx / scale;
                      }
                      final cutName0 = math.min(maxCutName, deficit * 0.45);
                      final rem = math.max(0.0, deficit - cutName0);
                      final cutLat = math.min(maxCutLat, rem * 0.42);
                      final cutMode = math.min(maxCutMode, math.max(0.0, rem - cutLat));
                      final rem2 = math.max(0.0, deficit - cutName0 - cutLat - cutMode);
                      final cutName = math.min(maxCutName, cutName0 + rem2);
                      nameW = (compactNameW - cutName).floorToDouble();
                      latW = (compactLatW - cutLat).floorToDouble();
                      modeW = (compactModeW - cutMode).floorToDouble();
                      final finalFieldW = tightOverhead + m.px(nameW) + m.px(latW) + m.px(modeW);
                      bothColsFit = finalFieldW + m.px(5) + tightCheckW <= innerW;
                    }
                  }
                }

                final wrapChecks = stacked ? innerW < m.px(440) : !bothColsFit;
                final lblGap = m.px(tight ? 4 : (compact ? 5 : 7));
                final g1 = m.px(tight ? 6 : (compact ? 10 : (showGeoRegion ? 20 : 22)));
                final g2 = m.px(tight ? 6 : (compact ? 10 : 16));
                final fieldPadL = m.px(tight ? 6 : (compact ? 8 : 10));
                final fieldPadR = m.px(tight ? 6 : (compact ? 6 : 8));
                final checkPadL = m.px(tight ? 6 : (compact ? 8 : 10));
                final checkPadR = m.px(tight ? 6 : (compact ? 6 : 8));
                final wrapGap = m.px(tight ? 6 : (compact ? 8 : 12));
                final cardGap = m.px(tight ? 5 : (compact ? 6 : 8));
                final cardH = stacked || wrapChecks ? null : m.px(64);
                final rowGap = m.px(4);

                final verSpanW = showGeoRegion
                    ? latW
                    : (latW + (g2 + modeLblW + lblGap) / scale + modeW).floorToDouble();

                final nameField = SkinField(
                  key: const ValueKey<String>('filter:name'),
                  controller: _typing.name,
                  focusNode: widget.nameFocus,
                  placeholder: 'any',
                  width: nameW,
                  maxLength: 100,
                  onChanged: _typing.typeName,
                  onSubmitted: _typing.submitName,
                );
                final mapField = SkinField(
                  key: const ValueKey<String>('filter:map'),
                  controller: _typing.map,
                  placeholder: 'any',
                  width: nameW,
                  maxLength: 100,
                  onChanged: _typing.typeMap,
                  onSubmitted: _typing.submitMap,
                );
                final latField = HoverTip(
                  message: () => !widget.queries && !md.isWardogsGame ? livePingDesktopTip : null,
                  child: ChoiceBox(
                    key: const ValueKey<String>('filter:latency'),
                    value: md.isWardogsGame || !widget.queries ? 'All' : latency,
                    choices: [for (final l in latencyChoices) l.$1],
                    width: latW,
                    enabled: widget.queries && !md.isWardogsGame,
                    above: true,
                    onChanged: md.isWardogsGame
                        ? (_) {}
                        : (v) => md.setFilters(latency: latencyChoices.firstWhere((x) => x.$1 == v).$2),
                  ),
                );
                final verField = ChoiceBox(
                  key: const ValueKey<String>('filter:version'),
                  value: md.fVersion.isEmpty ? 'All' : md.fVersion,
                  choices: md.versions,
                  width: stacked ? latW : verSpanW,
                  above: true,
                  onChanged: (v) => md.setFilters(version: v == 'All' ? '' : v),
                );
                final modeField = ChoiceBox(
                  key: const ValueKey<String>('filter:mode'),
                  value: md.fMode.isEmpty ? 'All' : md.fMode,
                  choices: md.modes,
                  width: modeW,
                  above: true,
                  rawOf: md.isWardogsGame ? (c) => c != 'All' : null,
                  onChanged: (v) => md.setFilters(mode: v == 'All' ? '' : v),
                );
                final regionField = showGeoRegion
                    ? ChoiceBox(
                        key: const ValueKey<String>('filter:region'),
                        value: byCountry ? md.selectedGeoCountry : md.selectedGeoRegion,
                        choices: byCountry ? md.geoCountries : md.geoRegions,
                        width: modeW,
                        maxMenuHeight: byCountry ? 320 : null,
                        above: true,
                        leadingOf: (c) => geoFilterLeading(c, byCountry: byCountry),
                        rawOf: (md.isWardogsGame || byCountry) ? (c) => c != 'All' : null,
                        onChanged: byCountry
                            ? (v) => md.setFilters(geoCountry: v == 'All' ? '' : v)
                            : (v) => md.setFilters(geoRegion: v == 'All' ? '' : v),
                      )
                    : null;

                final Widget fieldCard = cardOf(
                  EdgeInsets.fromLTRB(fieldPadL, stacked ? m.px(8) : m.px(10), fieldPadR, stacked ? m.px(8) : m.px(10)),
                  stacked
                      ? Wrap(
                          spacing: m.px(14),
                          runSpacing: m.px(6),
                          children: <Widget>[
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Row(mainAxisSize: MainAxisSize.min, children: <Widget>[labelCell('Name', nameLblW), SizedBox(width: lblGap), nameField]),
                                SizedBox(height: rowGap),
                                Row(mainAxisSize: MainAxisSize.min, children: <Widget>[labelCell('Map', nameLblW), SizedBox(width: lblGap), mapField]),
                              ],
                            ),
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Row(mainAxisSize: MainAxisSize.min, children: <Widget>[labelCell('Latency', latLblW), SizedBox(width: lblGap), latField]),
                                SizedBox(height: rowGap),
                                Row(mainAxisSize: MainAxisSize.min, children: <Widget>[labelCell('Version', latLblW), SizedBox(width: lblGap), verField]),
                              ],
                            ),
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Row(mainAxisSize: MainAxisSize.min, children: <Widget>[labelCell('Mode', modeLblW), SizedBox(width: lblGap), modeField]),
                                if (regionField != null) ...<Widget>[
                                  SizedBox(height: rowGap),
                                  Row(mainAxisSize: MainAxisSize.min, children: <Widget>[labelCell(geoLabel, modeLblW), SizedBox(width: lblGap), regionField]),
                                ],
                              ],
                            ),
                          ],
                        )
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                labelCell('Name', nameLblW),
                                SizedBox(width: lblGap),
                                nameField,
                                SizedBox(width: g1),
                                labelCell('Latency', latLblW),
                                SizedBox(width: lblGap),
                                latField,
                                SizedBox(width: g2),
                                labelCell('Mode', modeLblW),
                                SizedBox(width: lblGap),
                                modeField,
                              ],
                            ),
                            SizedBox(height: rowGap),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                labelCell('Map', nameLblW),
                                SizedBox(width: lblGap),
                                mapField,
                                SizedBox(width: g1),
                                labelCell('Version', latLblW),
                                SizedBox(width: lblGap),
                                verField,
                                if (regionField != null) ...<Widget>[
                                  SizedBox(width: g2),
                                  labelCell(geoLabel, modeLblW),
                                  SizedBox(width: lblGap),
                                  regionField,
                                ],
                              ],
                            ),
                          ],
                        ),
                  minHeight: cardH,
                );
                final playersRow = SizedBox(
                  height: m.heightField,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: <Widget>[
                      Label('Players', style: t.body, color: c.textSecondary),
                      SizedBox(width: m.px(tight ? 5 : 6)),
                      PlayersRangeField(
                        key: const ValueKey<String>('filter:players'),
                        range: _typing.players,
                        width: playersW,
                      ),
                    ],
                  ),
                );
                final col1 = ConstrainedBox(
                  constraints: BoxConstraints(minWidth: compact || wrapChecks ? 0 : m.px(164)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      check('Server not full', md.fNotFull, (v) => md.setFilters(notFull: v)),
                      SizedBox(height: m.px(2)),
                      check('Is not password protected', md.fNoPassword, (v) => md.setFilters(noPassword: v)),
                      SizedBox(height: m.px(2)),
                      playersRow,
                    ],
                  ),
                );
                final col2 = md.isWardogsGame
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          check('Limited Gear', md.fWdLimitedGear, (v) => md.setFilters(wdLimitedGear: v), raw: true),
                          SizedBox(height: m.px(2)),
                          check('Infantry Only', md.fWdInfantryOnly, (v) => md.setFilters(wdInfantryOnly: v), raw: true),
                          SizedBox(height: m.px(2)),
                          check('Hardcore', md.fWdHardcore, (v) => md.setFilters(wdHardcore: v), raw: true),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          if (hostHasGames && md.tab != ServersTab.internet) ...<Widget>[
                            check('Scan only installed games', md.scanInstalledOnly, md.setScanInstalledOnly),
                            SizedBox(height: m.px(2)),
                          ],
                          check('Hide unresponsive', md.hideDead, (v) => md.setFilters(dead: v)),
                          SizedBox(height: m.px(2)),
                          // F11: the box is an Internet tab filter.
                          if (md.tab == ServersTab.internet) ...<Widget>[
                            check('Hide fake servers', md.hideFake, (v) => md.setFilters(fake: v)),
                            SizedBox(height: m.px(2)),
                          ],
                          if (md.l4d2OfficialFilterAvailable)
                            check('Official Valve servers', md.fL4d2Official, (v) => md.setFilters(l4d2Official: v))
                          else
                            check('No bots', md.fNoBots, (v) => md.setFilters(noBots: v)),
                        ],
                      );
                final Widget checkCard = cardOf(
                  EdgeInsets.fromLTRB(checkPadL, m.px(3), checkPadR, m.px(3)),
                  Wrap(
                    spacing: wrapGap,
                    runSpacing: m.px(2),
                    children: <Widget>[col1, col2],
                  ),
                  minHeight: cardH,
                );
                // One group for Tab: a box scrolled out of sight under the band comes after its neighbours, never
                // between the buttons below the band (13 S56a). Overlay mode prevents the scrollbar from narrowing
                // the cards and locking a wrapping layout into 1 column across game switches.
                Widget scrolled(Widget cards) => FocusTraversalGroup(
                  child: ScrollLane(
                    barKey: const ValueKey<String>('scroll:filters'),
                    overlay: true,
                    builder: (context, ctl) => SingleChildScrollView(
                      controller: ctl,
                      child: Padding(
                        padding: EdgeInsets.only(right: m.px(8)),
                        child: cards,
                      ),
                    ),
                  ),
                );
                if (stacked) {
                  return scrolled(
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        fieldCard,
                        SizedBox(height: m.px(6)),
                        checkCard,
                      ],
                    ),
                  );
                }
                final fieldCap = innerW * (compact ? 0.56 : 0.62);
                final fieldFitsNatural = !tight || innerW >= m.px(740);
                return scrolled(
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      if (fieldFitsNatural)
                        fieldCard
                      else
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: fieldCap),
                          child: ClipRow(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[fieldCard],
                          ),
                        ),
                      SizedBox(width: cardGap),
                      Flexible(fit: FlexFit.loose, child: checkCard),
                    ],
                  ),
                );
              },
            ),
          ),
          // the etched line only: no grip, no drag (the band keeps its height)
          const Positioned(left: 0, right: 0, top: 0, child: EtchLine()),
        ],
      ),
    );
  }
}

/// Button/Small, padding 10.
class SmallButton extends StatelessWidget {
  const SmallButton(this.label, {super.key, required this.onTap, this.icon});

  final String label;
  final VoidCallback? onTap;
  final RehlswIcon? icon;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    // a kit skin: the Button/Small part (13 S87)
    if (c.kit != null) {
      return SkinButton(label: label, icon: icon, heightPx: m.heightButtonSmall, onTap: onTap);
    }
    final b = Interactive(
      onTap: onTap,
      builder: (context, s) {
        final bg = switch (s) {
          Pointer.rest => c.secondaryButton,
          Pointer.hover => c.secondaryHover,
          Pointer.pressed => c.secondaryPressed,
        };
        final BoxDecoration boxDeco;
        if (c.isBevel3d) {
          boxDeco = BoxDecoration(
            color: bg,
            border: c.bevelBorder(raised: s != Pointer.pressed),
          );
        } else if (c.isWireframe1px) {
          boxDeco = BoxDecoration(
            color: bg,
            border: Border.all(color: c.controlBorder),
          );
        } else {
          boxDeco = BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(m.radiusButton),
            border: Border.all(color: c.controlBorder),
          );
        }
        return Container(
          height: m.heightButtonSmall,
          padding: EdgeInsets.symmetric(horizontal: m.spaceButtonPadSmall),
          decoration: boxDeco,
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (icon != null) ...<Widget>[SkinIcon(icon!, color: c.onSecondary), SizedBox(width: m.spaceIconGap)],
              Label(label, style: t.body, color: c.onSecondary),
            ],
          ),
        );
      },
    );
    // off: faded as every button that cannot act (design rules, states)
    return onTap == null ? Opacity(opacity: RehlswSize.opacityDisabled, child: b) : b;
  }
}

/// A link inside the footer's line: "(M fake hidden)" (04 F20) or "N ignored" (05 L36).
enum FooterLink { fakes, ignored }

/// The notice of the footer (L32): a copy, paste or error notice for its time, else the list's own note.
String footerNote(ServersModel md) => md.note.isNotEmpty
    ? md.note
    : switch (md.tab) {
        ServersTab.internet => shownNote(md.internetList?.note ?? ''),
        ServersTab.lan => md.lan.note,
        _ => '',
      };

/// The footer's line in every skin (05 L0, L23, L32, L36): scan status, notice, count line with its links.
/// [withNote]: the notice before the count (reHLSW); the classic looks draw it on its own ([footerNote]).
List<(String, FooterLink?)> footerParts(ServersModel md, {bool withNote = true}) {
  final (line0, link) = md.countLine;
  // 05 L36: "(N ignored)" after the count, before the time
  final ign = md.ignoredHere;
  final at = line0.indexOf('   Last updated');
  final line = ign > 0 && at > 0 ? line0.substring(0, at) : line0;
  final tail = ign > 0 && at > 0 ? line0.substring(at) : '';
  final status = !md.scanning
      ? ''
      : switch (md.tab) {
          ServersTab.internet => md.internetList?.statusLine ?? '',
          ServersTab.lan => md.lan.statusLine,
          _ => 'Updating servers ...',
        };
  final noteText = withNote ? footerNote(md) : '';
  // L0: while rows stream in the footer reads only "Scanning: N of M servers"
  if (md.scanning && md.tab == ServersTab.internet && (md.internetList?.listed ?? 0) > 0) {
    return <(String, FooterLink?)>[(footerTr(status), null)];
  }
  final out = <(String, FooterLink?)>[
    if (status.isNotEmpty) ('$status   ', null) else if (noteText.isNotEmpty) ('$noteText   ', null),
  ];
  final i = link == null ? -1 : line.indexOf(link);
  if (i >= 0) {
    out
      ..add((line.substring(0, i), null))
      ..add((link!, FooterLink.fakes))
      ..add((line.substring(i + link.length), null));
  } else {
    out.add((line, null));
  }
  if (tail.isNotEmpty) {
    out
      ..add((' (', null))
      ..add(('$ign ignored', FooterLink.ignored))
      ..add((')$tail', null));
  }
  return <(String, FooterLink?)>[
    for (final p in out)
      if (p.$1.isNotEmpty) (footerTr(p.$1), p.$2),
  ];
}

/// The footer's parts are built from counts, names and times (13 S61a): each piece between the gaps (three spaces) and
/// brackets is translated on its own, through its placeholder entry (`{n} servers`, `Last updated: {time}`).
/// A notice that is one sentence with its own entry (brackets inside: "... (or a list of them)") is translated whole.
String footerTr(String s) =>
    Lang.exact(s) ??
    s.splitMapJoin(
      _footerGaps,
      onMatch: (m) => m[0]!,
      onNonMatch: (t) => t.trim().isEmpty ? t : tr(t),
    );

final RegExp _footerGaps = RegExp(r'\s{3,}| \(|\)');

/// Builds [builder] again when the rows change and when a notice's time is over (L32), in every skin.
class FooterBuilder extends StatefulWidget {
  const FooterBuilder({super.key, required this.model, required this.builder});

  final ServersModel model;
  final WidgetBuilder builder;

  @override
  State<FooterBuilder> createState() => _FooterBuilderState();
}

class _FooterBuilderState extends State<FooterBuilder> {
  Timer? _wake;

  @override
  void dispose() {
    _wake?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge(<Listenable>[widget.model.rowsTick, widget.model.progressTick]),
    builder: (context, _) {
      _wake?.cancel();
      final left = widget.model.noteLeft;
      _wake = left == null
          ? null
          : Timer(left + const Duration(milliseconds: 1), () {
              if (mounted) {
                setState(() {});
              }
            });
      return widget.builder(context);
    },
  );
}

/// Button row: Change filters, Add a server, Sources, Rcon (Lists: Change filters, Add a server, Remove, Rcon); status right. The game picker
/// sits in the sidebar (05 L28).
class ButtonRow extends StatefulWidget {
  const ButtonRow({
    super.key,
    required this.model,
    required this.filtersOn,
    required this.onFilters,
    this.onAddServer,
    this.onRemove,
    this.onFakes,
    this.onIgnored,
    this.onSources,
    this.rconOn = false,
    this.onRcon,
    this.retrying = '',
    this.retryingOf,
    this.onCancelRetry,
  });

  /// Active Auto-retry server address ('' when not retrying), optional live getter, and Cancel callback.
  final String retrying;
  final String Function()? retryingOf;
  final VoidCallback? onCancelRetry;

  final VoidCallback? onSources;

  /// The Rcon band shown (the button "on") and its toggle.
  final bool rconOn;
  final VoidCallback? onRcon;

  final ServersModel model;
  final bool filtersOn;
  final VoidCallback onFilters;

  final VoidCallback? onAddServer;
  final VoidCallback? onRemove;

  /// "(M fake hidden)" clicked (F20).
  final VoidCallback? onFakes;

  /// "(N ignored)" clicked (05 L36).
  final VoidCallback? onIgnored;

  @override
  State<ButtonRow> createState() => _ButtonRowState();
}

class _ButtonRowState extends State<ButtonRow> {
  /// Wakes the footer when the notice's time is over (L32).
  Timer? _notice;
  String? _lastNoteText;
  int _noteSeq = 0;

  void _wakeForNotice() {
    _notice?.cancel();
    final left = widget.model.noteLeft;
    _notice = left == null
        ? null
        : Timer(left + const Duration(milliseconds: 1), () {
            if (mounted) {
              setState(() {});
            }
          });
  }

  @override
  void dispose() {
    _notice?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final md = widget.model;
    _wakeForNotice();
    final st = t.secondary.copyWith(color: c.textMuted);
    final noteText = footerNote(md);
    if (_lastNoteText != noteText) {
      _lastNoteText = noteText;
      _noteSeq++;
    }
    final retryingNow = widget.retryingOf?.call() ?? widget.retrying;
    final retrySpans = retryingNow.isEmpty
        ? const <InlineSpan>[]
        : <InlineSpan>[
            TextSpan(text: '${tr('Auto-retry')}: $retryingNow '),
            WidgetSpan(
              alignment: PlaceholderAlignment.baseline,
              baseline: TextBaseline.alphabetic,
              child: Interactive(
                key: const ValueKey<String>('retry-cancel'),
                cursor: SystemMouseCursors.click,
                onTap: widget.onCancelRetry,
                builder: (context, s) {
                  final col = s == Pointer.rest ? c.textMuted : c.text;
                  return Text(
                    tr('Cancel'),
                    style: st.copyWith(color: col, decoration: TextDecoration.underline, decorationColor: col),
                  );
                },
              ),
            ),
          ];
    final spans = <InlineSpan>[
      for (final (text, link) in footerParts(md))
        if (link == null)
          TextSpan(text: text)
        else
          WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            child: Interactive(
              key: ValueKey<String>(link == FooterLink.fakes ? 'fake-link' : 'ignored-link'),
              cursor: SystemMouseCursors.click,
              onTap: link == FooterLink.fakes ? widget.onFakes : widget.onIgnored,
              builder: (context, s) {
                final col = s == Pointer.rest ? c.textMuted : c.text;
                return Text(
                  text,
                  style: st.copyWith(color: col, decoration: TextDecoration.underline, decorationColor: col),
                );
              },
            ),
          ),
    ];
    final lists = md.tab == ServersTab.lists;
    // design "Button centring": 21 buttons and the game popup at 6 under the 2 px line, 4 / 4
    final bt = centreIn(m.heightButtonRow, m.heightButton, line: 2);
    return Container(
      key: const ValueKey<String>('button-row'),
      height: m.heightButtonRow,
      color: c.list,
      child: Stack(
        children: <Widget>[
          const Positioned(left: 0, right: 0, top: 0, child: EtchLine()),
          Positioned(
            left: m.px(8),
            right: m.px(8),
            top: bt.top,
            height: bt.height,
            child: ButtonBarHeight(
              height: bt.height,
              child: LayoutBuilder(
                builder: (context, box) => Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: math.max(0, box.maxWidth - math.min(m.px(160), (box.maxWidth * 0.35).floorToDouble())),
                      ),
                      child: ClipRow(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          SkinButton(
                            key: const ValueKey<String>('button:filters'),
                            label: 'Change filters',
                            suffix: md.activeFilterSuffix,
                            toggle: true,
                            on: widget.filtersOn,
                            onTap: widget.onFilters,
                          ),
                          SizedBox(width: m.spaceButtonGap),
                          SkinButton(key: const ValueKey<String>('button:add'), label: 'Add a server', onTap: widget.onAddServer),
                          SizedBox(width: m.spaceButtonGap),
                          if (lists) ...<Widget>[
                            // off without a chosen row: nothing to remove (05 L19)
                            SkinButton(key: const ValueKey<String>('button:remove'), label: 'Remove', onTap: widget.model.selection.isEmpty ? null : widget.onRemove),
                            SizedBox(width: m.spaceButtonGap),
                          ] else if (widget.model.tab == ServersTab.internet) ...<Widget>[
                            // 05 L24e: Sources only on Internet (disabled until a game is selected)
                            SkinButton(
                              key: const ValueKey<String>('button:sources'),
                              label: 'Sources',
                              onTap: widget.model.game.isEmpty ? null : widget.onSources,
                            ),
                            SizedBox(width: m.spaceButtonGap),
                          ],
                          if (hostHasRcon)
                            SkinButton(
                              key: const ValueKey<String>('button:rcon'),
                              label: 'Rcon',
                              toggle: true,
                              on: widget.rconOn,
                              onTap: widget.onRcon,
                            ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(top: ((m.heightButton - st.fontSize! * st.height!) / 2).floorToDouble()),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: <Widget>[
                            if (retryingNow.isNotEmpty) ...<Widget>[
                              Flexible(
                                child: Text.rich(
                                  TextSpan(style: st, children: retrySpans),
                                  key: const ValueKey<String>('retry-status'),
                                  maxLines: 1,
                                  softWrap: false,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.right,
                                ),
                              ),
                              SizedBox(width: m.px(10)),
                            ],
                            Flexible(
                              // a notice coming or going fades in 200 ms (L32)
                              child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 200),
                                layoutBuilder: (current, previous) =>
                                    Stack(alignment: Alignment.topRight, children: <Widget>[...previous, ?current]),
                                child: KeyedSubtree(
                                  key: ValueKey<int>(_noteSeq),
                                  child: Text.rich(
                                    TextSpan(style: st, children: spans),
                                    key: const ValueKey<String>('count-line'),
                                    maxLines: 1,
                                    softWrap: false,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.right,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Bottom navigation: own status left, nav items centred.
class NavBar extends StatelessWidget {
  const NavBar({
    super.key,
    required this.selected,
    required this.onSelect,
    required this.serversSub,
    this.playing = '',
    this.traffic,
    this.gamesSub = '',
    this.gamesTip,
    this.built = const <int>{0, 1, 2},
    this.hasGames = hostHasGames,
    this.queries = hostHasQueries,
  });

  /// This host has a local Games library; when false, the Games tab stays visible in muted style and opens a notice.
  final bool hasGames;

  /// This host asks servers itself. Without that there is no traffic to measure and the meter is left out.
  final bool queries;

  /// Second line of Games.
  final String? gamesSub;

  /// Optional raw tooltip for the Games item (for example listing games with available client updates).
  final String? Function()? gamesTip;

  /// The items that open something; the others are dim and take no click.
  final Set<int> built;

  /// The traffic meter at the right end (null: none).
  final TrafficMeter? traffic;

  /// The running game (J12): shown at the left of the bar while one runs.
  final String playing;

  final int selected;
  final ValueChanged<int> onSelect;
  final String serversSub;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final items = <(RehlswIcon, String, String?)>[
      (RehlswIcon.games, 'Games', gamesSub),
      (RehlswIcon.globe, 'Servers', serversSub),
      (RehlswIcon.settings, 'Settings', null),
    ];
    final shown = <int>[for (var i = 0; i < items.length; i++) i];
    // design "Button centring": items 32 at 7 under the 2 px line (5 / 5); user block and traffic meter on the same middle
    final kitItem = c.kit?.sizeOf('NavItem');
    final it = centreIn(m.heightNavBar, kitItem?.height ?? m.heightNavItem, line: 2);
    return Container(
      key: const ValueKey<String>('nav-bar'),
      height: m.heightNavBar,
      color: c.frame,
      child: LayoutBuilder(
        builder: (context, box) {
          final itemW = math.min(
            m.sizeNavItem,
            math.max(0.0, ((box.maxWidth - (shown.length - 1) * m.px(4)) / shown.length).floorToDouble()),
          );
          final navW = shown.length * itemW + (shown.length - 1) * m.px(4);
          final navLeft = ((box.maxWidth - navW) / 2).floorToDouble();
          final statusLeft = m.px(12);
          final statusMaxW = box.maxWidth.isFinite ? math.max(0.0, navLeft - statusLeft - m.px(8)) : null;
          // the meter shows only where it ends before the items
          final trafficFits = TrafficView.widthOf(context) + m.px(12 + 8) <= box.maxWidth - navLeft - navW;
          return Stack(
            children: <Widget>[
              const Positioned(left: 0, right: 0, top: 0, child: EtchLine()),
              // the user block and the traffic meter on the middle of the bar under its 2 px line
              if (queries && traffic != null && trafficFits)
                Positioned(
                  right: m.px(12),
                  top: 2,
                  bottom: 0,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: RepaintBoundary(child: TrafficView(meter: traffic!)),
                  ),
                ),
              if (playing.isNotEmpty && (statusMaxW == null || statusMaxW > RehlswSize.sizeStatusDot + m.px(6)))
                Positioned(
                  left: statusLeft,
                  top: 2,
                  bottom: 0,
                  width: statusMaxW,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: <Widget>[
                        StatusDot(c.pingGood, key: const ValueKey<String>('own-status-dot')),
                        SizedBox(width: m.px(6)),
                        Flexible(
                          child: Label(
                            'Playing $playing',
                            key: const ValueKey<String>('own-status'),
                            style: t.secondary,
                            color: c.textMuted,
                            ellipsis: true,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              Positioned(
                left: 0,
                right: 0,
                top: it.top - 4,
                child: Center(
                  child: ClipRow(
                    children: <Widget>[
                      for (final i in shown) ...<Widget>[
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Opacity(
                            opacity: built.contains(i) ? 1 : 0.45,
                            child: IgnorePointer(
                              ignoring: !built.contains(i),
                              child: _NavItem(
                                key: ValueKey<String>('nav:${items[i].$2}'),
                                icon: items[i].$1,
                                label: items[i].$2,
                                sub: items[i].$3,
                                width: itemW,
                                selected: i == selected,
                                muted: !hasGames && i == 0,
                                tip: i == 0 ? (!hasGames ? () => 'Only in the desktop app.' : gamesTip) : null,
                                tipRaw: i == 0 && hasGames,
                                onTap: () => onSelect(i),
                              ),
                            ),
                          ),
                        ),
                        if (i != shown.last) SizedBox(width: m.px(4)),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    super.key,
    required this.icon,
    required this.label,
    required this.sub,
    required this.width,
    required this.selected,
    required this.onTap,
    this.muted = false,
    this.tip,
    this.tipRaw = false,
  });

  final RehlswIcon icon;
  final String label;
  final String? sub;
  final double width;
  final bool selected;
  final VoidCallback onTap;
  final bool muted;
  final String? Function()? tip;
  final bool tipRaw;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    Widget item = Interactive(
      onTap: onTap,
      builder: (context, s) {
        final activeInk = selected || s == Pointer.pressed;
        final fg = activeInk ? c.onSelection : (muted ? c.textDisabled : c.textSecondary);
        final subFg = activeInk ? c.onSelection : (muted ? c.textDisabled : c.textMuted);
        return Container(
          width: width,
          height: m.heightNavItem,
          decoration: BoxDecoration(
            color: selected
                ? c.selection
                : switch (s) {
                    Pointer.rest => null,
                    Pointer.hover => c.hover,
                    Pointer.pressed => c.selection,
                  },
            borderRadius: BorderRadius.circular(m.radiusNavItem),
          ),
          child: Stack(
            children: <Widget>[
              Positioned.fill(
                left: m.px(8),
                right: m.px(6),
                child: Row(
                  children: <Widget>[
                    SkinIcon(icon, size: RehlswSize.sizeIconNav, color: fg),
                    SizedBox(width: m.px(6)),
                    Expanded(
                      // Bigger text grows past the item: clipped, never an overflow.
                      child: ClipRect(
                        child: OverflowBox(
                          maxHeight: double.infinity,
                          alignment: Alignment.centerLeft,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              // Keep 2 px bottom clearance above the selected indicator when a subtitle is shown.
                              Label(label, style: t.body, color: fg, ellipsis: true),
                              if (sub != null)
                                Transform.translate(
                                  offset: const Offset(0, -2),
                                  child: Label(sub!, style: t.secondary, color: subFg, ellipsis: true),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (selected)
                Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: Container(
                      width: 16,
                      height: 2,
                      decoration: BoxDecoration(color: c.indicator, borderRadius: BorderRadius.circular(1)),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
    if (tip != null) {
      item = HoverTip(message: tip!, raw: tipRaw, child: item);
    }
    return item;
  }
}

/// Traffic meter view: "In" / "Out" (10 muted), a 56 x 13 live graph each on the input grey (In ping-good,
/// Out text-secondary, own scale), the rate right aligned; tooltip with the session totals.
class TrafficView extends StatefulWidget {
  const TrafficView({super.key, required this.meter});

  final TrafficMeter meter;

  static (TextStyle, int, double, bool)? _labelWKey;
  static double _labelWVal = 0;

  /// Width of the words In and Out: 24, wider for a longer word of a language.
  static double _labelW(BuildContext context) {
    final m = RehlswTheme.metricsOf(context);
    final style = RehlswTheme.textOf(context).secondary;
    final minW = m.px(24);
    final key = (style, Lang.changes.value, minW, PixelFont.smooth);
    if (_labelWKey == key) {
      return _labelWVal;
    }
    var w = minW;
    final pad = m.px(4);
    for (final s in const <String>['In', 'Out']) {
      final tp = TextPainter(text: TextSpan(text: tr(s), style: style), textDirection: TextDirection.ltr, maxLines: 1)..layout();
      w = math.max(w, tp.width.ceilToDouble() + pad);
      tp.dispose();
    }
    _labelWKey = key;
    return _labelWVal = w;
  }

  /// Width of the whole meter: words, graph, rate.
  static double widthOf(BuildContext context) => _labelW(context) + RehlswTheme.metricsOf(context).px(56) + RehlswTheme.metricsOf(context).px(8 + 58);

  @override
  State<TrafficView> createState() => _TrafficViewState();
}

class _TrafficViewState extends State<TrafficView> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => widget.meter.sample());
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final meter = widget.meter;
    final labelW = TrafficView._labelW(context);
    Widget line(String label, List<double> values, String rate, Color color, String key) => SizedBox(
      height: m.px(17),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: labelW,
            child: Padding(
              padding: EdgeInsets.only(top: m.px(1)),
              child: Label(label, style: t.secondary, color: c.textMuted),
            ),
          ),
          Padding(
            padding: EdgeInsets.only(top: m.px(2)),
            child: Container(
              width: m.px(56),
              height: m.px(13),
              decoration: BoxDecoration(
                color: c.input,
                borderRadius: BorderRadius.circular(3),
                border: Border.all(color: c.inputBorder),
              ),
              child: CustomPaint(painter: _SparkPainter(values, color, meter.points)),
            ),
          ),
          SizedBox(
            width: m.px(8 + 58),
            child: Padding(
              padding: EdgeInsets.only(top: m.px(1)),
              child: Label(rate, key: ValueKey<String>(key), style: t.secondary, color: c.textSecondary, align: TextAlign.right),
            ),
          ),
        ],
      ),
    );
    return HoverTip(
      message: () => meter.tooltip,
      child: ListenableBuilder(
        listenable: meter,
        builder: (context, _) => Column(
          key: const ValueKey<String>('traffic'),
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            line('In', meter.inLine, meter.inText, c.pingGood, 'traffic:in'),
            line('Out', meter.outLine, meter.outText, c.textSecondary, 'traffic:out'),
          ],
        ),
      ),
    );
  }
}

class _SparkPainter extends CustomPainter {
  _SparkPainter(this.values, this.color, this.points);
  final List<double> values;
  final Color color;
  final int points;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) {
      return;
    }
    // Newest right, 2 px inside the box; a smooth line through the midpoints.
    final top = graphTop(values);
    final step = (size.width - 4) / (values.length - 1);
    Offset at(int i) => Offset(2 + i * step, size.height - 2 - (size.height - 4) * (values[i] / top).clamp(0.0, 1.0));
    final p = Path()..moveTo(at(0).dx, at(0).dy);
    for (var i = 1; i < values.length - 1; i++) {
      final a = at(i), b = at(i + 1);
      p.quadraticBezierTo(a.dx, a.dy, (a.dx + b.dx) / 2, (a.dy + b.dy) / 2);
    }
    final last = at(values.length - 1);
    p.lineTo(last.dx, last.dy);
    canvas.drawPath(
      p,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(_SparkPainter old) {
    if (old.color != color || old.points != points || old.values.length != values.length) {
      return true;
    }
    for (var i = 0; i < values.length; i++) {
      if (old.values[i] != values[i]) {
        return true;
      }
    }
    return false;
  }
}
