// 13 S52a: a dialog window is modal to the window it came from (the runner gets its owner's view id).
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/window/native_window.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('openWindow sends modalOwner: 0 for the main window, the view id for a further window, nothing when not modal (13 S52a)', () {
    const size = Size(400, 300);
    expect(NativeWindow.openArgs(1, 'a', size, modalTo: NativeWindow.instance)['modalOwner'], 0);
    expect(NativeWindow.openArgs(1, 'b', size, modalTo: NativeWindow.view(7))['modalOwner'], 7);
    expect(NativeWindow.openArgs(1, 'c', size).containsKey('modalOwner'), isFalse);
  });
}
