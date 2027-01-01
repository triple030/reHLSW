part of 'servers_window.dart';

/// Context menus, clipboard helpers, and row/game actions for [ServersWindow].
extension _ServersWindowMenus on _ServersWindowState {
  String _entryIcon(JoinEntry entry) {
    final lib = widget.library?.lib;
    final g = _m.catalog.byKey(entry.gameKey)?.name ?? '';
    if (lib != null && entry.id.isNotEmpty) {
      final le = lib.byId(entry.id);
      if (le != null) {
        final own = userIconName(le.iconFile);
        if (own.isNotEmpty) {
          return own;
        }
        return _m.iconOf(g, iconModOf(lib, le), entry.id);
      }
    }
    final mod = modOfLaunch(entry.launchOptions);
    return _m.iconOf(g, mod, entry.id);
  }

  List<(String, String, VoidCallback)> _compatibleActions(ListRow r) => <(String, String, VoidCallback)>[
    for (final (entry, label) in _join.compatibleClients(r))
      (
        label,
        _entryIcon(entry),
        () {
          unawaited(_join.connectWithEntry(r, entry));
          unawaited(NativeWindow.instance.activate());
        },
      ),
  ];

  /// Connect menu (05 L0, design window-extra-connect-menu).
  void _connectMenu(Offset at, {bool iconModes = true}) {
    if (!hostHasGames) {
      // no clients to choose from: the icon modes are all there is
      if (iconModes) {
        showMenuAt(context, at, _iconModes(), minWidth: 140);
      }
      return;
    }
    final r = _m.selected;
    final compat = r == null ? const <(JoinEntry, String)>[] : _join.compatibleClients(r);
    showMenuAt(context, at, <MenuEntry>[
      if (r != null && compat.length >= 2)
        MenuEntry(
          'Join with',
          key: const ValueKey<String>('menu:join-with'),
          submenu: <MenuEntry>[
            for (final (entry, label) in compat)
              MenuEntry(label, raw: true, icon: GameIcon(_entryIcon(entry)), onTap: () => unawaited(_join.connectWithEntry(r, entry))),
            const MenuEntry.separator(),
            MenuEntry(
              'Connect using other client...',
              key: const ValueKey<String>('menu:other-client'),
              enabled: _join.choices.length >= 2,
              onTap: () => unawaited(_join.otherClient(r)),
            ),
          ],
        )
      else
        MenuEntry(
          'Connect using other client...',
          key: const ValueKey<String>('menu:other-client'),
          checked: false,
          enabled: r != null && _join.choices.length >= 2,
          onTap: r == null ? null : () => unawaited(_join.otherClient(r)),
        ),
      MenuEntry('Auto-retry', key: const ValueKey<String>('menu:auto-retry'), checked: _join.autoRetry, onTap: () => _setAutoRetry(!_join.autoRetry)),
      // the classic looks have no toolbar icon modes
      if (iconModes) ...<MenuEntry>[const MenuEntry.separator(), ..._iconModes()],
    ], minWidth: 210);
  }

  List<MenuEntry> _iconModes() => <MenuEntry>[
    MenuEntry('Icons only', key: const ValueKey<String>('menu:icons'), checked: _ui.toolbarIcons, onTap: () => _ui.setToolbarIcons(true)),
    MenuEntry('Icons + text', key: const ValueKey<String>('menu:icons-text'), checked: !_ui.toolbarIcons, onTap: () => _ui.setToolbarIcons(false)),
  ];

  void _toolbarMenu(Offset at) => showMenuAt(
    context,
    at,
    <MenuEntry>[
      ..._iconModes(),
      if (!_ui.oneWindow) ...<MenuEntry>[
        const MenuEntry.separator(),
        if (hostHasTraceroute) MenuEntry('Traceroute...', key: const ValueKey<String>('toolbar-menu:traceroute'), shortcut: 'Ctrl+T', onTap: _openTraceroute),
        MenuEntry('Export list...', key: const ValueKey<String>('toolbar-menu:export'), enabled: _m.view.isNotEmpty, onTap: _openExportDialog),
        if (hostHasDesktop) MenuEntry('Minimize (no traffic)', key: const ValueKey<String>('toolbar-menu:minimize-no-traffic'), shortcut: 'Ctrl+M', onTap: _minimizeNoTraffic),
      ],
    ],
    minWidth: _ui.oneWindow ? 140 : 190,
  );

