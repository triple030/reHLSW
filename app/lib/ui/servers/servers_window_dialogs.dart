part of 'servers_window.dart';

/// Secondary top-level windows and dialog launchers for [ServersWindow].
extension _ServersWindowDialogs on _ServersWindowState {
  /// 05 L17c, 08 G62: "This server's game is not in reHLSW yet. Add the game?", then Add a game at step 2.
  Future<void> _offerNewGame(FoundServer f, String address, String name) async {
    final lib = widget.library;
    if (lib == null || !mounted) {
      return;
    }
    final a = await AppJoinUi(() => context, iconOf: (_) => '').ask('Add a server', "This server's game is not in reHLSW yet. Add the game?", const ['Add', 'Cancel']);
    if (a != 'Add' || !mounted) {
      return;
    }
    await showAddGameWindow(context, addGameFlowOf(lib), server: f, address: address, name: name);
  }

  void _openTraceroute([ListRow? row]) {
    final host = (row ?? _m.selected)?.rec.host ?? '';
    unawaited(showTracerouteDialog(context, initialHost: host));
  }

  void _openExportDialog([List<ListRow>? rows]) {
    final listName = _m.tab == ServersTab.lists
        ? _m.lists.current
        : (_m.game.isNotEmpty ? _m.game : _m.tab.label);
    showExportDialog(
      context,
      model: _m,
      listName: listName,
      rows: rows ?? _m.view,
      files: widget.files,
      store: widget.store,
    );
  }

  /// The Games window (08 G0) from the nav bar: its own top-level window of this process (kept place, else beside this
  /// one); where there is none (tests, other systems) inside this window.
  /// The Games window opens at its kept size ([gamesOpenSize], 13 S50).
  Future<void> _openGames() async {
    final lib = widget.library;
    if (lib == null) {
      if (!widget.hasGames) {
        _openGamesDesktopNotice();
      }
      return;
    }
    if (_openingGames) {
      return;
    }
    if (NativeWindow.multiWindow) {
      _openingGames = true;
      try {
        if (await NativeWindow.instance.openWindow('games', gamesOpenSize(_ui), at: _ui.windowPlace('games'), title: 'Games') != null) {
          return;
        }
      } finally {
        _openingGames = false;
      }
    }
    if (!mounted || _gamesHere != null) {
      return;
    }
    final overlay = Overlay.of(context);
    late OverlayEntry e;
    var closed = false;
    void close() {
      if (closed) {
        return;
      }
      closed = true;
      e.remove();
      e.dispose();
      if (identical(_gamesHere, e)) {
        _closeGamesHere = null;
        if (mounted) {
          _setState(() => _gamesHere = null);
        } else {
          _gamesHere = null;
        }
      }
    }

    e = OverlayEntry(
      // 13 S28a, S28b: the theme of the opener as it is now; the keyboard is the panel's, Escape closes it
      builder: (_) => OpenerTheme(
        from: context,
        child: ThemedModal(
          onEscape: close,
          builder: (ctx, theme, metrics) {
            final box = _boxed(
              key: const ValueKey<String>('games-window'),
              title: 'Games',
              onClose: close,
              width: metrics.px(290),
              height: metrics.px(640),
              theme: theme,
              metrics: metrics,
              ctx: ctx,
              child: GamesWindow(
                library: lib,
                ui: _ui,
                iconOf: (k, [mod = '', entry = '']) => gameIconOf(_m.catalog, _m.iconOf, k, mod, entry),
                actions: gamesActions(
                  lib,
                  widget.launcher,
                  system: widget.system,
                  findServers: (name) {
                    close();
                    findServersOf(_m, name);
                  },
                ),
                onClose: close,
              ),
            );
            if (NativeWindow.canOpenFurther) {
              return FloatingPanel(width: metrics.px(290), height: metrics.px(640), shift: const Offset(-260, 0), child: box);
            }
            return Stack(
              children: <Widget>[
                Positioned.fill(child: ModalScrim(onTap: close)),
                Center(child: box),
              ],
            );
          },
        ),
      ),
    );
    overlay.insert(e);
    _closeGamesHere = close;
    _setState(() => _gamesHere = e);
  }

