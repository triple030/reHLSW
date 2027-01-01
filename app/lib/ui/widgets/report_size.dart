import 'package:flutter/widgets.dart';

/// Tells the size of [child] after layout, each time it changes (a dialog as tall as its content sizes its window).
class ReportSize extends StatefulWidget {
  const ReportSize({super.key, required this.onSize, required this.child});

  final ValueChanged<Size> onSize;
  final Widget child;

  @override
  State<ReportSize> createState() => _ReportSizeState();
}

class _ReportSizeState extends State<ReportSize> {
  Size? _last;

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final s = mounted ? context.size : null;
      if (s != null && s != _last && s.height > 0) {
        _last = s;
        widget.onSize(s);
      }
    });
    return widget.child;
  }
}
