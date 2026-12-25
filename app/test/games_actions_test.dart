import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/desktop.dart';
import 'package:rehlsw/core/game_actions.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

void main() {
  desktopCases();
  test('08 G0 a path that starts with a dash is never passed as an option', () {
    expect(cliPath('-h'), './-h');
    expect(cliPath('--version'), './--version');
    expect(cliPath('/home/u/Games'), '/home/u/Games');
    expect(cliPath(r'C:\Games\Q'), r'C:\Games\Q');
    expect(cliPath(''), '');
  });

  test('08 G0 Open game folder hands the folder to the opener as a path, not as an option', () async {
    final seen = <List<String>>[];
    final saved = gameActionSys;
    gameActionSys = GameActionSys(
      isDir: (p) => true,
      exists: (p) => true,
      write: (p, b) {},
      start: (exe, args) async => seen.add(args),
      desktop: () => null,
    );
    try {
      final e = LibraryEntry(id: 'a')..workingDirectory = '-evil';
      expect(await openGameFolder(e, gameActionSys), '');
      expect(seen.single, <String>['./-evil']);
    } finally {
      gameActionSys = saved;
    }
  });
}

/// The value of the key [key] in a Desktop Entry text, string escapes undone (\s \n \t \r \\); [keepUnknown]: an unknown
/// escape keeps its backslash (as GLib does), else it is an error.
String _entryValue(String file, String key, {bool keepUnknown = false}) {
  final line = file.split('\n').firstWhere((l) => l.startsWith('$key='));
  final raw = line.substring(key.length + 1);
  final out = StringBuffer();
  for (var i = 0; i < raw.length; i++) {
    final c = raw[i];
    if (c != r'\') {
      out.write(c);
      continue;
    }
    final n = i + 1 < raw.length ? raw[++i] : '';
    switch (n) {
      case 's':
        out.write(' ');
      case 'n':
        out.write('\n');
      case 't':
        out.write('\t');
      case 'r':
        out.write('\r');
      case r'\':
        out.write(r'\');
      default:
        if (!keepUnknown) {
          throw FormatException('unknown escape \\$n in $raw');
        }
        out.write('\\$n');
    }
  }
  return out.toString();
}

/// The argument vector of an Exec value by the quoting rules: arguments in double quotes, inside them \" \` \$ \\ and
/// %% only; a field code (%f, %u ...) is an error here since none is wanted.
List<String> _execArgs(String exec) {
  final args = <String>[];
  var i = 0;
  while (i < exec.length) {
    if (exec[i] == ' ') {
      i++;
      continue;
    }
    final cur = StringBuffer();
    if (exec[i] != '"') {
      throw FormatException('argument not quoted at $i in $exec');
    }
    i++;
    while (true) {
      if (i >= exec.length) {
        throw FormatException('open quote in $exec');
      }
      final c = exec[i];
      if (c == '"') {
        i++;
        break;
      }
      if (c == r'\') {
        final n = i + 1 < exec.length ? exec[i + 1] : '';
        if (!'"`\$\\'.contains(n) || n.isEmpty) {
          throw FormatException('bad escape \\$n in $exec');
        }
        cur.write(n);
        i += 2;
        continue;
      }
      if (c == '`' || c == r'$') {
        throw FormatException('unescaped $c in a quoted argument of $exec');
      }
      if (c == '%') {
        if (i + 1 < exec.length && exec[i + 1] == '%') {
          cur.write('%');
          i += 2;
          continue;
        }
        throw FormatException('field code in $exec');
      }
      cur.write(c);
      i++;
    }
    args.add(cur.toString());
  }
  return args;
}

void desktopCases() {
  test('05 L28 a game path and launch options with \$, backtick, %, quote and backslash reach the program unchanged', () {
    final args = <String>[
      r'/games/it'
          's mine/Game',
      r'$HOME',
      r'$(touch /tmp/x)',
      '`id`',
      '50%',
      '%f',
      '%%',
      r'say "hi"',
      r'a\b',
      r'\\server\share',
      r'trailing\',
      r'\"',
      '+connect 1.2.3.4:27015',
    ];
    final spec = args.first;
    final exec = desktopExecLine(spec, args.skip(1).toList());
    final file = String.fromCharCodes(desktopShortcut(name: 'G', exec: exec, workDir: r'/games/a\b'));
    for (final keep in <bool>[false, true]) {
      expect(_execArgs(_entryValue(file, 'Exec', keepUnknown: keep)), args, reason: keep ? 'lenient reader' : 'strict reader');
    }
    expect(_entryValue(file, 'Path'), r'/games/a\b');
  });
}
