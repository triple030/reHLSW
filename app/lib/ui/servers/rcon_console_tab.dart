import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import '../../core/rcon.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/field.dart';
import '../widgets/menus.dart';
import '../widgets/scroll_lane.dart';
import 'server_list.dart';

/// Monospace lines of the console and the live log (R18): wrapped, Quake red in colour, free text selection,
/// high-contrast search highlighting, and follows new lines until scrolled up.
class RconText extends StatefulWidget {
  const RconText({
    super.key,
    required this.lines,
    required this.count,
    this.revision = 0,
    this.onClear,
    this.searchQuery = '',
    this.activeMatchIndex = -1,
    this.matchLineIndices = const <int>[],
  });

  final List<String> lines;

  /// The line count at build time (the list itself grows in place).
  final int count;

  /// Monotonic line revision counter so auto-follow still triggers after reaching the 3000-line cap.
  final int revision;
  final VoidCallback? onClear;
  final String searchQuery;
  final int activeMatchIndex;
  final List<int> matchLineIndices;

  @override
  State<RconText> createState() => _RconTextState();
}

class _RconTextState extends State<RconText> {
  final ScrollController _scroll = ScrollController();
  final FocusNode _selFocus = FocusNode(debugLabel: 'rcon text select');
  bool _follow = true;

