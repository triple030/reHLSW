// 05 L20b, L21b: files of the lists: Export history asks before it replaces a file; an import is named after the file
// without its extension and makes no list from a file with no server in it.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/servers/lists_parts.dart';
import 'package:rehlsw/ui/widgets/controls.dart' show Label;

import 'support.dart';

Uint8List bytes(String s) => Uint8List.fromList(s.codeUnits);

void main() {
  test('05 L21b: the list is named after the file without its extension, digits in it too', () {
    final m = model();
    expect(m.importBytes('party.sl33', bytes('198.51.100.10:27960\n')), '1 server imported');
    expect(m.lists.current, 'party');
    m.importBytes('night.txt', bytes('198.51.100.10:27960\n'));
    expect(m.lists.current, 'night');
  });

  test('05 L21b: a file with no server makes no list and says so', () {
    final m = model();
    final before = m.lists.names.toList();
    expect(m.importBytes('empty.txt', bytes('')), 'No servers in the file.');
    expect(m.importBytes('notes.txt', bytes('not an address!\n???\n')), 'No servers in the file, 2 lines skipped.');
    expect(m.importBytes('only.txt', bytes('# a comment\n')), 'No servers in the file.');
    expect(m.lists.names, before);
    expect(m.lists.current, before.first);
  });

  testWidgets('05 L20b: Export history asks before it replaces a file', (tester) async {
    final m = model(net: FakeNet(answers: {}));
    m.history.record('Quake 3 Arena', '198.51.100.10', 27960, 0, 'Frag Fest #1');
    await pumpApp(tester, m);
    final dir = Directory.systemTemp.createTempSync('rehlsw_hist');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}${Platform.pathSeparator}history.txt')..writeAsStringSync('old');
    showExportHistory(tester.element(find.byType(Label).first), m, ListFiles(dir.path));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey<String>('dialog-button:Export')));
    await tester.pump();
    await tester.pump();
    expect(file.readAsStringSync(), 'old', reason: 'nothing written before the answer');
    expect(find.text('history.txt exists. Replace it?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('dialog-button:Replace')));
    await tester.pump();
    await tester.pump();
    expect(file.readAsStringSync(), contains('198.51.100.10:27960'));
    await tester.pumpWidget(const SizedBox());
  });

  test('05 L20c: the suggested file name holds no character a file name cannot', () {
    expect(exportFileName('LAN: party'), 'LAN_ party.txt');
    expect(exportFileName('a<b>c"d|e?f*g'), 'a_b_c_d_e_f_g.txt');
    expect(exportFileName('Favorites'), 'Favorites.txt');
    expect(exportFileName('end. '), 'end.txt');
    expect(exportFileName('...'), 'list.txt');
  });
}
