part of 'servers_window.dart';

/// QA, screenshot, and view-stress startup harness hooks for [ServersWindow].
extension _ServersWindowQa on _ServersWindowState {
  /// The render box of the widget with [key] (check runs).
  RenderBox? find(Key key) {
    RenderBox? out;
    void visit(Element e) {
      if (out != null) {
        return;
      }
      if (e.widget.key == key && e.renderObject is RenderBox) {
        out = e.renderObject! as RenderBox;
        return;
      }
      e.visitChildren(visit);
    }

    context.visitChildElements(visit);
    return out;
  }

  /// The state of the widget with [key] (check runs).
  T? stateOf<T extends State>(Key key) {
    T? out;
    void visit(Element e) {
      if (out != null) {
        return;
      }
      if (e.widget.key == key && e is StatefulElement && e.state is T) {
        out = e.state as T;
        return;
      }
      e.visitChildren(visit);
    }

    context.visitChildElements(visit);
    return out;
  }

  /// Check runs (`--show=view-stress`, offscreen only): further windows opened and closed 100 times, the same server
  /// twice, a double close and late calls on a closed window, Games between them; at the end the main window closes while
  /// a Server info window is open. Progress lines go to REHLSW_STRESS_LOG.
  Future<void> _viewStress(List<ListRow> v) async {
    final logPath = readEnv('REHLSW_STRESS_LOG');
    void log(String s) {
      if (logPath != null) {
        appendLogLine(logPath, s);
      }
    }

    final w = NativeWindow.instance;
    // the first window stays open this long (ms, REHLSW_STRESS_FIRST): a window that is only opened
    final stressFirst = int.tryParse(readEnv('REHLSW_STRESS_FIRST') ?? '') ?? 0;
    Future<void> pause(int ms) => Future<void>.delayed(Duration(milliseconds: ms));
    for (var i = 0; i < 100 && mounted; i++) {
      final r = v[i % math.min(v.length, 3)];
      final kind = WindowViews.instance.infoKind(r);
      log('open $i');
      final id = await w.openWindow(kind, _ui.infoSize, centre: true, title: 'Server info');
      log('opened $i view $id');
      await pause(stressFirst);
      // the same server again: its window comes to the front
      final again = await w.openWindow(kind, _ui.infoSize, centre: true, title: 'Server info');
      log('again $i view $again');
      final games = i % 4 == 0 ? await w.openWindow('games', const Size(290, 640)) : null;
      log('games $i view $games');
      await pause(80 + (i % 5) * 40);
      if (id != null) {
        final view = NativeWindow.view(id);
        log('close $i');
        unawaited(view.close());
        if (stressFirst > 0 && i == 0) {
          // the first window: one plain close, then a long pause (a crash once came here)
          await pause(stressFirst);
          log('closed $i');
        }
        unawaited(view.close());
        await pause(i % 3 * 20);
        // late calls on a window that is gone
        unawaited(view.setFrame(EdgeInsets.zero, 6, min: const Size(600, 300)));
        unawaited(view.activate());
      }
      if (games != null) {
        unawaited(NativeWindow.view(games).close());
      }
      await pause(30);
      log('cycle $i view $id again $again games $games');
    }
    log('cycles done');
    if (v.isNotEmpty) {
      await w.openWindow(WindowViews.instance.infoKind(v.first), _ui.infoSize, centre: true, title: 'Server info');
      await pause(300);
      log('closing the main window with a view open');
      unawaited(w.close());
    }
  }

