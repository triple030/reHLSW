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
import 'typeahead_dropdown.dart';

/// A combo box that opens its choices below itself.
class ChoiceBox extends StatefulWidget {
  const ChoiceBox({
    super.key,
    required this.value,
    required this.choices,
    required this.onChanged,
    required this.width,
    this.gameIcon,
    this.iconOf,
    this.labelOf,
    this.shownOf,
    this.indentOf,
    this.rawOf,
    this.maxMenuHeight,
    this.enabled = true,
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

  final String value;
  final List<String> choices;
  final ValueChanged<String> onChanged;
  final double width;
  final String? gameIcon;
  final bool enabled;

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
    final at = r.localToGlobal(Offset(0, r.size.height + 2));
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
            checked: widget.iconOf == null ? c == widget.value : null,
            icon: widget.iconOf == null ? null : GameIcon(widget.iconOf!(c)),
            indent: widget.indentOf?.call(c) ?? 0,
            raw: widget.rawOf?.call(c) ?? false,
            onTap: () => widget.onChanged(c),
          ),
      ],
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
  const BandOpener(this.label, {super.key, this.marked = false, required this.onOpen});

  /// The band's name: `Preview` (06 S0b) or `Filters`.
  final String label;
  final bool marked;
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
      child: BandToggle(label, open: false, marked: marked, onTap: onOpen),
    );
  }
}

/// Filter band (L2 to L11): grip (splitter), field card, check card (stretches). Content stays at the top.
class FilterBand extends StatefulWidget {
  const FilterBand({super.key, required this.model, required this.height, this.onCollapse, this.mayStack = true, this.nameFocus});

  /// Optional focus node for the Name field (Ctrl+F shortcut).
  final FocusNode? nameFocus;

  /// The cards may stand under each other where the band is narrow (false: the window has no room for the taller band;
  /// the field card is clipped as before).
  final bool mayStack;

  final ServersModel model;

  /// Always the design height, never resizable; taller where the cards stand under each other ([heightFor]).
  final double height;

  /// The band's width below which the two cards stand under each other (design px): compact side-by-side cards fit down
  /// to 760 design px on desktop; narrower widths or larger text steps stack (13 S34, S53d).
  static const double stackBelow = 760;

  /// Compact web/tablet threshold so 760..800px tablet layouts stack cleanly without clipping.
  static const double compactStackBelow = 820;

  /// 13 S34, S53d: the band's height at [width]: the design height, or with a second row of cards where they do not
  /// fit side by side (narrow widths, large text steps). Never resized by the user.
  static double heightFor(RehlswMetrics m, double width, {bool compact = false}) =>
      width < m.px(compact ? compactStackBelow : stackBelow) ? m.heightBandFilters + m.px(72) : m.heightBandFilters;

  /// The header toggle: closes the band.
  final VoidCallback? onCollapse;

  @override
  State<FilterBand> createState() => _FilterBandState();
}

class _FilterBandState extends State<FilterBand> {
  late final FilterTyping _typing;

  @override
  void initState() {
    super.initState();
    _typing = FilterTyping(widget.model);
  }

