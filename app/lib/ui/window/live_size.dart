import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'native_window.dart';

/// The app at the window's client size while the runner sizes the Flutter view in steps (runner `Frameless::SizeChild`):
/// a size drag makes no new surface at every pixel; the part of the view past the client area is clipped by the window.
/// Without a runner (tests, other systems) the child takes the whole view.
class LiveSize extends StatefulWidget {
  const LiveSize({super.key, required this.child});

  final Widget child;

  @override
  State<LiveSize> createState() => _LiveSizeState();
}

class _LiveSizeState extends State<LiveSize> {
  NativeWindow? _win;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final w = NativeWindow.of(context);
    if (!identical(w, _win)) {
      _win = w;
      unawaited(w.liveSize());
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Size?>(
      valueListenable: _win!.clientSize,
      child: widget.child,
      builder: (context, px, child) {
        // one shape with and without the client size: the app's state stays when it arrives
        final mq = MediaQuery.of(context);
        final view = mq.size;
        final size = px == null ? view : Size(math.min(view.width, px.width / mq.devicePixelRatio), math.min(view.height, px.height / mq.devicePixelRatio));
        return Align(
          alignment: Alignment.topLeft,
          child: SizedBox.fromSize(size: size, child: MediaQuery(data: mq.copyWith(size: size), child: child!)),
        );
      },
    );
  }
}
