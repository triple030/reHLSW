part of 'servers_window.dart';

/// The last widget made for a key: the same widget again while the key is the same (Flutter then skips its build).
class _Memo {
  Object? _key;
  Widget? _widget;

  Widget of(Object key, Widget Function() make) {
    if (_widget == null || key != _key) {
      _key = key;
      _widget = make();
    }
    return _widget!;
  }
}

/// Decouples ServersSidebar from high-frequency rowsTick notifications (progress ticks, details tracker ticks)
/// by only rebuilding when visible sidebar game/mod counts actually change.
class _SidebarHost extends StatefulWidget {
  const _SidebarHost({required this.model, required this.builder});

  final ServersModel model;
  final WidgetBuilder builder;

  @override
  State<_SidebarHost> createState() => _SidebarHostState();
}

class _SidebarHostState extends State<_SidebarHost> {
  String _sig = '';

  void _appendSubSig(StringBuffer sb, ServersModel m, String parent) {
    final open = m.isOpen(parent);
    final children = m.childrenOf(parent);
    sb
      ..write(open ? '+' : '-')
      ..write(children.length);
    if (!open) return;
    for (final child in children) {
      sb
        ..write(',')
        ..write(child)
        ..write('=')
        ..write(m.countOf(child) ?? '');
      _appendSubSig(sb, m, child);
    }
  }

  String _computeSig() {
    final m = widget.model;
    final sb = StringBuffer()
      ..write(m.tab.index)
      ..write('#')
      ..write(m.activeSidebarGame)
      ..write('#')
      ..write(m.splitEuRegions ? '1' : '0');
    if (m.tab == ServersTab.internet) {
      for (final g in m.sidebarGames) {
        sb
          ..write('|')
          ..write(g)
          ..write('=')
          ..write(m.countOf(g) ?? '');
        _appendSubSig(sb, m, g);
      }
    } else if (m.tab == ServersTab.lan) {
      sb
        ..write('|all=')
        ..write(m.lanCount);
      for (final g in m.lanGames) {
        sb
          ..write('|')
          ..write(g)
          ..write('=')
          ..write(m.countOf(g) ?? '');
      }
    } else {
      sb
        ..write('|all=')
        ..write(m.entryCount);
      for (final g in m.listGames) {
        sb
          ..write('|')
          ..write(g)
          ..write('=')
          ..write(m.countOf(g) ?? '');
      }
    }
    return sb.toString();
  }

  @override
  void initState() {
    super.initState();
    _sig = _computeSig();
    widget.model.rowsTick.addListener(_onTick);
  }

  @override
  void didUpdateWidget(_SidebarHost old) {
    super.didUpdateWidget(old);
    if (!identical(old.model, widget.model)) {
      old.model.rowsTick.removeListener(_onTick);
      widget.model.rowsTick.addListener(_onTick);
    }
    _sig = _computeSig();
  }

  @override
  void dispose() {
    widget.model.rowsTick.removeListener(_onTick);
    super.dispose();
  }

  static const Duration _scanThrottle = Duration(seconds: 1);
  Duration? _lastScanTick;

  void _onTick() {
    final m = widget.model;
    if (m.scanning) {
      final now = m.mono();
      if (_lastScanTick != null && now - _lastScanTick! < _scanThrottle) {
        return;
      }
    } else {
      _lastScanTick = null;
    }
    final next = _computeSig();
    if (m.scanning) {
      _lastScanTick = m.mono();
    }
    if (next != _sig) {
      _sig = next;
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

/// Hosts [NavBar] and listens to [ServersModel.rowsTick], rebuilding only when the displayed listed count,
/// playing text, or Games update indicator actually changed.
class _NavBarHost extends StatefulWidget {
  const _NavBarHost({
    required this.model,
    required this.gamesSubOf,
    required this.builder,
  });

  final ServersModel model;
  final String? Function() gamesSubOf;
  final WidgetBuilder builder;

  @override
  State<_NavBarHost> createState() => _NavBarHostState();
}

class _NavBarHostState extends State<_NavBarHost> {
  Object? _sig;

  Object _computeSig() => (
    widget.model.view.length,
    widget.model.playing,
    widget.gamesSubOf(),
  );

  @override
  void initState() {
    super.initState();
    _sig = _computeSig();
    widget.model.rowsTick.addListener(_onTick);
  }

  @override
  void didUpdateWidget(_NavBarHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.model != widget.model) {
      oldWidget.model.rowsTick.removeListener(_onTick);
      widget.model.rowsTick.addListener(_onTick);
    }
    _sig = _computeSig();
  }

  @override
  void dispose() {
    widget.model.rowsTick.removeListener(_onTick);
    super.dispose();
  }

  void _onTick() {
    if (!mounted) return;
    final next = _computeSig();
    if (next != _sig) {
      _sig = next;
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

/// Hosts [ButtonRow] and filters [ServersModel.rowsTick] / [ServersModel.progressTick] so in-place ping/player
/// updates that do not change footer counts, status, note, or selection skip rebuilding the footer bar.
class _ButtonRowHost extends StatefulWidget {
  const _ButtonRowHost({
    required this.model,
    required this.retryingOf,
    required this.builder,
  });

  final ServersModel model;
  final String Function() retryingOf;
  final WidgetBuilder builder;

  @override
  State<_ButtonRowHost> createState() => _ButtonRowHostState();
}

class _ButtonRowHostState extends State<_ButtonRowHost> {
  Object? _sig;

  Object _computeSig() {
    final m = widget.model;
    final g = m.tab == ServersTab.internet ? m.internetList : null;
    final (shown, fakes) = m.tab == ServersTab.lists ? (m.view.length, 0) : m.counts;
    final status = !m.scanning
        ? ''
        : switch (m.tab) {
            ServersTab.internet => g?.statusLine ?? '',
            ServersTab.lan => m.lan.statusLine,
            _ => 'Updating servers ...',
          };
    final atMs = switch (m.tab) {
      ServersTab.internet => g?.at?.millisecondsSinceEpoch ?? -1,
      ServersTab.lan => m.lan.at?.millisecondsSinceEpoch ?? -1,
      _ => m.viewStructureGen,
    };
    return (
      m.tab,
      m.game,
      m.scanning,
      status,
      g?.listed ?? 0,
      shown,
      fakes,
      m.ignoredHere,
      atMs,
      footerNote(m),
      m.noteLeft != null,
      widget.retryingOf(),
      m.selection.isEmpty,
      m.activeFilterSuffix,
    );
  }

  @override
  void initState() {
    super.initState();
    _sig = _computeSig();
    widget.model.rowsTick.addListener(_onTick);
    widget.model.progressTick.addListener(_onTick);
  }

  @override
  void didUpdateWidget(_ButtonRowHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.model != widget.model) {
      oldWidget.model.rowsTick.removeListener(_onTick);
      oldWidget.model.progressTick.removeListener(_onTick);
      widget.model.rowsTick.addListener(_onTick);
      widget.model.progressTick.addListener(_onTick);
    }
    _sig = _computeSig();
  }

  @override
  void dispose() {
    widget.model.rowsTick.removeListener(_onTick);
    widget.model.progressTick.removeListener(_onTick);
    super.dispose();
  }

  void _onTick() {
    if (!mounted) return;
    final next = _computeSig();
    if (next != _sig) {
      _sig = next;
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}