  @override
  void dispose() {
    _typing.flush();
    _typing.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final md = widget.model;
    final card = BoxDecoration(color: c.sidebar, borderRadius: BorderRadius.circular(6));
    Widget cardOf(EdgeInsets padding, Widget child) => Container(decoration: card, padding: padding, child: child);
    Widget check(String label, bool v, ValueChanged<bool> on, {bool raw = false}) =>
        CheckLabel(label, key: ValueKey<String>('check:$label'), checked: v, raw: raw, onChanged: on);
    Widget labels(List<String> names, double minWidth) => ConstrainedBox(
      // Label boxes of the design; longer text makes them wider.
      constraints: BoxConstraints(minWidth: m.px(minWidth)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: <Widget>[
          for (var i = 0; i < names.length; i++) ...<Widget>[
            if (i > 0) SizedBox(height: m.px(6)),
            SizedBox(
              height: m.heightField,
              child: Center(
                child: Label(names[i], style: t.body, color: c.textSecondary),
              ),
            ),
          ],
        ],
      ),
    );
    Widget fields(List<Widget> items) => Column(
      children: <Widget>[
        for (var i = 0; i < items.length; i++) ...<Widget>[if (i > 0) SizedBox(height: m.px(6)), items[i]],
      ],
    );
    final latency = latencyChoices.firstWhere((x) => x.$2 == md.fLatency, orElse: () => latencyChoices.first).$1;
    return Container(
      key: const ValueKey<String>('filter-band'),
      height: widget.height,
      color: c.list,
      child: Stack(
        children: <Widget>[
          Positioned(
            left: m.px(4),
            top: m.px(6),
            child: BandToggle('Filters', key: const ValueKey<String>('filters:toggle'), onTap: widget.onCollapse ?? () {}),
          ),
          Positioned(
            left: m.px(8),
            right: m.px(8),
            top: m.px(30),
            bottom: 0,
            // Cards keep their natural size side by side; compact widths fit the 1000 px window; narrower widths or
            // larger text steps stack and wrap cleanly so no control overlaps or is clipped (13 S34, S53d).
            child: LayoutBuilder(
              builder: (context, box) {
                final isCompactWeb = WebLayoutScope.maybeOf(context)?.isCompact == true;
                final stackAt = isCompactWeb ? FilterBand.compactStackBelow : FilterBand.stackBelow;
                final stacked = widget.mayStack && box.maxWidth < m.px(stackAt) - m.px(16);
                // Favorites, History and Lan hold the longer box Scan only installed games: the compact fields come
                // sooner there, so both columns of boxes and Reset stay in sight at the 1200 px window (05 L2, L24f).
                final compactBelow = md.isWardogsGame ? 1080.0 : (md.tab != ServersTab.internet ? 980.0 : 900.0);
                final compact = !stacked && box.maxWidth < m.px(compactBelow) - m.px(16);
                final wrapChecks = stacked && box.maxWidth < m.px(440);
                final nameW = compact ? 95.0 : 150.0;
                final latW = compact ? 74.0 : 90.0;
                final modeW = compact ? 74.0 : 92.0;
                final lblGap = m.px(compact ? 5 : 7);
                final g1 = m.px(compact ? 10 : 30);
                final g2 = m.px(compact ? 10 : 17);
                final groupName = Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    labels(<String>['Name', 'Map'], 31),
                    SizedBox(width: lblGap),
                    fields(<Widget>[
                      SkinField(
                        key: const ValueKey<String>('filter:name'),
                        controller: _typing.name,
                        focusNode: widget.nameFocus,
                        placeholder: 'any',
                        width: nameW,
                        maxLength: 100,
                        onChanged: _typing.typeName,
                        onSubmitted: _typing.submitName,
                      ),
                      SkinField(
                        key: const ValueKey<String>('filter:map'),
                        controller: _typing.map,
                        placeholder: 'any',
                        width: nameW,
                        maxLength: 100,
                        onChanged: _typing.typeMap,
                        onSubmitted: _typing.submitMap,
                      ),
                    ]),
                  ],
                );
                final groupLat = Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    labels(<String>['Latency', 'Version'], 41),
                    SizedBox(width: lblGap),
                    fields(<Widget>[
                      ChoiceBox(
                        key: const ValueKey<String>('filter:latency'),
                        value: md.isWardogsGame || !hostHasQueries ? 'All' : latency,
                        choices: [for (final l in latencyChoices) l.$1],
                        width: latW,
                        enabled: hostHasQueries && !md.isWardogsGame,
                        onChanged: md.isWardogsGame
                            ? (_) {}
                            : (v) => md.setFilters(latency: latencyChoices.firstWhere((x) => x.$1 == v).$2),
                      ),
                      ChoiceBox(
                        key: const ValueKey<String>('filter:version'),
                        value: md.fVersion.isEmpty ? 'All' : md.fVersion,
                        choices: md.versions,
                        width: latW,
                        onChanged: (v) => md.setFilters(version: v == 'All' ? '' : v),
                      ),
                    ]),
                  ],
                );
                final showGeoRegion = md.geoRegionFilterAvailable;
                final groupMode = Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    labels(
                      showGeoRegion ? const <String>['Mode', 'Region'] : const <String>['Mode'],
                      36,
                    ),
                    SizedBox(width: lblGap),
                    fields(<Widget>[
                      ChoiceBox(
                        key: const ValueKey<String>('filter:mode'),
                        value: md.fMode.isEmpty ? 'All' : md.fMode,
                        choices: md.modes,
                        width: modeW,
                        rawOf: md.isWardogsGame ? (c) => c != 'All' : null,
                        onChanged: (v) => md.setFilters(mode: v == 'All' ? '' : v),
                      ),
                      if (showGeoRegion)
                        ChoiceBox(
                          key: const ValueKey<String>('filter:region'),
                          value: md.fGeoRegion.isEmpty ? 'All' : md.fGeoRegion,
                          choices: md.geoRegions,
                          width: modeW,
                          rawOf: md.isWardogsGame ? (c) => c != 'All' : null,
                          onChanged: (v) => md.setFilters(geoRegion: v == 'All' ? '' : v),
                        ),
                    ]),
                  ],
                );
                final Widget fieldCard = cardOf(
                  EdgeInsets.fromLTRB(m.px(compact ? 8 : 10), m.px(9), m.px(compact ? 6 : 8), m.px(9)),
                  stacked
                      ? Wrap(
                          spacing: m.px(16),
                          runSpacing: m.px(8),
                          children: <Widget>[groupName, groupLat, groupMode],
                        )
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            groupName,
                            SizedBox(width: g1),
                            groupLat,
                            SizedBox(width: g2),
                            groupMode,
                          ],
                        ),
                );
                final col1 = ConstrainedBox(
                  constraints: BoxConstraints(minWidth: compact || wrapChecks ? 0 : m.px(168)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      check('Server not full', md.fNotFull, (v) => md.setFilters(notFull: v)),
                      check('Has users playing', md.fHasPlayers, (v) => md.setFilters(hasPlayers: v)),
                      check('Is not password protected', md.fNoPassword, (v) => md.setFilters(noPassword: v)),
                    ],
                  ),
                );
                final col2 = md.isWardogsGame
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          check('Limited Gear', md.fWdLimitedGear, (v) => md.setFilters(wdLimitedGear: v), raw: true),
                          check('Infantry Only', md.fWdInfantryOnly, (v) => md.setFilters(wdInfantryOnly: v), raw: true),
                          check('Hardcore', md.fWdHardcore, (v) => md.setFilters(wdHardcore: v), raw: true),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          if (hostHasGames && md.tab != ServersTab.internet)
                            check('Scan only installed games', md.scanInstalledOnly, md.setScanInstalledOnly),
                          check('Hide unresponsive', md.hideDead, (v) => md.setFilters(dead: v)),
                          // F11: the box is an Internet tab filter.
                          if (md.tab == ServersTab.internet)
                            check('Hide fake servers', md.hideFake, (v) => md.setFilters(fake: v)),
                          check('No bots', md.fNoBots, (v) => md.setFilters(noBots: v)),
                        ],
                      );
                final resetBtn = Padding(
                  padding: EdgeInsets.only(bottom: m.px(2)),
                  // off while the filters stand as Reset leaves them (05 L2b): it has nothing to do
                  child: SmallButton('Reset', key: const ValueKey<String>('filter:reset'), onTap: md.filtersAtReset ? null : md.resetFilters),
                );
                final Widget checkCard = cardOf(
                  EdgeInsets.fromLTRB(m.px(compact ? 8 : 10), m.px(7), m.px(compact ? 6 : 8), m.px(6)),
                  wrapChecks
                      ? Wrap(
                          spacing: m.px(12),
                          runSpacing: m.px(6),
                          crossAxisAlignment: WrapCrossAlignment.end,
                          children: <Widget>[col1, col2, resetBtn],
                        )
                      : Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: <Widget>[
                            Expanded(
                              // the second column goes under the first where both do not fit
                              child: Wrap(
                                spacing: m.px(compact ? 8 : 12),
                                runSpacing: m.px(2),
                                children: <Widget>[col1, col2],
                              ),
                            ),
                            SizedBox(width: m.px(4)),
                            resetBtn,
                          ],
                        ),
                );
                // One group for Tab: a box scrolled out of sight under the band comes after its neighbours, never
                // between the buttons below the band (13 S56a).
                Widget scrolled(Widget cards) => FocusTraversalGroup(
                  child: ScrollLane(
                    builder: (context, ctl) => SingleChildScrollView(controller: ctl, child: cards),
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
                final fieldCap = box.maxWidth * (compact ? 0.52 : 0.62);
                final fieldFitsNatural = box.maxWidth >= m.px(compact ? 740 : 900);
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
                      SizedBox(width: m.px(compact ? 6 : 8)),
                      Expanded(child: checkCard),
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
    this.onCancelRetry,
  });

  /// Active Auto-retry server address ('' when not retrying) and Cancel callback.
  final String retrying;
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
    final spans = <InlineSpan>[
      if (widget.retrying.isNotEmpty) ...<InlineSpan>[
        TextSpan(text: '${tr('Auto-retry')}: ${widget.retrying} '),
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
        const TextSpan(text: '   '),
      ],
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
                        // a notice coming or going fades in 200 ms (L32)
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 200),
                          layoutBuilder: (current, previous) =>
                              Stack(alignment: Alignment.topRight, children: <Widget>[...previous, ?current]),
                          child: KeyedSubtree(
                            key: ValueKey<String>('notice:$noteText'),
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
                                mutedTip: !hasGames && i == 0 ? 'Only in the desktop app.' : null,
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
    this.mutedTip,
  });

  final RehlswIcon icon;
  final String label;
  final String? sub;
  final double width;
  final bool selected;
  final VoidCallback onTap;
  final bool muted;
  final String? mutedTip;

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
                              Label(label, style: t.body, color: fg),
                              if (sub != null)
                                Transform.translate(
                                  offset: const Offset(0, -2),
                                  child: Label(sub!, style: t.secondary, color: subFg),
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
    if (mutedTip != null && mutedTip!.isNotEmpty) {
      item = HoverTip(message: () => mutedTip, child: item);
    }
    return item;
  }
}

/// Traffic meter view: "In" / "Out" (10 muted), a 56 x 13 live graph each on the input grey (In ping-good,
/// Out text-secondary, own scale), the rate right aligned; tooltip with the session totals.
class TrafficView extends StatefulWidget {
  const TrafficView({super.key, required this.meter});

  final TrafficMeter meter;

  /// Width of the words In and Out: 24, wider for a longer word of a language.
  static double _labelW(BuildContext context) {
    final m = RehlswTheme.metricsOf(context);
    final style = RehlswTheme.textOf(context).secondary;
    var w = m.px(24);
    for (final s in const <String>['In', 'Out']) {
      final tp = TextPainter(text: TextSpan(text: tr(s), style: style), textDirection: TextDirection.ltr, maxLines: 1)..layout();
      w = math.max(w, tp.width.ceilToDouble() + m.px(4));
      tp.dispose();
    }
    return w;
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
              decoration: BoxDecoration(color: c.input, borderRadius: BorderRadius.circular(3)),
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
        ..strokeWidth = 1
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