  @override
  void initState() {
    super.initState();
    if (widget.count > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients && _follow) {
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
        }
      });
    }
  }

  @override
  void didUpdateWidget(RconText old) {
    super.didUpdateWidget(old);
    if (widget.activeMatchIndex != old.activeMatchIndex &&
        widget.activeMatchIndex >= 0 &&
        widget.activeMatchIndex < widget.matchLineIndices.length) {
      _follow = false;
      final lineIdx = widget.matchLineIndices[widget.activeMatchIndex];
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients && widget.count > 0) {
          final frac = (lineIdx / math.max(1, widget.count - 1)).clamp(0.0, 1.0);
          _scroll.jumpTo(frac * _scroll.position.maxScrollExtent);
        }
      });
      return;
    }
    if (old.searchQuery.isNotEmpty && widget.searchQuery.isEmpty) {
      if (_scroll.hasClients && _scroll.position.pixels >= _scroll.position.maxScrollExtent - 24) {
        _follow = true;
      }
    }
    if (_follow && (widget.count != old.count || widget.revision != old.revision)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) {
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
        }
      });
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    _selFocus.dispose();
    super.dispose();
  }

  List<InlineSpan> _buildSpans(String line, RehlswColors c, String query, bool isActiveLine) {
    final q = query.trim();
    final rx = q.isEmpty ? null : RegExp(RegExp.escape(q), caseSensitive: false);
    final spans = <InlineSpan>[];
    for (final r in nameRuns(line)) {
      final seg = r.$1;
      final baseColor = r.$2 == '1' ? c.q3red : null;
      if (rx == null) {
        spans.add(TextSpan(text: seg, style: TextStyle(color: baseColor)));
        continue;
      }
      var start = 0;
      for (final m in rx.allMatches(seg)) {
        if (m.start > start) {
          spans.add(TextSpan(text: seg.substring(start, m.start), style: TextStyle(color: baseColor)));
        }
        // Neutral high-contrast inverted highlight for active match vs subtle muted tint for inactive matches.
        spans.add(
          TextSpan(
            text: seg.substring(m.start, m.end),
            style: isActiveLine
                ? TextStyle(
                    color: c.input,
                    backgroundColor: c.text,
                    fontWeight: FontWeight.w700,
                  )
                : TextStyle(
                    color: c.text,
                    backgroundColor: c.selection.withValues(alpha: 0.45),
                  ),
          ),
        );
        start = m.end;
      }
      if (start < seg.length) {
        spans.add(TextSpan(text: seg.substring(start), style: TextStyle(color: baseColor)));
      }
    }
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final st = t.mono.copyWith(color: c.textSecondary);
    final n = math.min(widget.count, widget.lines.length);
    final activeLine =
        widget.activeMatchIndex >= 0 && widget.activeMatchIndex < widget.matchLineIndices.length
            ? widget.matchLineIndices[widget.activeMatchIndex]
            : -1;
    return NotificationListener<ScrollNotification>(
      onNotification: (e) {
        if (e is UserScrollNotification || (e is ScrollUpdateNotification && e.dragDetails != null)) {
          _follow = e.metrics.pixels >= e.metrics.maxScrollExtent - 2;
        }
        return false;
      },
      child: Actions(
        actions: <Type, Action<Intent>>{DismissIntent: DoNothingAction(consumesKey: false)},
        child: DefaultSelectionStyle(
          selectionColor: c.selection,
          child: SelectableRegion(
            focusNode: _selFocus,
            selectionControls: emptyTextSelectionControls,
            contextMenuBuilder: null,
            child: ScrollLane(
              controller: _scroll,
              barKey: const ValueKey<String>('scroll:rcon-console'),
              builder: (context, ctl) => ListView.builder(
                controller: ctl,
                padding: EdgeInsets.fromLTRB(m.px(8), m.px(4), m.px(4), m.px(4)),
                itemCount: n,
                itemBuilder: (context, i) {
                  final l = widget.lines[i];
                  return GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onSecondaryTapUp: (d) => showMenuAt(context, d.globalPosition, <MenuEntry>[
                      MenuEntry('Copy line', onTap: () => unawaited(Clipboard.setData(ClipboardData(text: Q3Text.plain(l))))),
                      MenuEntry(
                        'Copy all',
                        onTap: () => unawaited(
                          Clipboard.setData(ClipboardData(text: widget.lines.take(n).map(Q3Text.strip).join('\n'))),
                        ),
                      ),
                      if (widget.onClear != null) MenuEntry('Clear', enabled: n > 0, onTap: widget.onClear),
                    ]),
                    child: PText.rich(
                      TextSpan(children: _buildSpans(l, c, widget.searchQuery, i == activeLine)),
                      style: st,
                      softWrap: true,
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Console tab body inside `rcon:console`: clean action strip (`Find`, `Copy`, `Clear`, `Undock`),
/// collapsible search bar (`Ctrl+Shift+F`, `F3`, `Shift+F3`), and selectable always-masked [RconText].
class RconConsoleView extends StatefulWidget {
  const RconConsoleView({
    super.key,
    required this.controller,
    this.onUndock,
    this.showUndock = true,
    this.openSearchOnMount = false,
  });

  final RconController controller;
  final VoidCallback? onUndock;
  final bool showUndock;
  final bool openSearchOnMount;

  @override
  State<RconConsoleView> createState() => _RconConsoleViewState();
}

class _RconConsoleViewState extends State<RconConsoleView> {
  final TextEditingController _search = TextEditingController();
  final FocusNode _searchFocus = FocusNode(debugLabel: 'rcon console search');
  bool _searchOpen = false;
  int _matchIdx = 0;
  int _seenSearchSeq = 0;

  @override
  void initState() {
    super.initState();
    _seenSearchSeq = widget.controller.consoleSearchSeq;
    widget.controller.consoleSearchTick.addListener(_onSearchRequest);
    if (widget.openSearchOnMount) {
      _searchOpen = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _searchFocus.requestFocus();
        }
      });
    }
  }

  @override
  void didUpdateWidget(RconConsoleView old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, widget.controller)) {
      old.controller.consoleSearchTick.removeListener(_onSearchRequest);
      _seenSearchSeq = widget.controller.consoleSearchSeq;
      widget.controller.consoleSearchTick.addListener(_onSearchRequest);
    }
  }

  @override
  void dispose() {
    widget.controller.consoleSearchTick.removeListener(_onSearchRequest);
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _onSearchRequest() {
    if (!mounted) {
      return;
    }
    final seq = widget.controller.consoleSearchSeq;
    if (seq == _seenSearchSeq) {
      return;
    }
    _seenSearchSeq = seq;
    final delta = widget.controller.consoleSearchDelta;
    if (delta == 0 || !_searchOpen) {
      _openSearch();
    } else {
      _stepMatch(_findMatches(widget.controller.console.lines, _search.text), delta);
    }
  }

  List<int> _findMatches(List<String> lines, String query) {
    final q = query.trim();
    if (q.isEmpty) {
      return const <int>[];
    }
    final rx = RegExp(RegExp.escape(q), caseSensitive: false);
    final out = <int>[];
    for (var i = 0; i < lines.length; i++) {
      if (rx.hasMatch(Q3Text.plain(lines[i]))) {
        out.add(i);
      }
    }
    return out;
  }

  void _openSearch() {
    setState(() => _searchOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _searchFocus.requestFocus();
      }
    });
  }

  void _closeSearch() {
    setState(() {
      _searchOpen = false;
      _search.clear();
      _matchIdx = 0;
    });
  }

  void _stepMatch(List<int> matches, int delta) {
    if (matches.isEmpty) {
      return;
    }
    setState(() {
      _matchIdx = (_matchIdx + delta) % matches.length;
      if (_matchIdx < 0) {
        _matchIdx += matches.length;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final ctl = widget.controller;
    final lines = ctl.console.lines;
    final matches = _searchOpen ? _findMatches(lines, _search.text) : const <int>[];
    final safeIdx = matches.isEmpty ? -1 : _matchIdx.clamp(0, matches.length - 1);

    Widget barBtn(String keyName, String label, {bool active = false, VoidCallback? onTap}) => Interactive(
      key: ValueKey<String>(keyName),
      onTap: onTap,
      builder: (context, s) => Container(
        height: m.px(18),
        padding: EdgeInsets.symmetric(horizontal: m.px(6)),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: active
              ? c.accent
              : (onTap != null && s == Pointer.hover ? c.hover : c.secondaryButton),
          borderRadius: BorderRadius.circular(m.px(2)),
        ),
        child: Label(
          label,
          style: t.secondary,
          color: active ? c.onAccent : (onTap == null ? c.textDisabled : c.textSecondary),
        ),
      ),
    );

    final toolbar = Container(
      height: m.px(22),
      padding: EdgeInsets.symmetric(horizontal: m.px(6)),
      decoration: BoxDecoration(
        color: c.sidebar,
        border: Border(bottom: BorderSide(color: c.separator)),
      ),
      child: LayoutBuilder(
        builder: (ctx, tBox) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: math.max(0.0, tBox.maxWidth)),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                barBtn('rcon:console-find-btn', 'Find', active: _searchOpen, onTap: _searchOpen ? _closeSearch : _openSearch),
                SizedBox(width: m.px(4)),
                barBtn(
                  'rcon:console-copy-btn',
                  'Copy',
                  onTap: lines.isEmpty
                      ? null
                      : () => unawaited(Clipboard.setData(ClipboardData(text: lines.map(Q3Text.strip).join('\n')))),
                ),
                SizedBox(width: m.px(4)),
                barBtn(
                  'rcon:console-clear-btn',
                  'Clear',
                  onTap: lines.isEmpty ? null : ctl.clearConsole,
                ),
                if (widget.showUndock && widget.onUndock != null) ...<Widget>[
                  SizedBox(width: m.px(4)),
                  barBtn('rcon:undock', 'Undock', onTap: widget.onUndock),
                ],
              ],
            ),
          ),
        ),
      ),
    );

    final searchBar = Container(
      height: m.px(26),
      padding: EdgeInsets.symmetric(horizontal: m.px(6)),
      decoration: BoxDecoration(
        color: c.sidebar,
        border: Border(bottom: BorderSide(color: c.separator)),
      ),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: m.px(180),
            child: SkinField(
              key: const ValueKey<String>('rcon:console-search'),
              controller: _search,
              focusNode: _searchFocus,
              placeholder: 'Search console',
              heightPx: m.px(20),
              onChanged: (_) => setState(() => _matchIdx = 0),
              onSubmitted: (_) => _stepMatch(matches, 1),
            ),
          ),
          SizedBox(width: m.px(6)),
          Label(
            matches.isEmpty ? (_search.text.trim().isEmpty ? '' : '0/0') : '${safeIdx + 1}/${matches.length}',
            key: const ValueKey<String>('rcon:console-search-count'),
            style: t.secondary,
            color: c.textMuted,
            raw: true,
          ),
          SizedBox(width: m.px(6)),
          Interactive(
            key: const ValueKey<String>('rcon:search-prev'),
            onTap: matches.isEmpty ? null : () => _stepMatch(matches, -1),
            builder: (context, s) => Padding(
              padding: EdgeInsets.symmetric(horizontal: m.px(4)),
              child: Label('Prev', style: t.secondary, color: matches.isEmpty ? c.textDisabled : c.textSecondary),
            ),
          ),
          Interactive(
            key: const ValueKey<String>('rcon:search-next'),
            onTap: matches.isEmpty ? null : () => _stepMatch(matches, 1),
            builder: (context, s) => Padding(
              padding: EdgeInsets.symmetric(horizontal: m.px(4)),
              child: Label('Next', style: t.secondary, color: matches.isEmpty ? c.textDisabled : c.textSecondary),
            ),
          ),
          const Spacer(),
          Interactive(
            key: const ValueKey<String>('rcon:search-close'),
            onTap: _closeSearch,
            builder: (context, s) => Padding(
              padding: EdgeInsets.symmetric(horizontal: m.px(4)),
              child: Label('Close', style: t.secondary, color: c.textSecondary),
            ),
          ),
        ],
      ),
    );

    final Widget body;
    if (!ctl.connected && lines.isEmpty) {
      body = Padding(
        padding: EdgeInsets.fromLTRB(m.px(8), m.px(6), m.px(8), 0),
        child: PText('Connect to send commands.', style: t.body.copyWith(color: c.textMuted)),
      );
    } else {
      body = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onSecondaryTapUp: (d) => showMenuAt(context, d.globalPosition, <MenuEntry>[
          MenuEntry(
            'Copy all',
            enabled: lines.isNotEmpty,
            onTap: () => unawaited(Clipboard.setData(ClipboardData(text: lines.map(Q3Text.strip).join('\n')))),
          ),
          MenuEntry('Clear', enabled: lines.isNotEmpty, onTap: ctl.clearConsole),
        ]),
        child: RconText(
          key: const ValueKey<String>('rcon:console-text'),
          lines: lines,
          count: lines.length,
          revision: ctl.consoleRevision,
          onClear: ctl.clearConsole,
          searchQuery: _searchOpen ? _search.text : '',
          activeMatchIndex: safeIdx,
          matchLineIndices: matches,
        ),
      );
    }

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.keyF, control: true, shift: true): _openSearch,
        const SingleActivator(LogicalKeyboardKey.f3): () {
          if (_searchOpen) {
            _stepMatch(matches, 1);
          } else {
            _openSearch();
          }
        },
        const SingleActivator(LogicalKeyboardKey.f3, shift: true): () {
          if (_searchOpen) {
            _stepMatch(matches, -1);
          }
        },
        if (_searchOpen) const SingleActivator(LogicalKeyboardKey.escape): _closeSearch,
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          toolbar,
          if (_searchOpen) searchBar,
          Expanded(child: body),
        ],
      ),
    );
  }
}