  /// Check runs (`--show=view-stress-all`, offscreen only, tools/perf/leak.ps1): Settings, Games and a
  /// Server info window opened and closed in turn (REHLSW_STRESS_CYCLES rounds, 60 by default); after each round the
  /// resident memory goes to REHLSW_STRESS_LOG, so a window that stays in memory shows as a rising line.
  Future<void> _viewStressAll(List<ListRow> v) async {
    final logPath = readEnv('REHLSW_STRESS_LOG');
    void log(String s) {
      if (logPath != null) {
        appendLogLine(logPath, s);
      }
    }

    final rounds = (int.tryParse(readEnv('REHLSW_STRESS_CYCLES') ?? '') ?? 60).clamp(1, 1000);
    final w = NativeWindow.instance;
    Future<void> pause(int ms) => Future<void>.delayed(Duration(milliseconds: ms));
    final kinds = <(String, Size, String)>[
      ('settings', SettingsWindow.defaultSize, 'Settings'),
      ('games', const Size(290, 640), 'Games'),
      if (v.isNotEmpty) (WindowViews.instance.infoKind(v.first), _ui.infoSize, 'Server info'),
    ];
    for (var i = 0; i < rounds && mounted; i++) {
      for (final (kind, size, title) in kinds) {
        final id = await w.openWindow(kind, size, centre: true, title: title);
        await pause(250);
        if (id != null) {
          await NativeWindow.view(id).close();
        }
        await pause(100);
      }
      log('cycle $i rss ${residentBytes()}');
    }
    log('cycles done');
  }

  /// The UX sweep (`--ux-repeat=N`): the state of `--show=` again and again, every further window closed in between.
  /// A state without a further window opens once.
  Future<void> _showAgain() async {
    Future<void> pause(int ms) => Future<void>.delayed(Duration(milliseconds: ms));
    await pause(3000);
    for (var i = 1; i < UxSweep.repeat && mounted; i++) {
      // the window shows, then the frame timings of its opening arrive (WindowTiming.settle)
      await pause(1900);
      final d = WidgetsBinding.instance.platformDispatcher;
      final further = <int>[
        for (final v in d.views)
          if (v.viewId != d.implicitView?.viewId) v.viewId,
      ];
      if (further.isEmpty || !mounted) {
        return;
      }
      for (final id in further) {
        await NativeWindow.view(id).close();
      }
      await pause(500);
      if (mounted) {
        UxSweep.line(<Object>['again', i]);
        _showAtStart();
      }
    }
  }

  /// Check run `--show=start-check --start-log=FILE` (tools/app/start_check.ps1, 07 J10b, J1h): Launch of the game
  /// as its menu does, a join of the chosen (else the first) row as Connect does, then Game Options of the entry both
  /// started; the example that window draws goes into the log beside the starts.
  Future<void> _startCheck(List<ListRow> v) async {
    final l = widget.launcher;
    final lib = widget.library;
    if (l is! CheckLauncher || lib == null) {
      return;
    }
    await _launchGame(_m.game);
    if (v.isNotEmpty) {
      final out = await _join.connect(_m.selected ?? v.first);
      CheckLauncher.write(l.logFile, <String, Object?>{'kind': 'join', 'outcome': out.kind, 'detail': out.detail});
    }
    final e = actEntryOf(lib, _m.catalog.byName(ServersModel.realOf(_m.game).$1)?.key, _m.settings.get);
    if (e == null || !mounted) {
      return;
    }
    final asked = Lang.debugAsked = <String>[];
    showGameOptions(
      context,
      lib,
      e,
      iconOf: (k, [mod = '', entry = '']) => gameIconOf(_m.catalog, _m.iconOf, k, mod, entry),
      settings: _m.settings.ini,
      onSettingsChanged: _m.settingsChanged,
    );
    await Future<void>.delayed(const Duration(seconds: 2));
    Lang.debugAsked = null;
    CheckLauncher.write(l.logFile, <String, Object?>{
      'kind': 'options',
      'entry': e.title,
      'launchOptions': e.launchOptions,
      'shown': asked.where((s) => s.startsWith('Example: ')).toSet().toList(),
    });
  }

