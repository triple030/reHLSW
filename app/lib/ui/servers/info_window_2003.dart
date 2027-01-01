import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/lang.dart' show Lang, tr, trValue;
import '../../theme/theme.dart';
import '../classic/old_parts.dart';
import '../classic/px2003.dart';
import '../widgets/controls.dart' show CheckLabel, Label;
import '../widgets/menus.dart';
import '../widgets/two_lines.dart';
import 'details_band.dart' show naturalCompare;
import 'fake_player_fade.dart' show FakePlayerFadeTracker, InlineSpinner, PlayersFooterStrip, fakePlayerSuffix;

/// Translated detail label with trailing colon, reusing existing base keys.
String infoDetailLabel(String key) => switch (key) {
  'Anticheat Tool' => tr('Anticheat Tool:'),
  'Version' => tr('Version:'),
  _ => '${tr(key)}:',
};

/// Detail lines of the old Server info window: a value is wrapped by words into [room] px (size 11); a further line of
/// the same value has no label.
List<(String, String)> infoLines2003(List<(String, String)> items, double room) {
  final out = <(String, String)>[];
  final split = RegExp(r'(?<=, )|(?<= )');
  for (final (k, v0) in items) {
    // the value as shown: the server's text, only our own fixed words translated (13 S65)
    final v = trValue(v0);
    var cur = '';
    var first = true;
    void put(String t) {
      out.add((first ? k : '', t));
      first = false;
    }

    for (final w in v.split(split)) {
      if (cur.isNotEmpty && Px.measure(cur + w, size: 11, raw: true) > room) {
        put(cur.trimRight());
        cur = '';
      }
      var piece = w;
      // one word longer than the line: cut
      while (Px.measure(piece, size: 11, raw: true) > room && piece.length > 4) {
        // the longest prefix of 2 to length - 1 characters that fits, else 1; found by halving (a prefix never
        // measures less than a shorter one), so a long run without blanks costs a few measures per line
        var lo = 1, hi = piece.length - 1;
        while (lo < hi) {
          final mid = (lo + hi + 1) >> 1;
          if (Px.measure(piece.substring(0, mid), size: 11, raw: true) > room) {
            hi = mid - 1;
          } else {
            lo = mid;
          }
        }
        final n = lo;
        put(piece.substring(0, n));
        piece = piece.substring(n);
      }
      cur += piece;
    }
    put(cur.trimRight());
  }
  return out;
}

/// Per-row fake/fade metadata for [InfoBody2003] player rows.
typedef InfoPlayerRowMeta = ({bool isFake, double opacity, double heightFactor, bool exiting, String stableKey});

/// The body of the 2003 Original Server info window (13 S97c), every part at the old window's place. Coordinates are the
/// old window's; the body starts [titleBar] px below its top.
class InfoBody2003 extends StatelessWidget {
  const InfoBody2003({
    super.key,
    required this.width,
    required this.height,
    required this.titleBar,
    required this.name,
    required this.game,
    required this.address,
    required this.map,
    required this.players,
    required this.latency,
    required this.locked,
    required this.pings,
    required this.lines,
    required this.playerRows,
    this.playerRowMeta = const <InfoPlayerRowMeta>[],
    this.playerLastHeader = 'Ping',
    required this.playersHint,
    this.hiddenFake = 0,
    this.checking = false,
    this.fakeStatus = '',
    this.fakeStatusTip = '',
    this.fakeStatusSpinning = false,
    this.fakeFooter = '',
    this.fakeFooterTip = '',
    required this.cvarsOpen,
    required this.cvars,
    required this.cvarsHint,
    required this.autoRetry,
    this.retrying = false,
    required this.onAutoRetry,
    required this.onCvars,
    required this.onJoin,
    this.onConnectMenu,
    required this.onRefresh,
    required this.onClose,
    required this.nameRuns,
    this.look = '2003',
    this.showLatency = true,
    this.showAutoRetry = true,
  });

  /// '2003' Original look.
  final String look;

