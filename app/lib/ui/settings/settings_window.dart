import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/pure.dart' as plat;

import '../../core/host_bridge.dart' show AppLibrary;
import '../../core/host_caps.dart' show hostHasDesktop;
import '../../core/lang.dart' show tr;
import '../../core/servers_model.dart';
import '../../core/settings_controller.dart';
import '../../core/ui_settings.dart';
import '../../theme/theme.dart';
import '../classic/px2003.dart';
import '../host_ui_bridge.dart' show openAddGame;
import '../widgets/controls.dart';
import '../widgets/desktop_app.dart' show DesktopAppNotice;
import '../widgets/kit_box.dart';
import '../widgets/menus.dart' show HoverTip;
import '../widgets/paint.dart';
import '../window/native_window.dart';
import '../window/window_frame.dart';
import '../window/window_views.dart';
import 'settings_2003.dart';
import 'tab_games.dart';
import 'tab_interface.dart';
import 'tab_masters.dart';

/// Owns a [SettingsController] for a Settings top-level window or test overlay.
class SettingsHost extends StatefulWidget {
  const SettingsHost({
    super.key,
    required this.ui,
    required this.catalog,
    required this.fs,
    required this.userDir,
    required this.iconOf,
    this.shippedDir = '',
    this.library,
    this.store,
    this.saveNow,
    this.checkUpdates,
    this.isLinksRegistered,
    this.onRegisterLinks,
    this.queryEnv,
    this.servers,
    this.saveProblem,
    this.onResetDefaults,
    this.packageManaged = false,
    this.linksManagedExternally = false,
    this.onClose,
    this.initialTab = SettingsTab.interfaceTab,
    this.webLite = !hostHasDesktop,
  });

  final UiSettings ui;
  final Catalog catalog;
  final plat.Fs fs;
  final String userDir;
  final String shippedDir;
  final String Function(String gameKey) iconOf;
  final AppLibrary? library;
  final ProtectedStore? store;
  final VoidCallback? saveNow;
  final Future<String> Function()? checkUpdates;
  final bool Function()? isLinksRegistered;
  final FutureOr<bool> Function(bool enabled)? onRegisterLinks;
  final QueryEnv? queryEnv;

  /// The Servers window's model: refreshed when a Steam Web API key is saved.
  final ServersModel? servers;

  /// Why settings.json did not take the last write ('' = it did; 13 S19m).
  final String Function()? saveProblem;
  final VoidCallback? onResetDefaults;
  final bool packageManaged;
  final bool linksManagedExternally;
  final VoidCallback? onClose;
  final SettingsTab initialTab;
  final bool webLite;

  /// Check runs only (`--show=settings-masters`, `settings-games`): the tab the window opens with.
  static SettingsTab? sampleTab;

  /// Check runs only (`--show=settings-masters-steam`): Master Servers opens on the Steam entry.
  static bool sampleSteam = false;

  /// The next Settings window opens on Master Servers at this game (08 G23c); taken once.
  static String pendingMasterGame = '';

  /// Notifies an already-open Settings window to switch to Master Servers at a game key.
  static final ValueNotifier<(int, String)> masterRequest = ValueNotifier<(int, String)>((0, ''));
  static int _masterReqSeq = 0;
  static int _openCount = 0;

  /// "Master servers..." of the game [key] (08 G23c): opens or focuses Settings on Master Servers at [key].
  static void openAtMasters(String key, void Function() open) {
    if (_openCount > 0 || WindowViews.instance.isOpen('settings')) {
      pendingMasterGame = '';
      masterRequest.value = (++_masterReqSeq, key);
    } else {
      pendingMasterGame = key;
    }
    open();
  }

  @override
  State<SettingsHost> createState() => _SettingsHostState();
}

class _SettingsHostState extends State<SettingsHost> {
  late final SettingsController _ctl = SettingsController(
    ui: widget.ui,
    catalog: widget.catalog,
    fs: widget.fs,
    userDir: widget.userDir,
    shippedDir: widget.shippedDir,
    library: widget.library,
    store: widget.store,
    saveNow: widget.saveNow,
    checkUpdates: widget.checkUpdates,
    isLinksRegistered: widget.isLinksRegistered,
    onRegisterLinks: widget.onRegisterLinks,
    queryEnv: widget.queryEnv,
    servers: widget.servers,
    saveProblem: widget.saveProblem,
    onResetDefaults: widget.onResetDefaults,
    packageManaged: widget.packageManaged,
    linksManagedExternally: widget.linksManagedExternally,
    initialTab: SettingsHost.sampleTab ?? (SettingsHost.pendingMasterGame.isNotEmpty ? SettingsTab.masters : widget.initialTab),
    masterGame: _takeMasterGame(),
  );