  /// Check runs: opens the asked state once the rows are there.
  void _showAtStart() {
    if (!mounted) {
      return;
    }
    final v = _m.view;
    if (widget.show == 'row-menu' && v.length > 6) {
      final box = _listKey.currentContext?.findRenderObject() as RenderBox?;
      if (box == null) {
        return;
      }
      final m = RehlswTheme.metricsOf(context);
      final i = (_list.firstRow + 4).clamp(0, v.length - 1);
      _m.select(v[i]);
      _rowMenu(v[i], box.localToGlobal(Offset(m.px(300), m.rowHeader + (i - _list.firstRow + 2) * m.rowList)), openSub: 5);
    } else if (widget.show == 'list-streaming') {
      // design list-streaming: two silent rows, the numbers of the design (DemoNet streams the rows)
      final g = _m.internetList;
      if (g != null) {
        for (final r in g.rows) {
          if (r.rec.name == 'Clan Base CTF' || r.rec.name == 'North Duel League') {
            r.silent(at: _m.now(), mono: _m.mono());
          }
        }
        g
          ..listed = 1800
          ..answered = 420;
        _m.select(null);
        _m.rowsTouched();
      }
    } else if (widget.show == 'band-long-name' && v.isNotEmpty) {
      _m.select(v.first);
      _setInfo(true);
    } else if (widget.show == 'band-wide') {
      // design details-band: the info column dragged to 420, a Players row selected while the panel has no focus
      _ui.setBandColumn('info', 420);
      WidgetsBinding.instance.addPostFrameCallback((_) => stateOf<BandTableState>(const ValueKey<String>('table:players'))?.selectRows(const {1}));
    } else if (widget.show == 'band-row-menu') {
      final s = stateOf<BandTableState>(const ValueKey<String>('table:cvars'));
      final b = find(const ValueKey<String>('table:cvars'));
      if (s != null && b != null) {
        s
          ..selectRows(const {2, 3}, focus: true)
          ..openRowMenu(b.localToGlobal(const Offset(60, 79)));
      }
    } else if (widget.show == 'band-info-menu') {
      final s = stateOf<InfoTextState>(const ValueKey<String>('details:info'));
      final b = find(const ValueKey<String>('details:info'));
      if (s != null && b != null) {
        s.openMenu(b.localToGlobal(const Offset(200, 210)));
      }
    } else if (widget.show.startsWith('game-options') && widget.library != null) {
      // design extras game-options (Quake 3 Arena), -mod (Counter-Strike), -base (Half-Life with mods)
      final lib = widget.library!;
      final e = switch (widget.show) {
        'game-options-mod' => lib.lib.entries.where((x) => lib.lib.modOf(x) == 'cstrike').firstOrNull,
        'game-options-base' =>
          lib.lib.entries.where((x) => x.gameKey == 'halflife_won' && lib.lib.modOf(x).isEmpty && x.exePath.endsWith('hl.exe')).firstOrNull,
        _ => lib.lib.entries.where((x) => x.gameKey == 'quake3').firstOrNull,
      };
      if (e != null) {
        showGameOptions(
          context,
          lib,
          e,
          iconOf: (k, [mod = '', entry = '']) => gameIconOf(_m.catalog, _m.iconOf, k, mod, entry),
          settings: _m.settings.ini,
          onSettingsChanged: _m.settingsChanged,
        );
      }
    } else if (widget.show.startsWith('dialog-') && widget.library != null && _flows != null) {
      // design extras window-extra-dialog-* (08 GD1 to GD13)
      showDialogShot(context, widget.show.substring(7), widget.library!, _flows);
    } else if (widget.show == 'game-popup' || widget.show == 'sidebar-picker-open') {
      // design extras sidebar-picker-open (filter "cou" typed) and the picker open
      _pickerKey.currentState?.open(filter: widget.show == 'sidebar-picker-open' ? 'cou' : '');
    } else if (widget.show == 'view-stress') {
      unawaited(_viewStress(v));
    } else if (widget.show == 'view-stress-all') {
      unawaited(_viewStressAll(v));
    } else if (widget.show == 'sidebar-sections') {
      // design sidebar-sections: the menu at 40, 496 of the window, under the sections
      final me = context.findRenderObject() as RenderBox?;
      if (me != null) {
        stateOf<ServersSidebarState>(const ValueKey<String>('servers-sidebar'))?.openSectionsMenu(me.localToGlobal(const Offset(40, 496)));
      }
    } else if (widget.show == 'list-end' && v.isNotEmpty) {
      // the last row chosen as End does it: it stands above the Preview tab (05 L34b)
      _list.moveSelection(_list.rows.length);
    } else if (widget.show == 'retro-games-menu' || widget.show == 'retro-view-menu') {
      // reHLSW Retro: the Games menu (13 S100k) or the View menu (13 S100c) of the menu bar
      stateOf<RetroServersViewState>(const ValueKey<String>('retro-shell'))?.openMenu(widget.show == 'retro-view-menu' ? 'View' : 'Games');
    } else if (widget.show == 'toolbar-menu') {
      final b = find(ServersToolbar.connectKey);
      if (b != null) {
        _toolbarMenu(b.localToGlobal(const Offset(560, 16)));
      }
    } else if (widget.show == 'band-column-menu' || widget.show == 'band-players-menu') {
      final s = stateOf<BandTableState>(const ValueKey<String>('table:players'));
      final b = find(const ValueKey<String>('table:players'));
      if (s != null && b != null) {
        if (widget.show == 'band-column-menu') {
          s.openColumnMenu(b.localToGlobal(const Offset(80, 10)));
        } else {
          s
            ..selectRows(const {1}, focus: true)
            ..openRowMenu(b.localToGlobal(const Offset(60, 45)));
        }
      }
    } else if (widget.show == 'sidebar-menu') {
      // design extra sidebar-menu: the game menu of Enemy Territory in the sidebar Servers list
      // the catalog's name of the game (the row key), whatever the catalog calls it
      final g = _m.catalog.byKey('wolfenstein_et')?.name ?? 'Enemy Territory';
      final b = find(ValueKey<String>('game:$g'));
      if (b != null) {
        final m = RehlswTheme.metricsOf(context);
        _gameMenu(g, b.localToGlobal(Offset(m.px(116), m.px(14))), sidebar: true);
      }
    } else if (widget.show == 'games-window' || widget.show.startsWith('open-')) {
      // open-*: the Games window then opens one of its dialog windows (check starts)
      unawaited(_openGames());
    } else if (widget.show == 'settings' || widget.show.startsWith('settings-')) {
      unawaited(_openSettings());
    } else if ((widget.show == 'info-window' || widget.show == 'server-info-cvars') && v.isNotEmpty) {
      // design window-04 (the selected server) and extra server-info-cvars (DemoNet: the long named CS2 server, no cvars)
      final r = _m.selected ?? v.first;
      unawaited(_openInfo(r));
    } else if (widget.show == 'connect-menu') {
      final b = find(ServersToolbar.connectKey);
      if (b != null) {
        _connectMenu(b.localToGlobal(const Offset(12, 18)));
      } else {
        // reHLSW Retro (its Connect tool) and the Original looks (the Connect button): the menu without icon modes
        final t = find(const ValueKey<String>('win-tool:connect'));
        final me = context.findRenderObject() as RenderBox?;
        final at = t?.localToGlobal(const Offset(12, 18)) ?? me?.localToGlobal(const Offset(400, 300));
        if (at != null) {
          _connectMenu(at, iconModes: false);
        }
      }
    } else if (widget.show == 'column-menu') {
      final box = _listKey.currentContext?.findRenderObject() as RenderBox?;
      if (box != null) {
        // design: past the Players column, 13 below the list top
        showMenuAt(context, box.localToGlobal(const Offset(26 + 22 + 236 + 100 + 56 + 128 + 36, 13)), serverColumnMenu(_m.tab, _ui, joinCode: _m.isWardogsGame), minWidth: 190);
      }
    } else if (widget.show == 'panel-menu') {
      final b = find(const ValueKey<String>('table:players'));
      if (b != null) {
        showMenuAt(context, b.localToGlobal(const Offset(40, -12)), <MenuEntry>[
          MenuEntry('Players', checked: _ui.playersPanel, onTap: () => _ui.setPlayersPanel(!_ui.playersPanel)),
          MenuEntry('Cvars', checked: _ui.cvarsPanel, onTap: () => _ui.setCvarsPanel(!_ui.cvarsPanel)),
        ], minWidth: 150);
      }
    } else if (widget.show == 'password' && v.isNotEmpty) {
      final r = JoinController.rowOf(v.first);
      unawaited(_join.ui.password(JoinRow(host: r.host, port: r.port, game: r.game, title: r.title, locked: true), saveTicked: false));
    } else if (widget.show == 'tray-notice') {
      // check run: the notice of a close by the close button (13 S43a)
      unawaited(showTrayNotice(context));
    } else if (widget.show == 'start-check') {
      unawaited(_startCheck(v));
    } else if (widget.show == 'connect' && v.isNotEmpty) {
      // check run: Connect on the selected (else the first) row, the real join flow (07)
      _connect(_m.selected ?? v.first);
    } else if (widget.show == 'choose') {
      final d = _m.catalog.byName(_m.game) ?? _m.catalog.byKey('halflife_won');
      final all = widget.library?.joinEntries ?? widget.entries;
      final fit = [
        for (final e in all)
          if (e.gameKey == d?.key) e,
      ];
      unawaited(_join.ui.choose(d?.name ?? 'Half-Life', chooseRows(fit, all)));
    } else if (widget.show.startsWith('rcon') && v.isNotEmpty) {
      _showRcon(v);
    } else if (widget.show == 'server-lists') {
      _m.setTab(ServersTab.lists);
      unawaited(showServerLists(context, _m, widget.files));
    } else if (widget.show == 'sources') {
      showSources(context, _m);
    } else if (widget.show == 'add-server') {
      showAddServer(context, _m);
    } else if (widget.show == 'note') {
      // a note dialog of the lists (showNote), pictured in every skin
      showNote(context, 'Lists', 'The list file could not be read.');
    } else if (widget.show == 'options-window' && widget.library != null) {
      // Game Options as the Games window opens it: its own window (the UX sweep times it)
      PerfProbe.openOptions?.call('Quake 3 Arena');
    } else if (widget.show == 'ignored') {
      // check runs of additional dialog windows: made-up data, nothing sent or installed
      unawaited(showIgnoredServers(context, _m));
    } else if (widget.show == 'update-offer') {
      unawaited(showUpdateOffer(context, const plat.UpdateInfo('9.9.9', 'https://example.invalid/rehlsw-9.9.9-setup.exe', 48 << 20, ''), appVersion));
    } else if (widget.show == 'steam-key-hint') {
      unawaited(showSteamKeyHint(context, 10000));
    } else if (widget.show == 'whats-new') {
      unawaited(
        showWhatsNew(context, '9.9.9', const <plat.UpdateNote>[
          plat.UpdateNote('9.9.9', 'Faster server lists.\nGame Options opens at once.'),
          plat.UpdateNote('9.9.8', 'New free clients.'),
        ]),
      );
    } else if (widget.show == 'list-menu' && _m.tab == ServersTab.lists) {
      showListMenu(context, _m, _m.lists.current, const Offset(150, 158), widget.files);
    }
  }