  final double width, height, titleBar;
  final String name, game, address, map, players, latency;
  final bool locked;
  final List<int> pings;
  final List<(String, String)> lines;
  final List<(String, String, String)> playerRows;
  final List<InfoPlayerRowMeta> playerRowMeta;
  final String playerLastHeader;
  final String playersHint;
  final int hiddenFake;
  final bool checking;
  final String fakeStatus;
  final String fakeStatusTip;
  final bool fakeStatusSpinning;
  final String fakeFooter;
  final String fakeFooterTip;
  final bool cvarsOpen;
  final List<List<String>> cvars;
  final String cvarsHint;
  final bool autoRetry;
  final bool retrying;
  final ValueChanged<bool>? onAutoRetry;
  final VoidCallback onCvars;
  final VoidCallback? onJoin;
  final ValueChanged<Offset>? onConnectMenu;
  final VoidCallback? onRefresh;
  final VoidCallback onClose;
  final List<(String, String?)> Function(String raw, {bool keepWhite}) nameRuns;
  final bool showLatency;
  final bool showAutoRetry;

  static const Color _green = Color(0xFF6FA34A), _yellow = Color(0xFFC4B550), _red = Color(0xFFC0583F);

  static const List<String> _fieldLabels = <String>['Server:', 'Game:', 'IP Address:', 'Map:', 'Players:'];
  static const List<String> _defaultDetailKeys = <String>[
    'Limits',
    'Friendly Fire',
    'PvP',
    'Whitelist',
    'Last wipe',
    'Version',
    'Clients',
    'AddOns',
    'Anticheat Tool',
    'Ranking',
  ];

  /// Right edge of the left top-field labels (84 in English, wider for long translations).
  static double fieldLabelRight() {
    var maxW = 0.0;
    for (final l in _fieldLabels) {
      maxW = math.max(maxW, Px.measure(l));
    }
    return math.max(84.0, 12.0 + maxW);
  }

  /// Width of the left detail-line label column (90 in English, wider for long translations).
  static double detailLabelWidth([Iterable<String> keys = _defaultDetailKeys]) {
    var maxW = 90.0;
    for (final k in keys) {
      if (k.isNotEmpty) {
        maxW = math.max(maxW, Px.measure(infoDetailLabel(k), size: 11, raw: true));
      }
    }
    return maxW;
  }

  /// Minimum main-column width needed in the active language (468 in English, wider when labels need room).
  static double windowWidth({Iterable<String> detailKeys = _defaultDetailKeys}) {
    final fieldX = fieldLabelRight() + 4;
    final latW = Px.measure('Latency:');
    final row4Need = fieldX + 104 + 6 + latW + 4 + 72 + 10 + 92 + 28;
    final detailNeed = 12 + detailLabelWidth(detailKeys) + 8 + 340 + 18;
    return math.max(468.0, math.max(row4Need, detailNeed)).ceilToDouble();
  }

