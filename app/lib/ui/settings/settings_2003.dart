import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:rehlsw_platform/pure.dart' as plat;

import '../../core/geo_service.dart';
import '../../core/host_caps.dart';
import '../../core/lang.dart' show Lang, tr;
import '../../core/settings_controller.dart';
import '../../theme/kit.dart' show SkinKit;
import '../../theme/theme.dart';
import '../classic/px2003.dart';
import '../home/about_windows.dart';
import '../servers/bottom_parts.dart' show ChoiceBox;
import '../widgets/controls.dart' show KeyTap;
import '../widgets/list_keys.dart';
import '../widgets/menus.dart' show HoverTip;
import '../window/window_frame.dart';
import 'tab_interface.dart' show confirmWebResetDefaults;
import 'theme_editor_dialog.dart';

/// A tab of the old tab row (13 S97h): 27 high, at least 73 wide and the text plus 14; the chosen one 2 px higher with
/// gold text and open toward the page.
class Tab2003 extends StatelessWidget {
  const Tab2003({super.key, required this.label, required this.selected, required this.onTap, this.muted = false, this.tip});

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool muted;
  final String? tip;

  static double widthOf(String label) => math.max(73, Px.measure(label) + 14);

  @override
  Widget build(BuildContext context) {
    final s = S3.of(context);
    final w = widthOf(label);
    final ink = selected ? s.gold : (muted ? s.dim : s.white);
    Widget tab = KeyTap(
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: PxCanvas(
          sig: (label, selected, muted, s, Lang.changes.value),
          size: Size(w, 27),
          paint: (canvas, _) {
            final top = selected ? 0.0 : 2.0;
            const bot = 26.0;
            void h(double x0, double x1, double y, Color c) => Px.fill(canvas, c, x0, y, x1 - x0 + 1, 1);
            void v(double x, double y0, double y1, Color c) => Px.fill(canvas, c, x, y0, 1, y1 - y0 + 1);
            h(0, w - (selected ? 4 : 3), top, s.light);
            v(0, top, bot, s.light);
            v(w - 2, top + 1, bot - 1, s.dark);
            if (selected) {
              h(0, 0, bot, s.light);
              h(w - 1, w - 1, bot, s.light);
            } else {
              h(0, w - 1, bot, s.light);
            }
            Px.draw(canvas, label, ink, 6, selected ? 18 : 19);
          },
        ),
      ),
    );
    if (tip != null && tip!.isNotEmpty) {
      tab = HoverTip(message: () => tip, child: tab);
    }
    return tab;
  }
}

/// The old Settings window (13 S97h, picture `01-interface`): tabs from 8, 39; the page frame under them down to 37 px
/// above the bottom; the note and Apply, Close under it.
class SettingsShell2003 extends StatelessWidget {
  const SettingsShell2003({
    super.key,
    required this.ctl,
    required this.onClose,
    required this.topLevel,
    required this.page,
    this.webLite = !hostHasDesktop,
  });

  final SettingsController ctl;
  final VoidCallback onClose;
  final bool topLevel;
  final bool webLite;

  /// The page of a tab other than Interface.
  final Widget Function(SettingsTab tab) page;

  static final Map<(plat.SizePreset, SkinKit?), RehlswMetrics> _normMetricsCache =
      <(plat.SizePreset, SkinKit?), RehlswMetrics>{};