  static String _takeMasterGame() {
    final g = SettingsHost.pendingMasterGame;
    SettingsHost.pendingMasterGame = '';
    return g;
  }

  @override
  void initState() {
    super.initState();
    SettingsHost._openCount++;
    if (SettingsHost.sampleSteam) {
      _ctl.selectMasterGame(_ctl.filteredMasterGames.first);
    }
    SettingsHost.masterRequest.addListener(_onMasterRequest);
    widget.ui.addListener(_fitSoon);
    _fitSoon();
  }

  void _onMasterRequest() {
    final key = SettingsHost.masterRequest.value.$2;
    if (key.isEmpty || !mounted) {
      return;
    }
    _ctl.tab = SettingsTab.masters;
    _ctl.selectMasterByKey(key);
  }

  @override
  void dispose() {
    SettingsHost._openCount--;
    SettingsHost.masterRequest.removeListener(_onMasterRequest);
    widget.ui.removeListener(_fitSoon);
    _ctl.dispose();
    super.dispose();
  }

  /// After the frame that draws the change: the look's title bar height ([NativeWindow.heightShift]) is known then.
  void _fitSoon() => WidgetsBinding.instance.addPostFrameCallback((_) => _fit());

  Size? _asked;

  /// 13 S19g: the window has the size of its page under the look and text step in use. The opener gave one size; a
  /// skin, theme or text step chosen while the window is open (or a step set earlier) needs another, so the window asks
  /// the runner itself: in the middle of the screen when it opens, at its place afterwards. Not as an overlay of
  /// another window (tests without a runner).
  void _fit() {
    if (!mounted || widget.onClose != null) {
      return;
    }
    final want = SettingsWindow.visibleSizeFor(widget.ui);
    if (want == _asked) {
      return;
    }
    final first = _asked == null;
    _asked = want;
    unawaited(NativeWindow.of(context).setSize(want, centre: first));
  }

  void _close() {
    if (widget.onClose != null) {
      widget.onClose!();
    } else {
      NativeWindow.of(context).close();
    }
  }

  @override
  Widget build(BuildContext context) {
    final lib = widget.library;
    return SettingsWindow(
      ctl: _ctl,
      iconOf: widget.iconOf,
      onClose: _close,
      topLevel: widget.onClose == null,
      webLite: widget.webLite,
      onAddGame: lib == null
          ? null
          : (preset) => openAddGame(
              context,
              lib,
              iconOf: widget.iconOf,
              onAdded: (_) => _ctl.setNote('Game added to library.'),
              say: _ctl.setNote,
              preset: preset,
            ),
    );
  }
}

/// Settings top-level window (13 S19; design window-11-settings, 580 x 596).
class SettingsWindow extends StatelessWidget {
  const SettingsWindow({
    super.key,
    required this.ctl,
    required this.iconOf,
    required this.onClose,
    this.topLevel = false,
    this.onAddGame,
    this.webLite = !hostHasDesktop,
  });

  final SettingsController ctl;
  final String Function(String gameKey) iconOf;
  final VoidCallback onClose;
  final bool topLevel;
  final void Function(GameDef? preset)? onAddGame;
  final bool webLite;

  static const Size defaultSize = Size(580, 596);

  /// 2003 Original: fits the Interface bottom row (y 498 + 16 px) with breathing room above the Apply/Close bar across zoom steps.
  static const Size size2003 = Size(560, 570);

  /// 13 S19g: the size of the window under the look and text step of [ui], as the runner shows it. The old window of
  /// 2003 keeps its size, wider only where the language in use needs it (13 S65h); the others are the design at the
  /// zoom of the text step (the page's parts grow with it), never smaller than the design.
  static Size visibleSizeFor(UiSettings ui) {
    if (ui.px2003) {
      return Size(math.max(size2003.width, SettingsInterface2003.windowWidth()), size2003.height - NativeWindow.heightShift);
    }
    final z = zoomOf(metricsFor(preset: ui.preset, textPx: ui.textPx));
    return Size((defaultSize.width * z).ceilToDouble(), (defaultSize.height * z).ceilToDouble() - NativeWindow.heightShift);
  }

  /// How much larger than its design the window is at the metrics [m]: the larger of the layout zoom and the growth of
  /// the text (a text step adds pixels to the 11 px of the design; the Large preset zooms its layout less than that),
  /// never below 1.
  static double zoomOf(RehlswMetrics m) => math.max(1, math.max(m.layout, (11 + m.textSize) / 11));

  /// The room a part with text gets beyond the layout zoom at [m], as a factor (1 where the layout zoom is enough).
  static double textRoom(RehlswMetrics m) => zoomOf(m) / math.max(1, m.layout);

