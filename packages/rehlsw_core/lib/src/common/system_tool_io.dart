/// System programs by their full path (16 X60b).
library;

import 'dart:io';

/// A Windows system program ([name] like `reg.exe`, or below the system folder like `WindowsPowerShell\v1.0\powershell.exe`)
/// by its full path in the system folder: a bare name is looked up in the program's folder and the working folder first,
/// where a stranger's file of that name would run. The bare name on other systems or when the file is not there.
String windowsTool(String name, {Map<String, String>? environment}) {
  if (!Platform.isWindows) return name;
  final env = environment ?? Platform.environment;
  final root = env['SystemRoot'] ?? env['SYSTEMROOT'] ?? env['windir'] ?? r'C:\Windows';
  if (!RegExp(r'^[A-Za-z]:\\[^"<>|?*]{1,200}$').hasMatch(root)) return name;
  final path = '$root\\System32\\$name';
  return File(path).existsSync() ? path : name;
}