  /// Web Lite fallback for the Games tab: opens a framed notice explaining that Games requires the desktop app.
  void _openGamesDesktopNotice() {
    if (!mounted || _gamesHere != null) {
      return;
    }
    final overlay = Overlay.of(context);
    late OverlayEntry e;
    var closed = false;
    void close() {
      if (closed) {
        return;
      }
      closed = true;
      e.remove();
      e.dispose();
      if (identical(_gamesHere, e)) {
        _closeGamesHere = null;
        if (mounted) {
          _setState(() => _gamesHere = null);
        } else {
          _gamesHere = null;
        }
      }
    }

    e = OverlayEntry(
      builder: (_) => OpenerTheme(
        from: context,
        child: ThemedModal(
          onEscape: close,
          builder: (ctx, theme, metrics) => LayoutBuilder(
            builder: (_, box) {
              final w = math.min(metrics.px(440), math.max(240.0, box.maxWidth.isFinite ? box.maxWidth - 20 : 440.0));
              final h = math.min(metrics.px(290), math.max(180.0, box.maxHeight.isFinite ? box.maxHeight - 20 : 290.0));
              final panel = _boxed(
                key: const ValueKey<String>('games-window'),
                title: 'Games',
                onClose: close,
                width: w,
                height: h,
                theme: theme,
                metrics: metrics,
                ctx: ctx,
                ownFrame: theme.kit != null || theme.hasSharpCorners,
                child: ColoredBox(
                  color: theme.content,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      TitleBar(title: 'Games', onClose: close),
                      Expanded(
                        child: DesktopAppNotice(
                          lead: SkinIcon(RehlswIcon.games, size: 24, color: theme.kit != null ? theme.text : theme.textSecondary),
                          headline: '${tr('Games')} requires the desktop app',
                          body: '',
                          inView: false,
                        ),
                      ),
                    ],
                  ),
                ),
              );
              return ScrimPanel(width: w, height: h, onScrim: close, child: panel);
            },
          ),
        ),
      ),
    );
    overlay.insert(e);
    _closeGamesHere = close;
    _setState(() => _gamesHere = e);
  }

  /// Games > Add a game... of the classic menu bar (08 G50).
  void _addGame() {
    final lib = widget.library;
    if (lib == null) {
      return;
    }
    openAddGame(
      context,
      lib,
      iconOf: (k) => gameIconOf(_m.catalog, _m.iconOf, k),
      onAdded: (id) => _m.note = id == null ? '' : 'Game added to library.',
      say: (s) {
        _m.note = s;
        _m.touched();
      },
    );
  }

  /// 13 S98n: Games > Find installed games (08 G9 to G12) at once; the count goes to the footer's note.
  Future<void> _findGames() async {
    final lib = widget.library;
    if (lib == null || lib.finding) {
      return;
    }
    // 08 G12a: in steps, the note says it looks
    _m.note = 'Looking for installed games ...';
    _m.touched();
    final n = await lib.findInstalledAsync();
    _m.note = n > 0 ? '${counted(n, 'installed game')} found.' : 'No new installed games found.';
    _m.touched();
  }

  /// Settings top-level window (13 S19, S52: centred every time; overlay in tests without a runner).
  Future<void> _openSettings() async {
    OpenPopups.closeAll();
    if (_openingSettings) {
      return;
    }
    if (NativeWindow.multiWindow) {
      _openingSettings = true;
      try {
        if (await NativeWindow.instance.openWindow(
              'settings',
              // 13 S19g: the size of the look's page at the text step in use
              SettingsWindow.openSizeFor(_ui),
              centre: true,
              title: 'Settings',
            ) !=
            null) {
          return;
        }
      } finally {
        _openingSettings = false;
      }
    }
    if (!mounted) {
      return;
    }
    if (_settingsHere != null) {
      return;
    }
    final overlay = Overlay.of(context);
    late OverlayEntry e;
    var closed = false;
    void close() {
      if (closed) {
        return;
      }
      closed = true;
      if (DebugLog.enabled) {
        DebugLog.log('win', 'close kind=settings overlay=true');
      }
      e.remove();
      e.dispose();
      if (identical(_settingsHere, e)) {
        _settingsHere = null;
        _closeSettingsHere = null;
      }
    }

    e = OverlayEntry(
      builder: (_) => ListenableBuilder(
        listenable: _ui,
        builder: (ctx, _) {
          final c = _ui.colors;
          final m = metricsFor(preset: _ui.preset, textPx: _ui.textPx);
          final want = SettingsWindow.visibleSizeFor(_ui);
          Widget buildAt(double w, double h, {required bool mobileFull}) {
            final settingsChild = SettingsHost(
              ui: _ui,
              catalog: _m.catalog,
              fs: _m.fs,
              userDir: _m.userDir,
              iconOf: (k) => gameIconOf(_m.catalog, _m.iconOf, k),
              library: widget.library,
              store: widget.store,
              saveNow: _m.settingsChanged,
              queryEnv: _m.net.queryEnv,
              servers: _m,
              onClose: close,
            );
            final Widget host = mobileFull
                ? SizedBox(
                    key: const ValueKey<String>('settings-floating'),
                    width: w,
                    height: h,
                    child: ColoredBox(color: c.content, child: settingsChild),
                  )
                : WindowPopIn(
                    enabled: _ui.smoothWindows,
                    child: _boxed(
                      key: const ValueKey<String>('settings-floating'),
                      title: 'Settings',
                      onClose: close,
                      width: w,
                      height: h,
                      theme: c,
                      metrics: m,
                      ctx: ctx,
                      ownFrame: true,
                      child: settingsChild,
                    ),
                  );
            final listExtra = (_ui.preset.text - 11).toDouble();
            final text = _ui.textStylesFor(m, colors: c);
            final theme = RehlswTheme(
              colors: c,
              metrics: m,
              text: text,
              listExtra: listExtra,
              smoothWindows: _ui.smoothWindows,
              child: mobileFull
                  ? ThemedModal(onEscape: close, builder: (_, _, _) => host)
                  : kIsWeb
                  ? ThemedModal(onEscape: close, builder: (_, _, _) => ScrimPanel(width: w, height: h, onScrim: close, child: host))
                  : NativeWindow.canOpenFurther
                  ? FloatingPanel(width: w, height: h, child: host)
                  : Center(child: host),
            );
            return DefaultTextStyle(
              style: theme.text.body.copyWith(color: c.text),
              child: theme,
            );
          }

          return LayoutBuilder(
            builder: (layoutCtx, box) {
              final isMobile = WebLayoutScope.maybeOf(layoutCtx)?.isMobile == true;
              if (isMobile && box.maxWidth.isFinite && box.maxHeight.isFinite) {
                return buildAt(box.maxWidth, box.maxHeight, mobileFull: true);
              }
              final maxW = box.maxWidth.isFinite ? math.max(320.0, box.maxWidth - 20) : want.width;
              final maxH = box.maxHeight.isFinite ? math.max(320.0, box.maxHeight - 20) : want.height;
              return buildAt(math.min(want.width, maxW), math.min(want.height, maxH), mobileFull: false);
            },
          );
        },
      ),
    );
    overlay.insert(e);
    _settingsHere = e;
    _closeSettingsHere = close;
    if (DebugLog.enabled) {
      DebugLog.log('win', 'open kind=settings overlay=true');
    }
  }

  /// 13 S53g: Games and Settings of the reHLSW nav bar and the classic icon bar: in multi-window mode bring an already
  /// open window to the front with one click; in overlay mode (Web / tests) toggle it closed.
  Future<void> _toggleWindow(String kind) async {
    final v = WindowViews.instance.viewOf(kind);
    if (NativeWindow.multiWindow && v != null) {
      await (kind == 'games' ? _openGames() : _openSettings());
      return;
    }
    final here = kind == 'games' ? _closeGamesHere : _closeSettingsHere;
    if (here != null) {
      here();
      return;
    }
    await (kind == 'games' ? _openGames() : _openSettings());
  }

  /// A window laid over this one without a runner (tests, other systems): the reHLSW box, or the frame of a program wide
  /// look (13 S100, W7) with the window's own title bar left out.
  Widget _boxed({
    required Key key,
    required String title,
    required VoidCallback onClose,
    required double width,
    required double height,
    required RehlswColors theme,
    required RehlswMetrics metrics,
    required Widget child,
    BuildContext? ctx,
    bool ownFrame = false,
  }) => Container(
    key: key,
    width: width,
    height: height,
    decoration: BoxDecoration(
      borderRadius: ownFrame ? null : BorderRadius.circular(metrics.px(8)),
      border: Border.all(color: theme.edge),
      boxShadow: dialogShadows(theme),
    ),
    clipBehavior: Clip.antiAlias,
    child: child,
  );

  /// Server info window of a row (06 S0): its own top-level window, one per server (the same server again: its window comes
  /// to the front), in the middle of the screen every time, size kept; where there is no runner (tests) inside this window.
  Future<void> _openInfo(ListRow r) async {
    final kind = WindowViews.instance.infoKind(r);
    final first = _ui.infoSize;
    final open = first + Offset(_ui.infoCvars ? UiSettings.infoCvarsWidth : 0, 0);
    final shift = WindowViews.instance.infoShift(kind);
    // not by the window kind: servers without an address share one
    final key = r.key;
    if (_openingInfo.contains(key)) {
      return;
    }
    if (NativeWindow.multiWindow) {
      _openingInfo.add(key);
      try {
        if (await NativeWindow.instance.openWindow(kind, open, centre: true, shift: shift, title: infoWindowName, fill: infoWindowFill(r)) != null) {
          return;
        }
      } finally {
        _openingInfo.remove(key);
      }
    }
    if (!mounted || _infoHere.containsKey(key)) {
      return;
    }
    final overlay = Overlay.of(context);
    late OverlayEntry e;
    var closed = false;
    void close() {
      if (closed) {
        return;
      }
      closed = true;
      if (DebugLog.enabled) {
        DebugLog.log('win', 'close kind=$kind overlay=true');
      }
      if (identical(_infoHere[key], e)) {
        _infoHere.remove(key);
        _closeInfoHere.remove(key);
      }
      e.remove();
      e.dispose();
    }

    e = OverlayEntry(
      // 13 S28a, S28b: the theme of the opener as it is now; the keyboard is the panel's, Escape closes it
      builder: (_) => OpenerTheme(
        from: context,
        child: ThemedModal(
          onEscape: close,
          builder: (ctx, theme, metrics) {
            final panel = ListenableBuilder(
              listenable: _ui,
              builder: (context, _) => _boxed(
                key: const ValueKey<String>('info-overlay'),
                title: 'Server info',
                onClose: close,
                width: _ui.infoSize.width + (_ui.infoCvars ? UiSettings.infoCvarsWidth : 0),
                height: _ui.infoSize.height,
                theme: theme,
                metrics: metrics,
                ctx: context,
                child: ServerInfoWindow(
                  model: _m,
                  ui: _ui,
                  row: r,
                  paused: (row) => _join.quiet(row) || _m.isTrafficPaused,
                  autoRetry: () => _join.autoRetry,
                  setAutoRetry: hostHasGames ? _setAutoRetry : null,
                  isRetrying: (row) => _join.retrying?.key == row.key,
                  onConnect: (x) {
                    final fullAuto = x.row.full && _join.autoRetry;
                    if (!fullAuto && _join.retrying?.key != x.key) {
                      close();
                    }
                    _connect(x);
                  },
                  onConnectOther: (x) {
                    close();
                    unawaited(_join.otherClient(x));
                  },
                  canConnectOther: () => _join.choices.length >= 2,
                  compatibleClientActions: (x) => <(String, String, VoidCallback)>[
                    for (final (entry, label) in _join.compatibleClients(x))
                      (
                        label,
                        _entryIcon(entry),
                        () {
                          close();
                          unawaited(_join.connectWithEntry(x, entry));
                        },
                      ),
                  ],
                  onClose: close,
                ),
              ),
            );
            if (kIsWeb) {
              return ListenableBuilder(
                listenable: _ui,
                builder: (context, _) => ScrimPanel(
                  width: _ui.infoSize.width + (_ui.infoCvars ? UiSettings.infoCvarsWidth : 0),
                  height: _ui.infoSize.height,
                  onScrim: close,
                  child: panel,
                ),
              );
            }
            if (NativeWindow.canOpenFurther) {
              return ListenableBuilder(
                listenable: _ui,
                builder: (context, _) => FloatingPanel(
                  width: _ui.infoSize.width + (_ui.infoCvars ? UiSettings.infoCvarsWidth : 0),
                  height: _ui.infoSize.height,
                  shift: shift,
                  child: panel,
                ),
              );
            }
            return Stack(
              children: <Widget>[
                Positioned.fill(child: ModalScrim(onTap: close)),
                Center(child: panel),
              ],
            );
          },
        ),
      ),
    );
    overlay.insert(e);
    _infoHere[key] = e;
    _closeInfoHere[key] = close;
  }
}
