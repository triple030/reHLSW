// Stands in for a game in the start check (tools/app/start_check.ps1): appends its arguments and its working folder
// as one JSON line to the file named by REHLSW_START_RECORD, then ends. No window, no network, nothing else.
// Build: dart compile exe tools/app/start_recorder.dart -o OUT.exe
import 'dart:convert';
import 'dart:io';

void main(List<String> args) {
  final out = Platform.environment['REHLSW_START_RECORD'];
  if (out == null || out.isEmpty) {
    return;
  }
  final line = jsonEncode(<String, Object?>{'exe': Platform.resolvedExecutable, 'args': args, 'cwd': Directory.current.path});
  File(out).writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
}
