import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

/// The shipped languages lie next to the program, none is fetched.
const bool fetchesLanguages = false;

/// True when [readFileHead] can read the first bytes of a file of [fs] without the rest.
bool readsFileHeads(plat.Fs fs) => fs is plat.IoFs;

/// The first [head] bytes of the file at [path] and its whole length; null when missing, longer than [max] or not readable.
(Uint8List, int)? readFileHead(String path, {required int max, required int head}) {
  try {
    final f = File(path);
    if (!f.existsSync()) {
      return null;
    }
    final len = f.lengthSync();
    if (len > max) {
      return null;
    }
    final raf = f.openSync();
    try {
      return (raf.readSync(len <= head ? len : head), len);
    } finally {
      raf.closeSync();
    }
  } on FileSystemException {
    return null;
  }
}

/// Display names of the languages that can be fetched, by key.
Future<Map<String, String>> fetchLanguageNames() async => const <String, String>{};

/// The text of the language file [key]; null when it cannot be had.
Future<String?> fetchLanguage(String key) async => null;
