import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show TraceHop, TraceSnapshot, TracerouteSession;

import '../../core/geo_service.dart';
import '../../core/lang.dart';
import '../../core/shutdown_hooks.dart';
import '../../theme/shadows.dart';
import '../../theme/theme.dart';
import '../widgets/controls.dart';
import '../widgets/field.dart';
import '../widgets/scroll_lane.dart';
import '../window/window_frame.dart';
import 'country_flag.dart';

/// Formats a [TraceSnapshot] as a clean plain-text table suitable for clipboard export.
String formatTraceReport(TraceSnapshot snapshot, {GeoService? geo}) {
  final service = geo ?? GeoService.instance;
  final sb = StringBuffer()
    ..writeln('Traceroute to ${snapshot.targetHost}${snapshot.targetIp != null && snapshot.targetIp != snapshot.targetHost ? ' (${snapshot.targetIp})' : ''}')
    ..writeln('Round: ${snapshot.round}  Reached: ${snapshot.reached ? 'Yes' : 'No'}${snapshot.routeChanged ? '  [Different Route detected]' : ''}')
    ..writeln('#\tIP\tCountry\tHostname\tLast\tAvg\tMin/Max\tLoss');
  for (final h in snapshot.hops) {
    final ip = h.ip ?? '*';
    final cc = h.ip == null ? '' : (service.lookup(h.ip!)?.countryCode ?? '');
    final host = h.hostname ?? '';
    final last = h.lastPingMs == null ? '*' : '${h.lastPingMs} ms';
    final avg = h.avgPingMs == null ? '-' : '${h.avgPingMs!.toStringAsFixed(1)} ms';
    final minMax = h.minPingMs == null || h.maxPingMs == null ? '-' : '${h.minPingMs}/${h.maxPingMs} ms';
    final loss = '${h.lossPercent.toStringAsFixed(1)}%';
    sb.writeln('${h.ttl}\t$ip\t$cc\t$host\t$last\t$avg\t$minMax\t$loss');
  }
  return sb.toString();
}