  /// Check runs `--show=rcon[:TAB[:PORT]]`: the band on the row of PORT (else the first), connected with REHLSW_RCON_PW
  /// (fake servers only, tools/app/fake_rcon.py), status sent, Log and Stats start the live log.
  void _showRcon(List<ListRow> v) {
    final p = widget.show.split(':');
    final tab = p.length > 1 ? rconTabs.indexOf(p[1]) : 0;
    final host = p.length > 3 ? p[2] : null;
    final port = p.length > 3 ? int.tryParse(p[3]) : (p.length > 2 ? int.tryParse(p[2]) : null);
    final r = host != null && port != null
        ? v.firstWhere((x) => x.rec.host == host && x.rec.port == port, orElse: () => v.first)
        : v.firstWhere((x) => x.rec.port == port, orElse: () => v.first);
    _m.select(r);
    // check runs connect only to a server on this computer (tools/app/fake_rcon.py), unless --live-net is passed
    final pw = (r.rec.host == '127.0.0.1' || CheckRun.current.liveNet) ? plat.readEnvVar(readEnv, 'RCON_PW') ?? '' : '';
    _rcon
      ..follow(r)
      ..prefill(password: pw.isNotEmpty ? pw : _rcon.password, draft: tab == 0 && !CheckRun.current.liveNet ? 'kick Hex' : '', tab: tab < 0 ? 0 : tab);
    _setRcon(true);
    if (pw.isEmpty) {
      return;
    }
    unawaited(() async {
      await _rcon.connect();
      if (tab == 0) {
        await _rcon.send('status');
      } else if (tab == 1) {
        await _rcon.startLog();
      } else if (tab == 2) {
        await _rcon.loadPlayers();
      } else if (tab == 3) {
        await _rcon.loadMaps();
      } else if (tab == 4) {
        await _rcon.loadBans();
      } else if (tab >= 5) {
        await _rcon.startLog();
      }
    }());
  }
}
