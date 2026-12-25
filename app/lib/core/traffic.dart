import 'package:flutter/foundation.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show Traffic;

/// Traffic meter of the nav bar: In and Out rates from the core's counters (every query, master and rcon
/// byte), one sample a second for the graphs, session totals for the tooltip.
class TrafficMeter extends ChangeNotifier {
  TrafficMeter(this.traffic, {this.points = 60});

  final Traffic? traffic;

  /// Samples kept per graph: one a second, the last minute.
  final int points;
  final List<double> inRates = <double>[];
  final List<double> outRates = <double>[];

  /// One sample: the rate of the last whole second, the shown rate over the last 3 s. Listeners hear it only when the
  /// graphs or the rates look different (an idle meter draws no frame).
  void sample() {
    final t = traffic;
    if (t == null) {
      return;
    }
    final (i, o) = t.rate(seconds: 1);
    inRates.add(i);
    outRates.add(o);
    while (inRates.length > points) {
      inRates.removeAt(0);
      outRates.removeAt(0);
    }
    final li = graphLine(inRates, points), lo = graphLine(outRates, points);
    final ti = inText, to = outText;
    if (listEquals(li, _inLine) && listEquals(lo, _outLine) && ti == _inText && to == _outText) {
      return;
    }
    _inLine = li;
    _outLine = lo;
    _inText = ti;
    _outText = to;
    notifyListeners();
  }

  late List<double> _inLine = graphLine(inRates, points), _outLine = graphLine(outRates, points);
  String _inText = rateText(0), _outText = rateText(0);

  /// The graph lines: [points] values (the time before the first sample is 0), a 5 s moving average.
  List<double> get inLine => graphLine(inRates, points);
  List<double> get outLine => graphLine(outRates, points);

  (double, double) get shown => traffic?.rate(seconds: 3) ?? (0, 0);
  String get inText => rateText(shown.$1);
  String get outText => rateText(shown.$2);

  /// "This session: In 18.2 MB, Out 2.6 MB, 41,318 packets".
  String get tooltip {
    final t = traffic;
    if (t == null) {
      return 'This session: no network';
    }
    return 'This session: In ${sizeText(t.bytesIn)}, Out ${sizeText(t.bytesOut)}, ${grouped(t.packetsIn + t.packetsOut)} packets';
  }
}

/// "812 B/s", "12.4 KB/s", "1.2 MB/s".
String rateText(double bytesPerSecond) {
  final b = bytesPerSecond.isFinite && bytesPerSecond > 0 ? bytesPerSecond : 0.0;
  if (b < 1024) {
    return '${b.round()} B/s';
  }
  if (b < 1024 * 1024) {
    return '${(b / 1024).toStringAsFixed(1)} KB/s';
  }
  return '${(b / 1024 / 1024).toStringAsFixed(1)} MB/s';
}

/// "640 B", "18.2 KB", "18.2 MB", "1.4 GB".
String sizeText(int bytes) {
  final b = bytes < 0 ? 0 : bytes;
  if (b < 1024) {
    return '$b B';
  }
  const units = <String>['KB', 'MB', 'GB', 'TB'];
  var v = b / 1024;
  var u = 0;
  while (v >= 1024 && u < units.length - 1) {
    v /= 1024;
    u++;
  }
  return '${v.toStringAsFixed(1)} ${units[u]}';
}

/// 41318 -> "41,318".
String grouped(int n) {
  final s = n.abs().toString();
  final b = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) {
      b.write(',');
    }
    b.write(s[i]);
  }
  return b.toString();
}

/// A graph line of [points] values from the last samples: left padded with 0, smoothed by a moving average of [window].
List<double> graphLine(List<double> samples, int points, {int window = 5}) {
  final raw = <double>[...List<double>.filled((points - samples.length).clamp(0, points), 0), ...samples.skip((samples.length - points).clamp(0, samples.length))];
  return <double>[
    for (var i = 0; i < raw.length; i++)
      () {
        final from = (i - window + 1).clamp(0, raw.length);
        final part = raw.sublist(from, i + 1);
        return part.reduce((a, b) => a + b) / part.length;
      }(),
  ];
}

/// The top of a graph: the largest value with 10 % room, at least [floor] (1 KB/s): idle traffic stays a flat line near the
/// bottom.
double graphTop(List<double> line, {double floor = 1024}) {
  final mx = line.fold<double>(0, (a, b) => a > b ? a : b) * 1.1;
  return mx < floor ? floor : mx;
}