  List<(String, Color?)>? _runs(String raw, S3 s, RehlswColors c) {
    final r = nameRuns(raw, keepWhite: true);
    if (r.every((x) => x.$2 == null)) {
      return null;
    }
    return <(String, Color?)>[
      for (final (t, code) in r) (t, code == null ? null : (code == '7' ? s.white : (code == '1' ? c.q3red : null))),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final s = S3.of(context);
    final c = RehlswTheme.of(context);
    // the old window's height: the body plus the title bar
    final h = height + titleBar;
    final dy = -titleBar;
    final by = -titleBar;
    final fieldLabelR = InfoBody2003.fieldLabelRight();
    final fieldX = fieldLabelR + 4;
    final detailKeys = <String>[for (final l in lines) l.$1];
    final detailLabelW = InfoBody2003.detailLabelWidth(detailKeys);
    final detailLabelR = 12.0 + detailLabelW;
    final detailValX = detailLabelR + 8.0;
    final minMainW = InfoBody2003.windowWidth(detailKeys: detailKeys);
    final mainW = cvarsOpen ? math.min(width, minMainW) : width;
    final fieldR = mainW - 28;
    final latLabelW = Px.measure('Latency:');
    const prefPlayersW = 104.0;
    const prefLatW = 72.0;
    const prefGraphW = 92.0;
    const gapPlayersLat = 6.0;
    const gapLatField = 4.0;
    const gapFieldGraph = 10.0;
    final row4Avail = math.max(0.0, fieldR - fieldX);
    final row4Fixed = gapPlayersLat + latLabelW + gapLatField + gapFieldGraph;
    const prefBoxes = prefPlayersW + prefLatW + prefGraphW;
    final double playersW;
    final double latFieldW;
    final double graphW;
    if (!showLatency) {
      playersW = row4Avail;
      latFieldW = 0;
      graphW = 0;
    } else if (row4Avail >= prefBoxes + row4Fixed) {
      playersW = prefPlayersW;
      latFieldW = prefLatW;
      graphW = prefGraphW;
    } else {
      final boxRoom = math.max(0.0, row4Avail - row4Fixed);
      final scale = boxRoom / prefBoxes;
      playersW = (prefPlayersW * scale).floorToDouble();
      latFieldW = (prefLatW * scale).floorToDouble();
      graphW = (prefGraphW * scale).floorToDouble();
    }
    final graphX = fieldR - graphW;
    final latFieldX = graphX - gapFieldGraph - latFieldW;
    final latLabelR = latFieldX - gapLatField;
    final wrapped = infoLines2003(lines, math.max(80.0, mainW - 12.0 - detailValX - 6.0));
    final detH = showLatency
        ? 106.0 + (4 + 17 * wrapped.length - 106).clamp(0, 110)
        : (wrapped.isEmpty ? 8.0 : (12.0 + 17.0 * wrapped.length).clamp(24.0, 216.0));
    final labelTop = 184 + detH;
    final listTop = labelTop + 16;
    final plain = nameRuns(name).map((x) => x.$1).join();
    final nameX = 12 + Px.measure('${'${math.max(9, playerRows.length)}'.replaceAll('9', '0')}0', size: 11);
    final maxPings = math.max(1, (graphW - 4) ~/ 3);
    final shownPings = pings.length > maxPings ? pings.sublist(pings.length - maxPings) : pings;
    Widget at(double x, double y, double w, double hh, Widget child) =>
        Positioned(left: x, top: y + dy, width: math.max(0.0, w), height: math.max(0.0, hh), child: child);

    final resolvedStatus = fakeStatus.isNotEmpty
        ? tr(fakeStatus)
        : (fakeFooter.isEmpty && hiddenFake == 0 && checking ? tr('Checking players...') : '');
    final resolvedStatusTip = fakeStatusTip.isNotEmpty ? tr(fakeStatusTip) : '';
    final statusX = 20 + Px.measure('Players on this server:') + 8;
    final statusAvailW = (mainW - 20) - statusX;
    final showSpinner =
        fakeStatusSpinning && FakePlayerFadeTracker.canAnimate(context) && resolvedStatus.isNotEmpty && statusAvailW > 22;
    final statusTextX = showSpinner ? statusX + 14.0 : statusX;
    final statusTextAvailW = math.max(0.0, (mainW - 20) - statusTextX);
    return ColoredBox(
      color: s.window,
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: (e) {
                if (e.buttons == kSecondaryMouseButton) {
                  onConnectMenu?.call(e.position);
                }
              },
              child: PxCanvas(
              sig: (
                dy,
                mainW,
                height,
                fieldR,
                fieldLabelR,
                detailLabelW,
                latLabelR,
                graphX,
                graphW,
                showLatency,
                detH,
                labelTop,
                hiddenFake,
                checking,
                resolvedStatus,
                resolvedStatusTip,
                showSpinner,
                s,
                Px.look,
                Lang.changes.value,
                Object.hashAll(shownPings),
                Object.hashAll(wrapped),
              ),
              paint: (canvas, _) {
                canvas.translate(0, dy);
                void label(String t, double right, double top) => Px.draw(canvas, t, s.base, right - Px.measure(t), top + 3 + 12);
                label('Server:', fieldLabelR, 42);
                label('Game:', fieldLabelR, 70);
                label('IP Address:', fieldLabelR, 98);
                label('Map:', fieldLabelR, 126);
                label('Players:', fieldLabelR, 154);
                if (showLatency) {
                  label('Latency:', latLabelR, 154);
                  // the ping graph
                  final g = Rect.fromLTWH(graphX, 154, graphW, 22);
                  Px.well(canvas, g, s);
                  final v = shownPings;
                  final gh = g.height - 4;
                  final scale = math.max(150.0, v.fold<int>(0, math.max) * 1.15);
                  var x = g.right - 2 - 3 * v.length;
                  canvas
                    ..save()
                    ..clipRect(g.deflate(2));
                  for (final ms in v) {
                    if (ms > 0) {
                      final bh = math.max(2.0, Px.round(gh * math.min(1.0, ms / scale)));
                      Px.fill(canvas, ms >= 200 ? _red : (ms >= 100 ? _yellow : _green), x, g.top + 2 + gh - bh, 2, bh);
                    }
                    x += 3;
                  }
                  canvas.restore();
                }
                // detail lines
                canvas
                  ..save()
                  ..clipRect(Rect.fromLTWH(12, 184, mainW - 24, detH));
                var y = 184.0 + 13;
                for (final (k, t) in wrapped) {
                  if (k.isNotEmpty) {
                    final lbl = infoDetailLabel(k);
                    Px.draw(canvas, lbl, s.base, detailLabelR - Px.measure(lbl, size: 11, raw: true), y, size: 11, raw: true);
                  }
                  Px.draw(canvas, t, s.dim, detailValX, y, size: 11, raw: true);
                  y += 17;
                }
                canvas.restore();
                Px.draw(canvas, 'Players on this server:', s.base, 20, labelTop + 12);
                if (resolvedStatus.isNotEmpty && statusTextAvailW > 8) {
                  canvas
                    ..save()
                    ..clipRect(Rect.fromLTWH(statusTextX, labelTop - 2, statusTextAvailW, 18));
                  Px.draw(canvas, resolvedStatus, s.dim, statusTextX, labelTop + 12, size: 11, raw: true);
                  canvas.restore();
                }
              },
            ),
            ),
          ),
          if (showSpinner)
            Positioned(
              left: statusX,
              top: labelTop + dy + 2,
              width: 10,
              height: 10,
              child: InlineSpinner(
                key: const ValueKey<String>('info2003:players-spinner'),
                size: 10,
                color: s.dim,
              ),
            ),
          if (resolvedStatus.isNotEmpty && resolvedStatusTip.isNotEmpty && statusTextAvailW > 8)
            Positioned(
              left: statusTextX,
              top: labelTop + dy - 1,
              width: math.min(statusTextAvailW, Px.measure(resolvedStatus, size: 11, raw: true) + 4),
              height: 16,
              child: HoverTip(
                message: () => resolvedStatusTip,
                raw: true,
                child: const SizedBox.expand(),
              ),
            ),
          at(fieldX, 42, fieldR - fieldX, 22, PxValue(plain, key: const ValueKey<String>('info-field:Server'), runs: _runs(name, s, c))),
          at(fieldX, 70, fieldR - fieldX, 22, PxValue(game, key: const ValueKey<String>('info-field:Game'))),
          at(fieldX, 98, fieldR - fieldX, 22, PxValue(address, key: const ValueKey<String>('info-field:IP Address'), lock: locked)),
          at(fieldX, 126, fieldR - fieldX, 22, PxValue(map, key: const ValueKey<String>('info-field:Map'))),
          at(fieldX, 154, playersW, 22, PxValue(players, key: const ValueKey<String>('info-field:Players'))),
          if (showLatency) at(latFieldX, 154, latFieldW, 22, PxValue(latency, key: const ValueKey<String>('info-field:Latency'))),
          // the player list, Auto-retry and the buttons in one column (13 S34): at the old places at the usual text sizes;
          // where the buttons do not fit in one row (the largest text step) they go under each other at the right and the
          // list gives up the room, never a button over another
          Positioned(
            left: 20,
            top: listTop + dy,
            width: math.max(0.0, mainW - 40),
            height: math.max(0.0, (h - 36 + by + 24) - (listTop + dy)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: SizedBox(
                    width: math.max(0.0, mainW - 40),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Expanded(
                          child: PxList(
                            key: const ValueKey<String>('table:info-players'),
                            headers: <String>['#', 'Player', 'Score', playerLastHeader],
                            colX: <double>[0, nameX - 8, -150, -80],
                            rows: <PxRow>[
                              for (var i = 0; i < playerRows.length; i++)
                                () {
                                  final meta = i < playerRowMeta.length
                                      ? playerRowMeta[i]
                                      : const (isFake: false, opacity: 1.0, heightFactor: 1.0, exiting: false, stableKey: '');
                                  final isFake = meta.isFake;
                                  return PxRow(
                                    <String>['${i + 1}', nameRuns(playerRows[i].$1).map((x) => x.$1).join(), playerRows[i].$2, playerRows[i].$3],
                                    dimFirst: true,
                                    dimAll: isFake,
                                    opacity: meta.opacity,
                                    heightFactor: meta.heightFactor,
                                    exiting: meta.exiting,
                                    stableKey: meta.stableKey,
                                    suffixes: isFake ? const <int, String>{1: fakePlayerSuffix} : const <int, String>{},
                                    runs: isFake ? const <int, List<(String, Color?)>>{} : <int, List<(String, Color?)>>{1: ?_runs(playerRows[i].$1, s, c)},
                                  );
                                }(),
                            ],
                            hint: playersHint,
                            compare: naturalCompare,
                            hintBaseline: 36,
                            thumbBevel: false,
                            rawCells: true,
                            onRowMenu: (i, p) => showMenuAt(context, p, <MenuEntry>[
                              MenuEntry('Copy name', onTap: () => Clipboard.setData(ClipboardData(text: nameRuns(playerRows[i].$1).map((x) => x.$1).join()))),
                              MenuEntry(
                                'Copy row',
                                onTap: () => Clipboard.setData(
                                  ClipboardData(text: <String>[nameRuns(playerRows[i].$1).map((x) => x.$1).join(), playerRows[i].$2, playerRows[i].$3].join('\t')),
                                ),
                              ),
                            ]),
                          ),
                        ),
                        if (fakeFooter.isNotEmpty)
                          PlayersFooterStrip(
                            label: fakeFooter,
                            tooltip: fakeFooterTip,
                            height: 18,
                            horizontalPadding: 4,
                            borderColor: s.dark,
                            textColor: s.dim,
                            style: RehlswTheme.textOf(context).secondary,
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                if (showAutoRetry)
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 30),
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          KeyedSubtree(
                            key: const ValueKey<String>('info:auto-retry'),
                            child: CheckLabel('Auto-retry when the server is full', checked: autoRetry, onChanged: onAutoRetry),
                          ),
                          if (retrying)
                            Padding(
                              padding: const EdgeInsets.only(top: 2, bottom: 2),
                              child: Label(
                                'Server is full - joining when a slot is free',
                                key: const ValueKey<String>('info:retrying'),
                                style: RehlswTheme.textOf(context).secondary,
                                color: s.dim,
                                ellipsis: true,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                SizedBox(
                  width: math.max(0.0, fieldR - 20),
                  child: WrapBar(
                    alignment: MainAxisAlignment.spaceBetween,
                    spacing: 0,
                    children: <Widget>[
                      OldButton('${tr('Cvars')} ${cvarsOpen ? '\u00ab' : '\u00bb'}', look: look, key: const ValueKey<String>('info:cvars'), onTap: onCvars),
                      WrapBar.inner(
                        spacing: 12,
                        children: <Widget>[
                          Listener(
                            onPointerDown: (e) {
                              if (e.buttons == kSecondaryMouseButton) {
                                onConnectMenu?.call(e.position);
                              }
                            },
                            child: OldButton('Connect', look: look, key: const ValueKey<String>('info:connect'), onTap: onJoin),
                          ),
                          if (onRefresh != null)
                            OldButton('Refresh', look: look, key: const ValueKey<String>('info:refresh'), onTap: onRefresh),
                          OldButton('Close', look: look, key: const ValueKey<String>('info:close'), isDefault: true, onTap: onClose),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (cvarsOpen)
            Positioned(
              left: mainW + 12,
              right: 20,
              top: 42 + dy,
              bottom: 12,
              child: PxList(
                key: const ValueKey<String>('table:info-cvars'),
                rawCells: true,
                headers: const <String>['#', 'Key', 'Value'],
                colX: const <double>[0, 26, 190],
                rows: <PxRow>[
                  for (var i = 0; i < cvars.length; i++)
                    PxRow(<String>[(i + 1).toString().padLeft(2, '0'), cvars[i].length > 1 ? cvars[i][1] : '', cvars[i].length > 2 ? cvars[i][2] : '']),
                ],
                hint: cvarsHint,
                compare: naturalCompare,
                selectable: true,
                onRowMenu: (i, p) => showMenuAt(context, p, <MenuEntry>[
                  MenuEntry('Copy name', onTap: () => Clipboard.setData(ClipboardData(text: cvars[i].length > 1 ? cvars[i][1] : ''))),
                  MenuEntry('Copy value', onTap: () => Clipboard.setData(ClipboardData(text: cvars[i].length > 2 ? cvars[i][2] : ''))),
                  MenuEntry('Copy name and value', onTap: () => Clipboard.setData(ClipboardData(text: cvars[i].skip(1).join(' ')))),
                ]),
              ),
            ),
        ],
      ),
    );
  }
}
