import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/window/live_size.dart';
import 'package:rehlsw/ui/window/native_window.dart';
import 'package:rehlsw/ui/window/resize_watch.dart';

// 13 S53e: while a size is dragged the runner sizes the Flutter view in steps and tells the client size; the app lays
// out at the client size, its state stays, and the resize watch sees every step.
const _channel = MethodChannel('rehlsw/window');

class _Probe extends StatefulWidget {
  const _Probe({required this.seen});

  final List<(Size, Size)> seen;

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  static int made = 0;

  @override
  void initState() {
    super.initState();
    made++;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        widget.seen.add((box.biggest, MediaQuery.sizeOf(context)));
        return const SizedBox.expand();
      },
    );
  }
}

Future<void> _event(WidgetTester t, String method, Object args) async {
  final data = const StandardMethodCodec().encodeMethodCall(MethodCall(method, args));
  await t.binding.defaultBinaryMessenger.handlePlatformMessage(_channel.name, data, (_) {});
}

void main() {
  setUp(() => NativeWindow.instance.clientSize.value = null);

  testWidgets('the app lays out at the client size the runner tells', (t) async {
    t.view.physicalSize = const Size(1536, 1024);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (c) async {
      return c.method == 'liveSize' ? <String, Object>{'width': 1500, 'height': 1000} : null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null));
    final seen = <(Size, Size)>[];
    _ProbeState.made = 0;
    await t.pumpWidget(LiveSize(child: _Probe(seen: seen)));
    await t.pump();
    expect(seen.last, (const Size(1500, 1000), const Size(1500, 1000)));
    // a drag step: the view keeps its size, the app follows the client
    await _event(t, 'clientSize', <String, Object>{'width': 1510, 'height': 1008});
    await t.pump();
    expect(seen.last, (const Size(1510, 1008), const Size(1510, 1008)));
    expect(_ProbeState.made, 1, reason: 'the app keeps its state while the size changes');
    // never past the view
    await _event(t, 'clientSize', <String, Object>{'width': 1600, 'height': 1100});
    await t.pump();
    expect(seen.last, (const Size(1536, 1024), const Size(1536, 1024)));
    // hostile values are ignored
    await _event(t, 'clientSize', <String, Object>{'width': -5, 'height': 1000000});
    await t.pump();
    expect(NativeWindow.instance.clientSize.value, isNull);
  });

  testWidgets('without a runner the app takes the whole view', (t) async {
    t.view.physicalSize = const Size(1200, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final seen = <(Size, Size)>[];
    await t.pumpWidget(LiveSize(child: _Probe(seen: seen)));
    await t.pump();
    expect(seen.last, (const Size(1200, 800), const Size(1200, 800)));
  });

  testWidgets('the resize watch sees client size steps (the view does not change)', (t) async {
    t.view.physicalSize = const Size(1536, 1024);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final w = ResizeWatch.instance..start();
    addTearDown(w.stop);
    expect(w.active.value, isFalse);
    await _event(t, 'clientSize', <String, Object>{'width': 1400, 'height': 900});
    expect(w.active.value, isTrue);
    await t.pump(ResizeWatch.settle + const Duration(milliseconds: 10));
    expect(w.active.value, isFalse);
  });
}