/// Opens the native Traceroute dialog (`Ctrl+T`) with live hop table, 3:2 hop flags, reverse DNS,
/// 120-sample hop ping graph, and route-change detection banner.
Future<void> showTracerouteDialog(
  BuildContext context, {
  String initialHost = '',
  GeoService? geo,
  TracerouteSession Function(String host)? sessionFactory,
}) {
  final overlay = Overlay.of(context);
  final completer = Completer<void>();
  late OverlayEntry entry;
  var open = true;
  void close() {
    if (!open) {
      return;
    }
    open = false;
    if (entry.mounted) {
      entry.remove();
      entry.dispose();
    }
    if (!completer.isCompleted) {
      completer.complete();
    }
  }

  entry = OverlayEntry(
    builder: (_) => OpenerTheme(
      from: context,
      listExtra: false,
      child: Builder(
        builder: (ctx) {
          final c = RehlswTheme.of(ctx);
          final m = RehlswTheme.metricsOf(ctx);
          final t = RehlswTheme.textOf(ctx);
          return DefaultTextStyle(
            style: t.body.copyWith(color: c.text),
            child: ModalKeys(
              onKey: (e) {
                if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
                  close();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: Stack(
                children: <Widget>[
                  Positioned.fill(child: ModalScrim(onTap: close)),
                  Center(
                    child: LayoutBuilder(
                      builder: (ctx, box) {
                        final w = math.min(m.px(780), math.min(box.maxWidth, math.max(m.px(520), box.maxWidth - 32)));
                        final h = math.min(m.px(540), math.min(box.maxHeight, math.max(360.0, box.maxHeight - 32)));
                        final sharpBevel = c.isBevel3d || c.kit?.classic != null;
                        final sharp = c.hasSharpCorners || sharpBevel;
                        final decoration = sharpBevel
                            ? BoxDecoration(
                                color: c.content,
                                border: c.bevelBorder(raised: true),
                                boxShadow: dialogShadows(c),
                              )
                            : (c.isWireframe1px
                                ? BoxDecoration(
                                    color: c.content,
                                    border: Border.all(color: c.edge),
                                    boxShadow: dialogShadows(c),
                                  )
                                : BoxDecoration(
                                    color: c.content,
                                    borderRadius: BorderRadius.circular(m.px(8)),
                                    border: Border.all(color: c.edge),
                                    boxShadow: dialogShadows(c),
                                  ));
                        return Container(
                          key: const ValueKey<String>('dialog:traceroute'),
                          width: w,
                          height: h,
                          decoration: decoration,
                          clipBehavior: sharp ? Clip.hardEdge : Clip.antiAlias,
                          child: TraceroutePanel(
                            initialHost: initialHost,
                            geo: geo,
                            sessionFactory: sessionFactory,
                            onClose: close,
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ),
  );
  overlay.insert(entry);
  return completer.future;
}

/// Interactive body of the Traceroute window (also directly mountable in widget tests).
class TraceroutePanel extends StatefulWidget {
  const TraceroutePanel({
    super.key,
    this.initialHost = '',
    this.geo,
    this.sessionFactory,
    this.onClose,
  });

  final String initialHost;
  final GeoService? geo;
  final TracerouteSession Function(String host)? sessionFactory;
  final VoidCallback? onClose;

  @override
  State<TraceroutePanel> createState() => _TraceroutePanelState();
}

class _TraceroutePanelState extends State<TraceroutePanel> {
  late final TextEditingController _host = TextEditingController(text: widget.initialHost);
  TracerouteSession? _session;
  StreamSubscription<TraceSnapshot>? _sub;
  TraceSnapshot? _snapshot;
  int? _selectedTtl;
  bool _running = false;
  int _traceGen = 0;
  String _copiedNote = '';
  Timer? _copyTimer;
  void Function()? _unregisterShutdown;

  GeoService get _geo => widget.geo ?? GeoService.instance;

  @override
  void initState() {
    super.initState();
    _unregisterShutdown = ShutdownHooks.register(_onAppShutdown);
    unawaited(_geo.ensureLoaded());
    if (widget.initialHost.trim().isNotEmpty) {
      unawaited(_startTrace());
    }
  }

  Future<void> _onAppShutdown() {
    _copyTimer?.cancel();
    _copyTimer = null;
    return _stopAndClose();
  }

  @override
  void dispose() {
    _unregisterShutdown?.call();
    _unregisterShutdown = null;
    _copyTimer?.cancel();
    unawaited(_stopAndClose());
    _host.dispose();
    super.dispose();
  }

  Future<void> _stopAndClose({bool bumpGen = true}) async {
    if (bumpGen) {
      _traceGen++;
    }
    _running = false;
    final cancelSub = _sub?.cancel();
    _sub = null;
    await cancelSub;
    final s = _session;
    _session = null;
    if (s != null) {
      await s.close();
    }
  }

  static String _extractHost(String raw) {
    final s = raw.trim();
    if (s.startsWith('[')) {
      final end = s.indexOf(']');
      if (end > 1) {
        return s.substring(1, end).trim();
      }
    }
    final firstColon = s.indexOf(':');
    if (firstColon > 0 && firstColon == s.lastIndexOf(':')) {
      return s.substring(0, firstColon).trim();
    }
    return s;
  }

  Future<void> _startTrace() async {
    final host = _extractHost(_host.text);
    if (host.isEmpty) {
      return;
    }
    final gen = ++_traceGen;
    await _stopAndClose(bumpGen: false);
    if (!mounted || gen != _traceGen) {
      return;
    }
    final factory = widget.sessionFactory ?? TracerouteSession.new;
    final session = factory(host);
    _session = session;
    setState(() {
      _running = true;
      _selectedTtl = null;
      _snapshot = TraceSnapshot(targetHost: host);
    });
    _sub = session.updates.listen((snap) {
      if (!mounted || !identical(session, _session)) {
        return;
      }
      final failedResolve = snap.discovered && snap.targetIp == null;
      setState(() {
        _snapshot = snap;
        if (failedResolve) {
          _running = false;
        }
        if (_selectedTtl == null && snap.hops.isNotEmpty) {
          final targetHop = snap.hops.where((h) => h.reachedTarget).firstOrNull;
          _selectedTtl = targetHop?.ttl ?? snap.hops.last.ttl;
        }
      });
      if (failedResolve) {
        unawaited(_stopAndClose());
      }
    });
    unawaited(session.start());
  }

  void _stopTrace() {
    if (mounted) {
      setState(() => _running = false);
    }
    unawaited(_stopAndClose());
  }

  void _copyTrace() {
    final snap = _snapshot;
    if (snap == null) {
      return;
    }
    unawaited(Clipboard.setData(ClipboardData(text: formatTraceReport(snap, geo: _geo))));
    _copyTimer?.cancel();
    setState(() => _copiedNote = 'Trace copied to clipboard.');
    _copyTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        setState(() => _copiedNote = '');
      }
    });
  }

  TraceHop? get _selectedHop {
    final snap = _snapshot;
    if (snap == null || snap.hops.isEmpty) {
      return null;
    }
    final ttl = _selectedTtl;
    if (ttl != null) {
      for (final h in snap.hops) {
        if (h.ttl == ttl) {
          return h;
        }
      }
    }
    return snap.hops.last;
  }

  String _statusLine() {
    if (_copiedNote.isNotEmpty) {
      return tr(_copiedNote);
    }
    final snap = _snapshot;
    if (snap == null) {
      return tr('Enter a host or IP address and press Start.');
    }
    if (!snap.discovered) {
      return _running ? tr('Discovering route to ${snap.targetHost}...') : tr('Stopped.');
    }
    if (snap.targetIp == null) {
      return tr('Could not resolve ${snap.targetHost}.');
    }
    final target = snap.targetIp == snap.targetHost ? snap.targetHost : '${snap.targetHost} (${snap.targetIp})';
    final state = tr(_running ? 'Live' : 'Stopped');
    final round = tr('Round ${snap.round}');
    final reached = snap.reached ? tr('Target reached') : tr(snap.hops.length == 1 ? '1 hop' : '${snap.hops.length} hops');
    return '$state - $target - $round - $reached';
  }

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final snap = _snapshot;
    final hops = snap?.hops ?? const <TraceHop>[];
    final selectedHop = _selectedHop;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // Header and target controls.
        Container(
          padding: EdgeInsets.fromLTRB(m.px(14), m.px(10), m.px(14), m.px(10)),
          decoration: BoxDecoration(
            color: c.sidebar,
            border: Border(bottom: BorderSide(color: c.separator)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Label('Traceroute', style: t.title, color: c.text),
                  const Spacer(),
                  if (widget.onClose != null)
                    SkinButton(
                      key: const ValueKey<String>('trace:close-top'),
                      label: 'Close',
                      height: 20,
                      onTap: widget.onClose,
                    ),
                ],
              ),
              SizedBox(height: m.px(8)),
              LayoutBuilder(
                builder: (context, tBox) {
                  final hostField = Expanded(
                    child: SkinField(
                      key: const ValueKey<String>('trace:host'),
                      controller: _host,
                      autofocus: widget.initialHost.trim().isEmpty,
                      placeholder: 'IP or hostname',
                      maxLength: 256,
                      onSubmitted: (_) => unawaited(_startTrace()),
                    ),
                  );
                  final toggleBtn = SkinButton(
                    key: const ValueKey<String>('trace:toggle'),
                    label: _running ? 'Stop' : 'Start',
                    kind: _running ? ButtonKind.normal : ButtonKind.primary,
                    minWidth: 68,
                    onTap: _running ? _stopTrace : () => unawaited(_startTrace()),
                  );
                  final copyBtn = SkinButton(
                    key: const ValueKey<String>('trace:copy'),
                    label: 'Copy Trace',
                    onTap: snap == null || hops.isEmpty ? null : _copyTrace,
                  );
                  if (tBox.maxWidth < m.px(440)) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Label('Target', style: t.body, color: c.textSecondary),
                            SizedBox(width: m.px(8)),
                            hostField,
                          ],
                        ),
                        SizedBox(height: m.px(6)),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: <Widget>[
                            toggleBtn,
                            SizedBox(width: m.px(6)),
                            copyBtn,
                          ],
                        ),
                      ],
                    );
                  }
                  return Row(
                    children: <Widget>[
                      Label('Target', style: t.body, color: c.textSecondary),
                      SizedBox(width: m.px(8)),
                      hostField,
                      SizedBox(width: m.px(8)),
                      toggleBtn,
                      SizedBox(width: m.px(6)),
                      copyBtn,
                    ],
                  );
                },
              ),
            ],
          ),
        ),
        // Route change warning banner.
        if (snap != null && snap.routeChanged)
          Container(
            key: const ValueKey<String>('trace:route-changed'),
            padding: EdgeInsets.symmetric(horizontal: m.px(14), vertical: m.px(6)),
            decoration: BoxDecoration(
              color: c.sidebar,
              border: Border(bottom: BorderSide(color: c.danger)),
            ),
            child: Row(
              children: <Widget>[
                Label('Different Route detected', style: t.bodyBold, color: c.danger),
                SizedBox(width: m.px(8)),
                Expanded(
                  child: Label(
                    'Active hop path differs from the initially discovered route.',
                    style: t.secondary,
                    color: c.textSecondary,
                    ellipsis: true,
                  ),
                ),
              ],
            ),
          ),
        // Hop table header and body share responsive column widths and scrollbar lane alignment.
        Expanded(
          child: LayoutBuilder(
            builder: (context, tableBox) {
              final scrolls = hops.length * m.rowList > math.max(0.0, tableBox.maxHeight - m.rowHeader);
              final laneW = scrolls ? scrollLaneOf(context) : 0.0;
              final padX = m.px(10);
              final innerW = math.max(0.0, tableBox.maxWidth - padX * 2 - laneW);
              final colScale = innerW < 506.0 ? (innerW / 506.0).clamp(0.0, 1.0) : 1.0;
              double cw(double base) => colScale < 1.0 ? (base * colScale).floorToDouble() : base;
              final ttlW = cw(28);
              final ipW = cw(112);
              final countryW = cw(62);
              final lastW = cw(56);
              final avgW = cw(56);
              final mmW = cw(78);
              final lossW = cw(54);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Container(
                    height: m.rowHeader,
                    padding: EdgeInsets.fromLTRB(padX, 0, padX + laneW, 0),
                    decoration: BoxDecoration(
                      color: c.list,
                      border: Border(bottom: BorderSide(color: c.separator)),
                    ),
                    child: Row(
                      children: <Widget>[
                        _headCell('#', ttlW, t.listBold, c.textSecondary, right: true),
                        _headCell('IP', ipW, t.listBold, c.textSecondary),
                        _headCell('Country', countryW, t.listBold, c.textSecondary),
                        Expanded(child: Label('Hostname', style: t.listBold, color: c.textSecondary, ellipsis: true)),
                        _headCell('Last', lastW, t.listBold, c.textSecondary, right: true),
                        _headCell('Avg', avgW, t.listBold, c.textSecondary, right: true),
                        _headCell('Min/Max', mmW, t.listBold, c.textSecondary, right: true),
                        _headCell('Loss %', lossW, t.listBold, c.textSecondary, right: true),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ColoredBox(
                      color: c.list,
                      child: hops.isEmpty
                          ? Center(child: Label(_statusLine(), style: t.body, color: c.textMuted, raw: true))
                          : ScrollLane(
                              builder: (context, sc) => ListView.builder(
                                controller: sc,
                                itemCount: hops.length,
                                itemBuilder: (context, i) {
                                  final h = hops[i];
                                  final sel = selectedHop?.ttl == h.ttl;
                                  final geoLoc = h.ip == null ? null : _geo.lookup(h.ip!);
                                  final cc = geoLoc?.countryCode ?? '';
                                  final fg = sel ? c.onSelection : (h.ip == null ? c.textMuted : c.text);
                                  final lastText = h.lastPingMs == null ? '*' : '${h.lastPingMs} ms';
                                  final avgText = h.avgPingMs == null ? '-' : '${h.avgPingMs!.toStringAsFixed(1)} ms';
                                  final mmText = h.minPingMs == null || h.maxPingMs == null ? '-' : '${h.minPingMs}/${h.maxPingMs}';
                                  final lossText = '${h.lossPercent.toStringAsFixed(1)}%';
                                  return Interactive(
                                    key: ValueKey<String>('trace:hop:${h.ttl}'),
                                    onTap: () => setState(() => _selectedTtl = h.ttl),
                                    builder: (context, s) => Container(
                                      height: m.rowList,
                                      padding: EdgeInsets.symmetric(horizontal: padX),
                                      color: sel ? c.selection : (s == Pointer.hover ? c.hover : null),
                                      child: Row(
                                        children: <Widget>[
                                          _dataCell('${h.ttl}', ttlW, t.listSecondary, sel ? fg : c.textSecondary, right: true),
                                          _dataCell(h.ip ?? '*', ipW, t.list, fg),
                                          SizedBox(
                                            width: countryW,
                                            child: Row(
                                              children: <Widget>[
                                                if (cc.isNotEmpty) ...<Widget>[
                                                  if (countryW >= 24) ...<Widget>[
                                                    CountryFlag(code: cc, width: 16, height: 11, geo: _geo),
                                                    const SizedBox(width: 4),
                                                  ],
                                                  Flexible(child: Label(cc, style: t.listSecondary, color: fg, ellipsis: true, raw: true)),
                                                ],
                                              ],
                                            ),
                                          ),
                                          Expanded(
                                            child: Label(
                                              h.hostname ?? (h.reachedTarget ? snapshotTargetLabel(snap!) : ''),
                                              style: t.list,
                                              color: sel ? fg : c.textSecondary,
                                              ellipsis: true,
                                              raw: true,
                                            ),
                                          ),
                                          _dataCell(lastText, lastW, t.list, h.lastPingMs == null ? c.pingBad : fg, right: true),
                                          _dataCell(avgText, avgW, t.list, fg, right: true),
                                          _dataCell(mmText, mmW, t.listSecondary, fg, right: true),
                                          _dataCell(lossText, lossW, t.list, h.lossPercent > 0 ? c.pingBad : fg, right: true),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        // Selected hop 120-sample live ping graph.
        Container(
          key: const ValueKey<String>('trace:graph'),
          height: m.px(124),
          padding: EdgeInsets.fromLTRB(m.px(12), m.px(8), m.px(12), m.px(8)),
          decoration: BoxDecoration(
            color: c.sidebar,
            border: Border(top: BorderSide(color: c.separator)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Label(
                      selectedHop == null
                          ? tr('Hop ping history (120 samples)')
                          : '${tr('Hop #${selectedHop.ttl}')}: ${selectedHop.ip ?? '*'}${selectedHop.hostname != null ? ' (${selectedHop.hostname})' : ''} - ${tr('${selectedHop.samples.length}/120 samples')}',
                      style: t.secondary,
                      color: c.textSecondary,
                      ellipsis: true,
                      raw: true,
                    ),
                  ),
                  if (selectedHop != null)
                    Label(
                      tr('Loss ${selectedHop.lossPercent.toStringAsFixed(1)}%'),
                      style: t.secondary,
                      color: selectedHop.lossPercent > 0 ? c.pingBad : c.textMuted,
                      raw: true,
                    ),
                ],
              ),
              SizedBox(height: m.px(6)),
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: c.list,
                    border: Border.all(color: c.separator),
                  ),
                  child: CustomPaint(
                    painter: _HopPingGraphPainter(
                      samples: selectedHop?.samples ?? const <int?>[],
                      gridColor: c.separator.withValues(alpha: 0.45),
                      goodColor: c.pingGood,
                      mediumColor: c.pingMedium,
                      badColor: c.pingBad,
                      labelStyle: t.secondary.copyWith(
                        fontSize: 9,
                        height: 1.0,
                        color: c.textMuted,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        // Footer status line.
        Container(
          height: m.px(28),
          padding: EdgeInsets.symmetric(horizontal: m.px(12)),
          decoration: BoxDecoration(
            color: c.frame,
            border: Border(top: BorderSide(color: c.separator)),
          ),
          alignment: Alignment.centerLeft,
          child: Label(_statusLine(), key: const ValueKey<String>('trace:status'), style: t.secondary, color: c.textMuted, ellipsis: true, raw: true),
        ),
      ],
    );
  }

  static String snapshotTargetLabel(TraceSnapshot snap) => snap.targetHost;

  static Widget _headCell(String text, double width, TextStyle style, Color color, {bool right = false}) => SizedBox(
    width: width,
    child: Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Align(
        alignment: right ? Alignment.centerRight : Alignment.centerLeft,
        child: Label(text, style: style, color: color, ellipsis: true),
      ),
    ),
  );

  static Widget _dataCell(String text, double width, TextStyle style, Color color, {bool right = false}) => SizedBox(
    width: width,
    child: Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Align(
        alignment: right ? Alignment.centerRight : Alignment.centerLeft,
        child: Label(text, style: style, color: color, ellipsis: true, raw: true),
      ),
    ),
  );
}

class _HopPingGraphPainter extends CustomPainter {
  const _HopPingGraphPainter({
    required this.samples,
    required this.gridColor,
    required this.goodColor,
    required this.mediumColor,
    required this.badColor,
    required this.labelStyle,
  });

  final List<int?> samples;
  final Color gridColor;
  final Color goodColor;
  final Color mediumColor;
  final Color badColor;
  final TextStyle labelStyle;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 4 || size.height <= 4) {
      return;
    }
    const maxSlots = 120;
    const leftPad = 34.0;
    const rightPad = 4.0;
    const topPad = 4.0;
    const bottomPad = 4.0;
    final chartW = math.max(1.0, size.width - leftPad - rightPad);
    final chartH = math.max(1.0, size.height - topPad - bottomPad);

    var maxMs = 100;
    for (final s in samples) {
      if (s != null && s > maxMs) {
        maxMs = s;
      }
    }
    // Round ceiling cleanly to next 50 ms step.
    final ceilMs = ((maxMs + 49) ~/ 50) * 50;

    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (final frac in const <double>[0.0, 0.5, 1.0]) {
      final y = (topPad + chartH * frac).floorToDouble() + 0.5;
      canvas.drawLine(Offset(leftPad, y), Offset(leftPad + chartW, y), gridPaint);
    }

    void drawScale(String text, double y) {
      final tp = TextPainter(
        text: TextSpan(text: text, style: labelStyle),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: leftPad - 4);
      tp.paint(canvas, Offset(leftPad - tp.width - 4, y));
      tp.dispose();
    }

    drawScale('$ceilMs', topPad);
    drawScale('${ceilMs ~/ 2}', topPad + chartH * 0.5 - 5);
    drawScale('0', topPad + chartH - 10);

    if (samples.isEmpty) {
      return;
    }
    final step = chartW / maxSlots;
    final barW = math.max(1.0, step - 0.6);
    final startIdx = math.max(0, samples.length - maxSlots);
    final count = samples.length - startIdx;
    final offsetSlots = maxSlots - count;

    for (var i = 0; i < count; i++) {
      final s = samples[startIdx + i];
      final x = leftPad + (offsetSlots + i) * step;
      if (s == null) {
        // Timeout / packet loss: distinct full-height red bar.
        canvas.drawRect(
          Rect.fromLTWH(x, topPad, barW, chartH),
          Paint()..color = badColor.withValues(alpha: 0.85),
        );
      } else {
        final h = math.max(2.0, (s / ceilMs).clamp(0.0, 1.0) * chartH);
        final color = s < 60 ? goodColor : (s <= 120 ? mediumColor : badColor);
        canvas.drawRect(
          Rect.fromLTWH(x, topPad + chartH - h, barW, h),
          Paint()..color = color,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_HopPingGraphPainter old) =>
      old.samples != samples ||
      old.gridColor != gridColor ||
      old.goodColor != goodColor ||
      old.mediumColor != mediumColor ||
      old.badColor != badColor ||
      old.labelStyle != labelStyle;
}