/// Applies tab completion on [input] via [controller]; lists ambiguous candidates directly in the console.
void applyRconCompletion(RconController controller, TextEditingController input) {
  final res = controller.completeCommand(input.text);
  if (res.isEmpty) {
    return;
  }
  final nextText = res.isUnique ? '${res.commonPrefix} ' : res.commonPrefix;
  if (nextText != input.text) {
    input.value = TextEditingValue(text: nextText, selection: TextSelection.collapsed(offset: nextText.length));
  }
  if (!res.isUnique) {
    final preview = res.candidates.take(24).join('  ');
    final more = res.candidates.length > 24 ? ' (+${res.candidates.length - 24} more)' : '';
    controller.addConsoleNote('Matches (${res.candidates.length}): $preview$more');
  }
}

/// Opens the persistent, secret-filtered command history dropdown menu anchored above [btnContext].
void showRconHistoryMenu(
  BuildContext btnContext,
  RconController controller,
  TextEditingController input,
  FocusNode inputFocus,
) {
  final box = btnContext.findRenderObject() as RenderBox?;
  final at = box == null ? Offset.zero : box.localToGlobal(Offset.zero);
  final entries = controller.persistentHistory.reversed.take(40).toList();
  showMenuAt(
    btnContext,
    at,
    above: true,
    minWidth: 240,
    anchorRect: box == null ? null : (at & box.size),
    openerToken: btnContext,
    <MenuEntry>[
      if (entries.isEmpty)
        const MenuEntry('No command history yet.', enabled: false)
      else
        for (final cmd in entries)
          MenuEntry(
            cmd,
            raw: true,
            onTap: () {
              input.value = TextEditingValue(text: cmd, selection: TextSelection.collapsed(offset: cmd.length));
              inputFocus.requestFocus();
            },
          ),
    ],
  );
}