  static RehlswMetrics _normalizedMetrics(plat.SizePreset preset, SkinKit? kit) =>
      _normMetricsCache.putIfAbsent((preset, kit), () {
        final base = metricsFor(preset: preset, textPx: 0);
        return kit == null ? base : kit.chrome(base);
      });

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final s = S3.of(context);
    final hasApply = ctl.tab == SettingsTab.interfaceTab;
    var x = 8.0;
    final tabs = <Widget>[];
    for (final tab in SettingsTab.shown) {
      final muted = webLite && tab.desktopOnly;
      tabs.add(
        Positioned(
          left: x,
          top: 39,
          child: Tab2003(
            key: ValueKey<String>('settings-tab:${tab.name}'),
            label: tab.label,
            selected: ctl.tab == tab,
            muted: muted,
            tip: muted ? 'Only in the desktop app.' : null,
            onTap: () => ctl.tab = tab,
          ),
        ),
      );
      x += Tab2003.widthOf(tab.label);
    }
    final tabsEnd = x;
    final shell = ColoredBox(
      key: const ValueKey<String>('settings-window'),
      color: s.window,
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth, h = box.maxHeight;
          return Stack(
            children: <Widget>[
              Positioned(left: 0, right: 0, top: 0, child: TitleBar(title: 'Settings', onClose: topLevel ? null : onClose, closeOnly: topLevel)),
              Positioned.fill(
                child: IgnorePointer(
                  child: PxCanvas(
                    sig: (w, h, tabsEnd, s),
                    paint: (canvas, _) {
                      // the line under the tabs, then the page: light left, dark right and bottom
                      Px.fill(canvas, s.light, tabsEnd, 65, w - 8 - tabsEnd, 1);
                      Px.fill(canvas, s.light, 8, 66, 1, h - 37 - 66);
                      Px.fill(canvas, s.dark, w - 9, 66, 1, h - 37 - 66);
                      Px.fill(canvas, s.dark, 8, h - 38, w - 16, 1);
                    },
                  ),
                ),
              ),
              ...tabs,
              if (ctl.tab == SettingsTab.interfaceTab)
                Positioned(
                  left: 0,
                  top: 0,
                  right: 9,
                  bottom: 38,
                  child: ClipRect(child: SettingsInterface2003(ctl: ctl, webLite: webLite)),
                )
              else
                Positioned(left: 9, top: 66, right: 9, bottom: 38, child: page(ctl.tab)),
              if (webLite && hasApply)
                Positioned(
                  left: 12,
                  top: h - 30,
                  child: PxButton(
                    'Reset to defaults',
                    key: const ValueKey<String>('settings:reset-defaults'),
                    minWidth: 110,
                    onTap: () => unawaited(confirmWebResetDefaults(context, ctl)),
                  ),
                ),
              if (ctl.note.isNotEmpty)
                () {
                  final resetReserve = webLite && hasApply ? (12 + PxButton.widthOf('Reset to defaults', minWidth: 110) + 10) : 20.0;
                  final noteW = math.max(40.0, w - resetReserve - 16 - (hasApply ? 188 : 100));
                  return Positioned(
                    left: resetReserve,
                    top: h - 26,
                    child: PxLabel(
                      ctl.note,
                      key: const ValueKey<String>('settings:note'),
                      size: 11,
                      color: ctl.noteError ? s.error : s.dim,
                      width: noteW,
                    ),
                  );
                }(),
              Positioned(
                right: 12,
                top: h - 30,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    if (hasApply) ...<Widget>[
                      PxButton('Apply', key: const ValueKey<String>('settings:apply'), isDefault: true, onTap: ctl.apply),
                      const SizedBox(width: 8),
                    ],
                    PxButton('Close', key: const ValueKey<String>('settings:close'), isDefault: !hasApply, onTap: onClose),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
    final norm = m.layout != 1.0 || m.textSize != 0;
    final effMetrics = norm ? _normalizedMetrics(ctl.density, c.kit) : m;
    final listExtra = RehlswTheme.listExtraOf(context);
    final effText = norm
        ? RehlswTextStyles(effMetrics, listExtra: listExtra, fontFamily: c.kit?.textFamily)
        : RehlswTheme.textOf(context);
    return RehlswTheme(
      colors: c,
      metrics: effMetrics,
      text: effText,
      listExtra: listExtra,
      smoothWindows: RehlswTheme.smoothOf(context),
      child: DefaultTextStyle(
        style: effText.body.copyWith(color: c.text),
        child: shell,
      ),
    );
  }
}

/// The Interface page at the old places (window coordinates): two columns of 255 from 21 and 284 in the old 560 px
/// window; a wider window widens both columns alike, and a button is never narrower than its label (13 S65h).
class SettingsInterface2003 extends StatefulWidget {
  const SettingsInterface2003({super.key, required this.ctl, this.webLite = !hostHasDesktop});

  final SettingsController ctl;
  final bool webLite;

  /// The widths of two buttons that share [room] with [gap] between them: [first] for the left one, moved only as far
  /// as a label needs; labels that cannot both fit (a window under [windowWidth]) keep [first].
  static (double, double) pairWidths(String a, String b, double room, double first, {double gap = 8}) {
    // a button of a given width shows its whole label from 6 px in
    final needA = Px.measure(a) + 12, needB = Px.measure(b) + 12;
    final both = room - gap;
    if (needA + needB > both) {
      return (first, both - first);
    }
    final wa = first.clamp(needA, both - needB).toDouble();
    return (wa, both - wa);
  }

  /// The width of one column in a page [width] wide (the window less the 9 px of its right frame).
  static double columnWidth(double width) => math.max(255, ((width + 9 - 50) / 2).floorToDouble());

  static double _labelColumn() => math.max(
    47.0,
    math.max(Px.measure('Skin'), math.max(Px.measure('Theme'), Px.measure('Size'))) + 5,
  );

  /// The window width the page needs in the language in use: the old 560, or more where a row of a column (two
  /// buttons, a check box with its label, a label with its box) is wider than the old 255.
  static double windowWidth() {
    double pair(String a, String b, double gap) => Px.measure(a) + 12 + gap + Px.measure(b) + 12;
    double check(String label) => 21 + Px.measure(label) + 2;
    var col = 255.0;
    for (final need in <double>[
      pair('Open folder...', 'New template', 8),
      pair('Check for updates', 'Credits...', 8),
      pair('Checking...', 'Credits...', 8),
      pair('Customize...', 'Import...', 6),
      check('Close all windows when a game starts'),
      check('Open rehlsw:// links'),
      check('Check for updates automatically'),
      check('Window animations'),
      check('Auto-refresh visible servers'),
      check('Reset filters when switching games'),
      check('Hide fake players'),
      check('Look up country and region'),
      check('Split Europe into sub-regions'),
      check('Filter by country instead of region'),
      Px.measure(tr('Appearance').toUpperCase(), raw: true) + 8 + PxButton.widthOf('Reset', minWidth: 72),
      Px.measure('Reset to defaults') + 12,
      _labelColumn() + 120,
    ]) {
      col = math.max(col, need.ceilToDouble());
    }
    return 2 * col + 50;
  }

  @override
  State<SettingsInterface2003> createState() => _SettingsInterface2003State();
}

class _SettingsInterface2003State extends State<SettingsInterface2003> {
  SettingsController get ctl => widget.ctl;

  void _setGeoEnabled(bool enabled) {
    ctl.settings.setBool(GeoService.enabledSettingKey, enabled);
    GeoService.instance.setEnabled(enabled);
    ctl.saveNow?.call();
    ctl.servers?.touched();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, box) => _page(context, SettingsInterface2003.columnWidth(box.maxWidth)));

  Widget _page(BuildContext context, double col) {
    final s = S3.of(context);
    final desktop = !widget.webLite;
    // the right column, its label column (Skin, Theme) and the boxes beside it
    final rx = 21 + col + 8;
    final labelW = SettingsInterface2003._labelColumn();
    final checkLabel = ctl.checkingUpdates ? 'Checking...' : 'Check for updates';
    final (folderW, templateW) =
        SettingsInterface2003.pairWidths('Open folder...', 'New template', col, ((col - 8) / 2).ceilToDouble());
    final (checkW, creditsW) =
        SettingsInterface2003.pairWidths(checkLabel, 'Credits...', col, ((col - 8) / 2).ceilToDouble());
    final (customW, importW) =
        SettingsInterface2003.pairWidths('Customize...', 'Import...', col, ((col - 6) / 2).ceilToDouble(), gap: 6);
    final geoEnabled = ctl.settings.getBool(GeoService.enabledSettingKey, true);
    final langAt = ctl.languages.indexWhere((l) => l.key.toLowerCase() == ctl.language.toLowerCase());
    final resetW = PxButton.widthOf('Reset', minWidth: 72);
    final appearanceHeading = tr('Appearance').toUpperCase();
    final appearanceMaxW = !ctl.coloursAtBase && Px.measure(appearanceHeading, raw: true) + 8 + resetW > col
        ? math.max(0.0, col - resetW - 8)
        : null;
    Widget head(String t, double x, double baseline, {double? width, bool raw = false}) =>
        Positioned(left: x, top: baseline - 12, child: PxLabel(t, color: s.gold, width: width, raw: raw));
    Widget text(String t, double x, double baseline) => Positioned(left: x, top: baseline - 12, child: PxLabel(t));
    Widget button(String key, String label, double x, double y, double w, VoidCallback? on, {double h = 25}) =>
        Positioned(left: x, top: y, child: PxButton(label, key: ValueKey<String>(key), width: w, height: h, onTap: on));
    Widget check(String key, String label, double x, double y, bool v, ValueChanged<bool>? on, {bool enabled = true, String? tip}) {
      Widget box = PxCheck(label, key: ValueKey<String>(key), checked: v, enabled: enabled, onChanged: on);
      if (tip != null && tip.isNotEmpty) {
        box = HoverTip(message: () => tip, child: box);
      }
      return Positioned(left: x, top: y, child: box);
    }

    return Stack(
      children: <Widget>[
        // Left column: Language, Behavior, About reHLSW
        head('LANGUAGE', 21, 88),
        Positioned(
          left: 21,
          top: 101,
          width: col,
          height: 150,
          // 13 S19b (old NameList): arrows, Page, Home, End and type-ahead; the chosen language comes into view
          child: ListKeys(
            names: [for (final l in ctl.languages) l.name],
            selected: langAt,
            onSelect: (i) => ctl.setLanguage(ctl.languages[i].key),
            child: PxPanel(
              step: 20,
              contentHeight: (_) => 2.0 + ctl.languages.length * 20 + 2,
              reveal: langAt < 0 ? null : (y: 2.0 + langAt * 20, h: 20.0),
              builder: (context, pw) => Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (e) {
                  final i = ((e.localPosition.dy - 2) / 20).floor();
                  if (i >= 0 && i < ctl.languages.length) {
                    ctl.setLanguage(ctl.languages[i].key);
                  }
                },
                child: PxCanvas(
                  sig: (
                    pw,
                    langAt,
                    s,
                    Px.look,
                    Lang.changes.value,
                    Object.hashAll(<String>[for (final l in ctl.languages) l.name]),
                  ),
                  paint: (canvas, _) {
                    for (var i = 0; i < ctl.languages.length; i++) {
                      final y = 2.0 + i * 20;
                      final sel = i == langAt;
                      if (sel) {
                        Px.fill(canvas, s.selection, 2, y, pw - 4, 20);
                      }
                      Px.draw(canvas, ctl.languages[i].name, sel ? s.white : s.base, 8, y + 14);
                    }
                  },
                ),
              ),
            ),
          ),
        ),
        if (desktop) button('settings:lang-folder', 'Open folder...', 21, 258, folderW, ctl.openLanguageFolder, h: 24),
        if (desktop) button('settings:lang-template', 'New template', 21 + folderW + 8, 258, templateW, ctl.createLanguageTemplate, h: 24),
        if (desktop) ...<Widget>[
          head(tr('Behavior').toUpperCase(), 21, 304, raw: true),
          text('Start window', 21, 321),
          Positioned(
            left: 21,
            top: 326,
            child: ChoiceBox(
              key: const ValueKey<String>('settings:start-window'),
              value: ctl.startWindow,
              choices: SettingsController.startWindowChoices,
              labelOf: SettingsController.startWindowLabel,
              shownOf: SettingsController.startWindowLabel,
              width: col,
              onChanged: ctl.setStartWindow,
            ),
          ),
          check('settings:close-on-launch', 'Close all windows when a game starts', 21, 353, ctl.closeOnLaunch, ctl.setCloseOnLaunch),
          check(
            'settings:links-register',
            'Open rehlsw:// links',
            21,
            373,
            ctl.linksManagedExternally ? true : ctl.registerLinks,
            ctl.linksManagedExternally ? null : ctl.setRegisterLinks,
            enabled: !ctl.linksManagedExternally,
          ),
        ],
        head(tr('About reHLSW').toUpperCase(), 21, desktop ? 414 : 276, raw: true),
        Positioned(left: 21, top: desktop ? 424 : 286, child: PxLabel('Version ${ctl.versionText}', size: 11, color: s.dim)),
        if (desktop)
          button(
            'settings:check-updates',
            checkLabel,
            21,
            442,
            checkW,
            ctl.checkingUpdates ? null : () => unawaited(ctl.runUpdateCheck()),
            h: 24,
          ),
        button(
          'settings:credits',
          'Credits...',
          desktop ? 21 + checkW + 8 : 21,
          desktop ? 442 : 304,
          creditsW,
          () => unawaited(showCredits(context)),
          h: 24,
        ),
        if (desktop)
          check(
            'settings:update-auto',
            'Check for updates automatically',
            21,
            473,
            ctl.packageManaged ? false : ctl.autoUpdates,
            ctl.packageManaged ? null : ctl.setAutoUpdates,
            enabled: !ctl.packageManaged,
          ),
        // Right column: Appearance, Server list, Location
        head(appearanceHeading, rx, 88, width: appearanceMaxW, raw: true),
        if (!ctl.coloursAtBase)
          button(
            'settings:colour-reset',
            'Reset',
            rx + col - resetW,
            73,
            resetW,
            ctl.resetColours,
            h: 20,
          ),
        text('Skin', rx, 114),
        Positioned(
          left: rx + labelW,
          top: 99,
          child: ChoiceBox(
            key: const ValueKey<String>('settings:skin'),
            value: ctl.skin,
            choices: ctl.skinNames,
            width: col - labelW,
            onChanged: ctl.selectSkin,
          ),
        ),
        text('Theme', rx, 140),
        Positioned(
          left: rx + labelW,
          top: 125,
          child: ChoiceBox(
            key: const ValueKey<String>('settings:theme'),
            value: ctl.theme,
            choices: ctl.themeNames,
            width: col - labelW,
            onChanged: ctl.selectTheme,
          ),
        ),
        button('settings:theme-customize', 'Customize...', rx, 153, customW, () => unawaited(showThemeEditor(context, ctl)), h: 24),
        button('settings:theme-import', 'Import...', rx + customW + 6, 153, importW, () => unawaited(ctl.importTheme()), h: 24),
        text('Size', rx, 198),
        Positioned(
          left: rx + labelW,
          top: 183,
          child: ChoiceBox(
            key: const ValueKey<String>('settings:density'),
            value: identical(ctl.density, plat.SizePreset.compact) ? 'Compact' : (identical(ctl.density, plat.SizePreset.large) ? 'Large' : 'Default'),
            choices: const <String>['Compact', 'Default', 'Large'],
            width: col - labelW,
            onChanged: (x) =>
                ctl.selectDensity(x == 'Compact' ? plat.SizePreset.compact : (x == 'Large' ? plat.SizePreset.large : plat.SizePreset.normal)),
          ),
        ),
        check('settings:smooth', 'Window animations', rx, 213, ctl.smoothWindows, ctl.setSmoothWindows),
        head(tr('Server list').toUpperCase(), rx, 256, raw: true),
        if (desktop) ...<Widget>[
          check(
            'settings:auto-refresh-toggle',
            'Auto-refresh visible servers',
            rx,
            268,
            ctl.autoRefreshSeconds != '0',
            ctl.setAutoRefreshEnabled,
          ),
          Positioned(
            left: rx,
            top: 288,
            child: ChoiceBox(
              key: const ValueKey<String>('settings:auto-refresh-seconds'),
              value: ctl.autoRefreshSeconds,
              choices: SettingsController.autoRefreshChoices,
              labelOf: SettingsController.autoRefreshLabel,
              shownOf: SettingsController.autoRefreshLabel,
              rawOf: (v) => v != '0',
              width: 72,
              onChanged: ctl.setAutoRefreshSeconds,
            ),
          ),
        ],
        check(
          'settings:reset-filters-game-switch',
          'Reset filters when switching games',
          rx,
          desktop ? 316 : 268,
          ctl.resetFiltersOnGameSwitch,
          ctl.setResetFiltersOnGameSwitch,
        ),
        check(
          'settings:hide-fake-players',
          'Hide fake players',
          rx,
          desktop ? 336 : 288,
          ctl.hideFakePlayers,
          ctl.setHideFakePlayers,
        ),
        head(tr('Location').toUpperCase(), rx, desktop ? 378 : 330, raw: true),
        check(
          'settings:geoip-enabled',
          'Look up country and region',
          rx,
          desktop ? 390 : 342,
          geoEnabled,
          _setGeoEnabled,
          tip: 'Works offline with a local database.',
        ),
        check(
          'settings:split-eu-regions',
          'Split Europe into sub-regions',
          rx,
          desktop ? 410 : 362,
          ctl.splitEuRegions,
          geoEnabled && !ctl.filterByCountry ? ctl.setSplitEuRegions : null,
          enabled: geoEnabled && !ctl.filterByCountry,
        ),
        check(
          'settings:filter-by-country',
          'Filter by country instead of region',
          rx,
          desktop ? 430 : 382,
          ctl.filterByCountry,
          geoEnabled ? ctl.setFilterByCountry : null,
          enabled: geoEnabled,
        ),
      ],
    );
  }
}