  /// The size the window is opened with (`openWindow` lays sizes out for the reHLSW title bar and takes
  /// [NativeWindow.heightShift] off itself): [visibleSizeFor] when it shows.
  static Size openSizeFor(UiSettings ui) {
    final s = visibleSizeFor(ui);
    return Size(s.width, s.height + NativeWindow.heightShift);
  }

  static RehlswIcon _tabIcon(SettingsTab tab) => switch (tab) {
    SettingsTab.interfaceTab => RehlswIcon.settings,
    SettingsTab.masters => RehlswIcon.server,
    SettingsTab.games => RehlswIcon.games,
  };

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final footH = m.px(41);

    return FocusScope(
      autofocus: true,
      onKeyEvent: (n, e) {
        if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
          onClose();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Focus(
        autofocus: true,
        child: ListenableBuilder(
          listenable: ctl,
          builder: (context, _) {
            final hasApply = ctl.tab == SettingsTab.interfaceTab;
            return LayoutBuilder(
              builder: (context, box) {
                final px2003 = isPx2003(context);
                if (px2003 && box.maxWidth >= 540) {
                  return SettingsShell2003(
                    ctl: ctl,
                    onClose: onClose,
                    topLevel: topLevel,
                    webLite: webLite,
                    page: (tab) => webLite && tab.desktopOnly
                        ? _DesktopSettingsNotice(tab: tab)
                        : switch (tab) {
                            SettingsTab.masters => SettingsMastersTab(ctl: ctl, iconOf: iconOf),
                            _ => SettingsGamesTab(ctl: ctl, iconOf: iconOf, onAddGame: onAddGame),
                          },
                  );
                }
                final compact = box.maxWidth < 480;
                final bevelLight = c.role('frame/light') ?? c.etchLight;
                final bevelDark = c.role('frame/dark') ?? c.etchDark;
                final body = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    TitleBar(title: 'Settings', onClose: topLevel ? null : onClose, closeOnly: topLevel),
                    // Tab strip (centered underline tabs with icons, design window-11-settings)
                    Container(
                      height: m.px(28),
                      color: c.frame,
                      alignment: Alignment.bottomCenter,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            for (final tab in SettingsTab.shown) ...<Widget>[
                              Builder(
                                builder: (context) {
                                  final muted = webLite && tab.desktopOnly;
                                  final btn = Interactive(
                                    key: ValueKey<String>('settings-tab:${tab.name}'),
                                    onTap: () => ctl.tab = tab,
                                    builder: (context, s) {
                                      final active = ctl.tab == tab;
                                      final fg = active
                                          ? (muted ? c.textSecondary : (px2003 ? (c.role('accent/gold') ?? c.text) : c.text))
                                          : (muted
                                              ? (s == Pointer.hover ? c.textMuted : c.textDisabled)
                                              : (s == Pointer.hover ? c.text : c.textMuted));
                                      // a kit skin: the Tab part (13 S87)
                                      final kitTab = px2003
                                          ? null
                                          : c.kit?.pick('Tab', <String, String>{
                                              'State': active ? 'Selected' : (s == Pointer.rest ? 'Rest' : (s == Pointer.hover ? 'Hover' : 'Pressed')),
                                            });
                                      if (kitTab != null) {
                                        final k = kitTab.text(c, 'Label');
                                        final st = k == null ? t.body : kitTextStyle(context, k, t.body);
                                        final kitFg = muted && !active ? c.textDisabled : (st.color ?? c.text);
                                        return KitBox(
                                          set: 'Tab',
                                          pick: kitTab,
                                          height: kitTab.root.h,
                                          padding: EdgeInsets.symmetric(horizontal: m.px(compact ? 6 : 10)),
                                          alignment: Alignment.center,
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: <Widget>[
                                              SkinIcon(_tabIcon(tab), color: kitFg),
                                              SizedBox(width: m.px(compact ? 4 : 6)),
                                              Label(tab.label, style: st, color: kitFg),
                                            ],
                                          ),
                                        );
                                      }
                                      return Container(
                                        height: m.px(26),
                                        padding: EdgeInsets.symmetric(horizontal: m.px(compact ? 6 : 10)),
                                        decoration: px2003
                                            ? BoxDecoration(
                                                color: active ? c.content : c.frame,
                                                border: Border(
                                                  top: BorderSide(color: bevelLight),
                                                  left: BorderSide(color: bevelLight),
                                                  right: BorderSide(color: bevelDark),
                                                  bottom: BorderSide(color: active ? c.content : bevelLight),
                                                ),
                                              )
                                            : BoxDecoration(
                                                border: Border(
                                                  bottom: BorderSide(
                                                    color: active ? (muted ? c.textMuted : c.text) : const Color(0x00000000),
                                                    width: m.px(2),
                                                  ),
                                                ),
                                              ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: <Widget>[
                                            SkinIcon(_tabIcon(tab), color: fg),
                                            SizedBox(width: m.px(compact ? 4 : 6)),
                                            Label(tab.label, style: active ? t.bodyBold : t.body, color: fg),
                                          ],
                                        ),
                                      );
                                    },
                                  );
                                  return muted ? HoverTip(message: () => 'Only in the desktop app.', child: btn) : btn;
                                },
                              ),
                              SizedBox(width: m.px(compact ? 2 : 4)),
                            ],
                          ],
                        ),
                      ),
                    ),
                    Container(height: 1, color: px2003 ? bevelLight : c.separator),
                    // Active tab content
                    Expanded(
                      child: ColoredBox(
                        color: c.content,
                        child: webLite && ctl.tab.desktopOnly
                            ? _DesktopSettingsNotice(tab: ctl.tab)
                            : switch (ctl.tab) {
                                SettingsTab.interfaceTab => SettingsInterfaceTab(ctl: ctl, webLite: webLite),
                                SettingsTab.masters => SettingsMastersTab(ctl: ctl, iconOf: iconOf),
                                SettingsTab.games => SettingsGamesTab(ctl: ctl, iconOf: iconOf, onAddGame: onAddGame),
                              },
                      ),
                    ),
                    Container(height: 1, color: px2003 ? bevelDark : c.separator),
                    // Footer: Web Lite Reset to defaults + status note (S19) + Close / Apply buttons
                    ButtonBarHeight(
                      height: centreIn(footH, m.heightButton).height,
                      child: Container(
                        height: footH,
                        color: c.frame,
                        padding: EdgeInsets.symmetric(horizontal: m.px(compact ? 8 : 10)),
                        child: Row(
                          children: <Widget>[
                            if (webLite && hasApply) ...<Widget>[
                              SkinButton(
                                key: const ValueKey<String>('settings:reset-defaults'),
                                label: 'Reset to defaults',
                                onTap: () => unawaited(confirmWebResetDefaults(context, ctl)),
                              ),
                              SizedBox(width: m.px(compact ? 6 : 8)),
                            ],
                            Expanded(
                              child: ctl.note.isEmpty
                                  ? const SizedBox()
                                  : Label(
                                      ctl.note,
                                      key: const ValueKey<String>('settings:note'),
                                      style: t.secondary,
                                      color: ctl.noteError ? c.danger : c.textSecondary,
                                      ellipsis: true,
                                    ),
                            ),
                            SizedBox(width: m.px(compact ? 6 : 8)),
                            if (hasApply) ...<Widget>[
                              SkinButton(
                                key: const ValueKey<String>('settings:apply'),
                                label: 'Apply',
                                kind: ButtonKind.primary,
                                minWidth: compact ? 56 : 70,
                                onTap: ctl.apply,
                              ),
                              SizedBox(width: m.px(6)),
                              SkinButton(
                                key: const ValueKey<String>('settings:close'),
                                label: 'Close',
                                minWidth: compact ? 56 : 70,
                                onTap: onClose,
                              ),
                            ] else
                              SkinButton(
                                key: const ValueKey<String>('settings:close'),
                                label: 'Close',
                                kind: ButtonKind.primary,
                                minWidth: compact ? 56 : 70,
                                onTap: onClose,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
                return KeyedSubtree(
                  key: const ValueKey<String>('settings-window'),
                  child: px2003
                      ? DecoratedBox(
                          decoration: BoxDecoration(
                            color: c.frame,
                            border: Border(
                              top: BorderSide(color: bevelLight),
                              left: BorderSide(color: bevelLight),
                              right: BorderSide(color: bevelDark),
                              bottom: BorderSide(color: bevelDark),
                            ),
                          ),
                          child: Padding(padding: const EdgeInsets.all(1), child: body),
                        )
                      : body,
                );
              },
            );
          },
        ),
      ),
    );
  }

}

/// Desktop-only tab notice displayed inside Web Lite Settings when a muted tab is clicked.
class _DesktopSettingsNotice extends StatelessWidget {
  const _DesktopSettingsNotice({required this.tab});

  final SettingsTab tab;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final iconColor = c.kit != null ? c.text : c.textSecondary;
    final detail = tab == SettingsTab.masters
        ? 'Custom master server lists, connection checks, and Steam Web API keys require the Windows or Linux desktop app.'
        : 'Managing installed games, custom game entries, and launch paths requires the Windows or Linux desktop app.';
    return DesktopAppNotice(
      key: ValueKey<String>('settings:desktop-notice:${tab.name}'),
      lead: SkinIcon(SettingsWindow._tabIcon(tab), size: 24, color: iconColor),
      headline: '${tr(tab.label)} requires the desktop app',
      body: detail,
      inView: false,
    );
  }
}