  /// The rows an action of [r] applies to (L31): the selection when [r] is in it, else [r] alone.
  List<ListRow> _rowsOf(ListRow r) {
    final s = _m.selection;
    return s.length > 1 && s.any((x) => x.key == r.key) ? s : <ListRow>[r];
  }

  void _copy(ListRow r) {
    final l = _rowsOf(r);
    final text = [for (final x in l) x.address].join(String.fromCharCodes(const [13, 10]));
    unawaited(_copyNoted(text, l.length == 1 ? 'Copied ${r.address}' : 'Copied ${l.length} addresses'));
  }

  void _copyRows(ListRow r) {
    final l = _rowsOf(r);
    final tsv = formatServerRowsTsv(l, _m, _list.currentColumns());
    unawaited(_copyNoted(tsv, l.length == 1 ? 'Copied row' : 'Copied ${l.length} rows'));
  }

  /// Copies [text]; [note] tells of it once it is on the clipboard.
  Future<void> _copyNoted(String text, String note) async {
    if (await copyText(text) && mounted) {
      _m.note = note;
      _m.noteOnly();
    }
  }

  /// 05 L17f: every tab but History, into the list Add a server fills there; the tab stays.
  Future<void> _paste() async {
    if (_m.tab == ServersTab.history) {
      return;
    }
    final list = _m.addList;
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) {
      return;
    }
    if (_m.lists.current != list && _m.lists.names.contains(list)) {
      _m.useList(list);
    }
    _m.paste(d?.text ?? '');
  }

  void Function(ListRow r)? _deleteOf(ServersTab tab) => switch (tab) {
    ServersTab.lists => (r) => _m.removeFromList(_rowsOf(r)),
    ServersTab.history => (r) => _m.removeFromHistory(_rowsOf(r)),
    _ => null,
  };

  VoidCallback? _undoOf(ServersTab tab) => switch (tab) {
    ServersTab.lists => () => _m.undoRemove(),
    ServersTab.history => () => _m.undoHistoryRemove(),
    _ => null,
  };

  Future<void> _launchInstalledEntry(LibraryEntry e) async {
    final lib = widget.library;
    if (lib == null || !mounted) {
      return;
    }
    final flows = _flows;
    if (flows != null) {
      final missing = flows.checkMissingExecutable(e);
      if (missing != null) {
        await flows.showMissingExe(context, e, info: missing);
        return;
      }
      if (!mounted || !await flows.beforeLaunch(context, e)) {
        return;
      }
    }
    final err = await launchEntry(lib, widget.launcher, e);
    if (err != null && err.isNotEmpty) {
      if (flows != null && GamesFlows.isMissingExeError(err) && mounted) {
        await flows.showMissingExe(context, e);
      } else {
        _m.note = err;
        _m.touched();
      }
    }
  }

  /// Launch of the game menu (05 L28, 07 J10g): the game [g] without a server. The only install, else the version of
  /// Choose version... (`join.pick.<game>`), else the version question of the join (J14). The missing runtimes are
  /// asked first (08 G42, GD13); the start is the one planned start (07 J10b).
  Future<void> _launchGame(String g) async {
    final lib = widget.library;
    final d = _m.catalog.byName(ServersModel.realOf(g).$1);
    if (lib == null || d == null) {
      return;
    }
    final mine = gameMenuRows(lib, d.key);
    if (mine.isEmpty) {
      return;
    }
    final versions = lib.executableVersionsFor(d.key);
    var row = actRowOf(mine, versions, _m.settings.get('join.pick.${d.name}'));
    final chosen = versions.length < 2 || versions.any((v) => v.id == _m.settings.get('join.pick.${d.name}'));
    if (!chosen) {
      final pick = await _join.ui.choose(g, versions);
      row = pick == null ? null : mine.where((r) => r.id == pick.$1.id).firstOrNull;
    }
    // a Doom client installed for another Doom game starts the data of this one (07 J13c)
    final e = row?.entry == null ? null : launchRowFor(row!, d.key, folderFiles(row.entry!.exePath)).entry;
    if (e == null || !mounted) {
      return;
    }
    await _launchInstalledEntry(e);
  }

  /// Game menu (05 L28, design window-extra-game-menu-sidebar): right click on a game of the sidebar or the game popup.
  /// Entries without a handler are disabled.
  void _gameMenu(String g, Offset at, {bool sidebar = false, bool pin = true}) =>
      showMenuAt(context, at, _gameEntries(g, sidebar: sidebar, pin: pin), minWidth: 190);

  /// The entries of the game menu of [g] (05 L28). [servers] false: the game part alone, for the Games menu of
  /// reHLSW Retro (13 S100k: the server entries are in its Server list menu); an empty [g] disables them.
  List<MenuEntry> _gameEntries(String g, {bool sidebar = false, bool pin = true, bool servers = true}) {
    final lib = widget.library;
    final d = _m.catalog.byName(ServersModel.realOf(g).$1);
    final mine = lib == null || d == null ? const <GameRow>[] : gameMenuRows(lib, d.key);
    final base = lib == null ? null : gamesActions(lib, widget.launcher, system: widget.system, findServers: (_) {});
    final flows = _flows;
    final updateRow = mine.where((r) => r.update != null).firstOrNull;
    final installable = lib != null && d != null && lib.clientsOf(d.key).any((m) => m.steamApp == 0);
    final update = mine.map((r) => r.update).whereType<String>().firstOrNull;
    void note(String s) {
      if (s.isNotEmpty) {
        _m.note = s;
        _m.touched();
      }
    }

    final versions = lib == null || d == null ? const <JoinEntry>[] : lib.executableVersionsFor(d.key);
    // 07 J10g: the one entry the menu acts on: what Launch starts without asking, else the first
    final act = d == null ? null : actRowOf(mine, versions, _m.settings.get('join.pick.${d.name}'));
    // a Doom client installed for another Doom game starts the data of this one (07 J13c)
    final actEntry = act?.entry == null || d == null ? act?.entry : launchRowFor(act!, d.key, folderFiles(act.entry!.exePath)).entry;
    final plan = lib == null || actEntry == null ? null : launchPlanOf(lib, actEntry);
    final config = lib == null || act?.entry == null ? '' : configProgramOf(lib, act!.entry!);

    // Choose version...: the Choose a version dialog; the pick is the one joins and Launch start (join.pick.<game>)
    Future<void> chooseVersion() async {
      final ui = _join.ui;
      final pick = ui is AppJoinUi ? await ui.choose(g, versions, pickOnly: true) : await ui.choose(g, versions);
      final keep = pick == null ? null : rememberChoice(d!.name, pick.$1, versions, true);
      if (keep != null) {
        _m.settings.set(keep.key, keep.value);
        _m.settingsChanged();
      }
    }

    final pinned = _m.isPinned(g);
    void choose() {
      if (_m.tab != ServersTab.internet) {
        _m.setTab(ServersTab.internet);
      }
      if (_m.game != g) {
        _m.chooseGame(g);
      }
    }

    MenuEntry entry(String label, VoidCallback? onTap) => MenuEntry(label, key: ValueKey<String>('game-menu:$label'), enabled: onTap != null, onTap: onTap);
    void install({LibraryEntry? existing}) => unawaited(() async {
      final installedFlows = flows!;
      final installedLib = lib!;
      final launcher = widget.launcher;
      final gameKey = d!.key;
      await runInDialogWindow(
        context,
        title: 'Install',
        size: const Size(440, 556),
        modal: false,
        windowKey: existing == null ? 'install:$gameKey' : 'install:$gameKey:${existing.id}',
        run: (host) async {
          await installedFlows.install(
            host,
            gameKey,
            existing: existing,
            onLaunch: (g) async {
              final missing = installedFlows.checkMissingExecutable(g);
              if (missing != null) {
                if (host.mounted) {
                  await installedFlows.showMissingExe(host, g, info: missing);
                } else if (mounted) {
                  await installedFlows.showMissingExe(context, g, info: missing);
                }
                return;
              }
              if (!await installedFlows.beforeLaunch(host, g)) {
                return;
              }
              final err = await launchEntry(installedLib, launcher, g);
              if (err != null && err.isNotEmpty) {
                if (GamesFlows.isMissingExeError(err)) {
                  if (host.mounted) {
                    await installedFlows.showMissingExe(host, g);
                  } else if (mounted) {
                    await installedFlows.showMissingExe(context, g);
                  }
                } else if (mounted) {
                  _m.note = err;
                  _m.touched();
                } else if (host.mounted) {
                  await installedFlows.showLaunchError(host, g, err);
                }
              }
            },
          );
        },
      );
    }());
    // 05 L28c, 08 G0f: the game entries are actions of the core's table, each with its one handler, under the names of
    // this menu (gameMenuName). Launch and the shortcut are lit for a game with an entry: one that cannot start says why
    // at the click (07 J10a)
    VoidCallback? actOf(String label) => switch (label) {
      GameAct.launch => act?.entry == null ? null : () => unawaited(_launchGame(g)),
      GameAct.configure => base?.configure == null
          ? null
          : () async {
              if (flows != null && config.toLowerCase().endsWith('.exe') && !await flows.ensureLinuxRunner(context)) {
                return;
              }
              note(await base!.configure!(config) ?? '');
            },
      GameAct.chooseVersion => versions.length < 2 ? null : () => unawaited(chooseVersion()),
      GameAct.options =>
        lib == null || act?.entry == null
            ? null
            : () => openGameOptions(
                context,
                lib,
                act!.entry!,
                iconOf: (k, [mod = '', entry = '']) => gameIconOf(_m.catalog, _m.iconOf, k, mod, entry),
                pickFile: base?.pickExe,
                pickImage: pickImageFile,
                settings: _m.settings.ini,
                onSettingsChanged: _m.settingsChanged,
                onSaved: () {
                  if (mounted) {
                    _setState(() {});
                  }
                },
              ),
      GameAct.folder => actEntry == null || gameFolder(actEntry).isEmpty ? null : () async => note(await openGameFolder(actEntry, gameActionSys)),
      // the shortcut starts what Launch starts (07 J10h)
      GameAct.shortcut => plan == null ? null : () => note(addDesktopShortcut(plan, act!.title, gameActionSys)),
      GameAct.install => flows == null || d == null || !installable ? null : install,
      GameAct.masters => () {
        choose();
        showSources(context, _m);
      },
      _ when label.startsWith('Update to ') => flows == null || d == null || updateRow == null ? null : () => install(existing: updateRow.entry),
      _ => null,
    };
    return <MenuEntry>[
      if (servers) ...<MenuEntry>[
        entry('Refresh servers', () {
          choose();
          unawaited(_m.refreshAll());
        }),
        entry('Add a server...', () {
          choose();
          showAddServer(context, _m);
        }),
        const MenuEntry.separator(),
      ],
      // the Games menu of reHLSW Retro has its server entries in the Server list menu (13 S100k)
      for (final a in hostHasGames ? gameMenuActs(config: config.isNotEmpty, update: update, masters: servers) : <String>[if (servers) GameAct.masters])
        if (a.isEmpty) const MenuEntry.separator() else entry(gameMenuName(a), actOf(a)),
      if (pin || sidebar) const MenuEntry.separator(),
      // Pin lives in the reHLSW sidebar: the classic looks have none
      if (pin) entry(pinned ? 'Unpin' : 'Pin', () => _m.togglePin(g)),
      if (sidebar) entry('Remove from list', () => _m.removeFromSidebar(g)),
    ];
  }

  // L19b: History: Export history..., Undo remove; else Add a server..., Add servers from clipboard (L17f), Undo remove.
  void _emptyMenu(Offset at) {
    const undo = ValueKey<String>('empty-menu:undo');
    if (_m.tab == ServersTab.history) {
      final steamHist = widget.files?.steamHistory() ?? const <String>[];
      showMenuAt(context, at, <MenuEntry>[
        MenuEntry(
          'Import Steam history',
          enabled: steamHist.isNotEmpty,
          onTap: () => showNote(
            context,
            'Import Steam history',
            [for (final f in steamHist) _m.importSteamHistoryToHistory(widget.files!.read(f))].join('\n'),
          ),
        ),
        MenuEntry('Export history...', enabled: _m.history.all.isNotEmpty, onTap: () => showExportHistory(context, _m, widget.files)),
        MenuEntry('Undo remove', key: undo, enabled: _m.canUndoHistoryRemove, onTap: _m.undoHistoryRemove),
        if (hostHasDesktop) ...<MenuEntry>[
          const MenuEntry.separator(),
          MenuEntry('Traceroute...', key: const ValueKey<String>('empty-menu:traceroute'), shortcut: 'Ctrl+T', onTap: _openTraceroute),
          MenuEntry('Minimize (no traffic)', key: const ValueKey<String>('empty-menu:minimize-no-traffic'), shortcut: 'Ctrl+M', onTap: _minimizeNoTraffic),
        ],
      ], minWidth: 190);
      return;
    }
    showMenuAt(context, at, <MenuEntry>[
      MenuEntry('Add a server...', onTap: () => showAddServer(context, _m)),
      MenuEntry('Add servers from clipboard', key: const ValueKey<String>('empty-menu:paste'), onTap: () => unawaited(_paste())),
      MenuEntry('Export list...', key: const ValueKey<String>('empty-menu:export'), enabled: _m.view.isNotEmpty, onTap: _openExportDialog),
      MenuEntry('Undo remove', key: undo, enabled: _m.canUndoRemove, onTap: _m.undoRemove),
      if (hostHasDesktop) ...<MenuEntry>[
        const MenuEntry.separator(),
        MenuEntry('Traceroute...', key: const ValueKey<String>('empty-menu:traceroute'), shortcut: 'Ctrl+T', onTap: _openTraceroute),
        MenuEntry('Minimize (no traffic)', key: const ValueKey<String>('empty-menu:minimize-no-traffic'), shortcut: 'Ctrl+M', onTap: _minimizeNoTraffic),
      ],
    ], minWidth: 190);
  }

  /// Row menu (design window-extra-row-menu, lists-row-menu).
  void _rowMenu(ListRow r, Offset at, {int? openSub}) {
    final lists = _m.tab == ServersTab.lists;
    final rows = _rowsOf(r);
    final many = rows.length > 1;
    // 05 L36a: the Game Options of the row's game when the library has it
    final lib = widget.library;
    final options = lib == null ? null : actEntryOf(lib, _m.catalog.byName(r.rec.game)?.key, _m.settings.get);
    final compat = _join.compatibleClients(r);
    // a WARDOGS row has a join code in the place of an address
    final codes = rows.every(_m.isWardogsRow);
    bool canRefreshRow(ListRow x) {
      if (!hostHasDesktop) {
        return false;
      }
      if (_m.isWardogsRow(x)) {
        return true;
      }
      if (x.rec.invite.isNotEmpty || x.rec.host.isEmpty || x.rec.port <= 0) {
        return false;
      }
      final d = _m.catalog.byName(x.rec.game);
      return d != null && d.family.isNotEmpty && _m.net.canAsk(d);
    }

    final canRefresh = rows.any(canRefreshRow);
    showMenuAt(
      context,
      at,
      <MenuEntry>[
        MenuEntry('Connect', onTap: () => _connect(r)),
        if (compat.length >= 2)
          MenuEntry(
            'Join with',
            key: const ValueKey<String>('row-menu:join-with'),
            submenu: <MenuEntry>[
              for (final (entry, label) in compat)
                MenuEntry(label, raw: true, icon: GameIcon(_entryIcon(entry)), onTap: () => unawaited(_join.connectWithEntry(r, entry))),
              const MenuEntry.separator(),
              MenuEntry(
                'Connect using other client...',
                key: const ValueKey<String>('row-menu:other-client'),
                enabled: _join.choices.length >= 2,
                onTap: () => unawaited(_join.otherClient(r)),
              ),
            ],
          )
        else if (hostHasGames)
          MenuEntry('Connect using other client...', key: const ValueKey<String>('row-menu:other-client'), enabled: _join.choices.length >= 2, onTap: () => unawaited(_join.otherClient(r))),
        const MenuEntry.separator(),
        if (hostHasDesktop)
          MenuEntry(
            many ? 'Refresh ${rows.length} servers' : 'Refresh',
            key: const ValueKey<String>('row-menu:refresh'),
            enabled: canRefresh,
            onTap: many ? () => unawaited(_m.refreshRows(rows)) : () => unawaited(_m.refreshRow(r, force: true)),
          ),
        MenuEntry('Server info...', onTap: () => unawaited(_openInfo(r))),
        if (hostHasTraceroute) MenuEntry('Traceroute...', key: const ValueKey<String>('row-menu:traceroute'), shortcut: 'Ctrl+T', enabled: r.rec.host.isNotEmpty, onTap: () => _openTraceroute(r)),
        if (hostHasGames) MenuEntry(
          'Game options...',
          enabled: options != null,
          onTap: () => openGameOptions(
            context,
            widget.library!,
            options!,
            iconOf: (k, [mod = '', entry = '']) => gameIconOf(_m.catalog, _m.iconOf, k, mod, entry),
            pickFile: widget.system?.pickExe,
            pickImage: pickImageFile,
            settings: _m.settings.ini,
            onSettingsChanged: _m.settingsChanged,
          ),
        ),
        if (lists)
          MenuEntry(many ? 'Remove ${rows.length} from list' : 'Remove from list', onTap: () => _m.removeFromList(rows))
        else
          MenuEntry(
            'Add to list',
            submenu: <MenuEntry>[
              for (final l in _m.lists.names) MenuEntry(l, raw: true, onTap: () => _addedTo(l, rows)),
              const MenuEntry.separator(),
              MenuEntry(
                'New list...',
                onTap: () {
                  final n = _m.newList();
                  if (n != null) {
                    _addedTo(n, rows);
                  }
                },
              ),
            ],
          ),
        const MenuEntry.separator(),
        if (codes)
          MenuEntry(many ? 'Copy ${rows.length} join codes' : 'Copy join code', key: const ValueKey<String>('row-menu:copy-code'), onTap: () => _copy(r))
        else
          MenuEntry(many ? 'Copy ${rows.length} IP addresses to clipboard' : 'Copy IP address', onTap: () => _copy(r)),
        MenuEntry(many ? 'Copy ${rows.length} rows' : 'Copy row', key: const ValueKey<String>('row-menu:copy-rows'), onTap: () => _copyRows(r)),
        MenuEntry('Copy server link', key: const ValueKey<String>('row-menu:copy-link'), onTap: () => _copyLink(r)),
        MenuEntry('Export list...', key: const ValueKey<String>('row-menu:export'), onTap: () => _openExportDialog(many ? rows : null)),
        // 05 L36: hidden for good on Internet, Lan and History
        if (!lists) MenuEntry(many ? 'Ignore ${rows.length} servers' : 'Ignore server', key: const ValueKey<String>('row-menu:ignore'), onTap: () => _m.ignore(rows)),
        // 05 L22a: out of the history
        if (_m.tab == ServersTab.history)
          MenuEntry(many ? 'Remove ${rows.length} servers' : 'Remove server', key: const ValueKey<String>('row-menu:remove-history'), onTap: () => _m.removeFromHistory(rows)),
        if (_join.hasPassword(r)) MenuEntry('Forget saved password', onTap: () => _join.forgetPassword(r)),
      ],
      minWidth: 200,
      openSub: openSub,
    );
  }

  /// 05 L32b: one link per chosen row, one per line; the footer says so. A WARDOGS server is joined by its web link.
  void _copyLink(ListRow r) {
    final l = _rowsOf(r);
    final links = <String>[
      for (final x in l)
        _m.isWardogsRow(x)
            ? x.rec.invite
            : DeepLink('join', x.rec.host, x.rec.port, _m.catalog.byName(x.rec.game)?.key ?? '').canonical,
    ];
    final text = links.join(String.fromCharCodes(const [13, 10]));
    unawaited(_copyNoted(text, l.length == 1 ? 'Server link copied' : '${l.length} server links copied'));
  }

  /// 05 L32b: Add to list of the row menu says what it did.
  void _addedTo(String list, List<ListRow> rows) {
    final n = _m.addToList(list, rows);
    _m.note = n == 0 ? 'Already in $list' : (n == 1 ? 'Added to $list' : '$n servers added to $list');
    _m.touched();
  }
}
