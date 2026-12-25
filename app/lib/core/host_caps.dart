import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart' show HardwareKeyboard;

/// What the host of this build can do; the windows leave out what it cannot. All true on the desktop.
const bool hostHasGames = !kIsWeb;
const bool hostHasLan = !kIsWeb;
const bool hostHasRcon = !kIsWeb;
const bool hostHasTraceroute = !kIsWeb;

/// UDP queries: a ping of its own and live details of any server. Without them the rows of a feed are shown as they came.
const bool hostHasQueries = !kIsWeb;

/// The note of a list whose game has no feed. The model knows such a list by this text, so it never changes.
const String needsDesktopNote = 'Live UDP browsing for this game requires the desktop app.';

/// [needsDesktopNote] as the windows show it.
const String needsDesktopText = 'Live server queries require the desktop app.';

/// The same in the player and cvar tables of a server out of a feed. The part in `[[ ]]` is the link to the desktop app.
const String needsDesktopQueriesNote = 'Live server queries require the [[desktop app]].';

/// [note] as a window shows it.
String shownNote(String note) => note == needsDesktopNote ? needsDesktopText : note;

/// Folders to open, installed fonts, updates, the link registration, a stored Steam Web API key, windows of its own.
const bool hostHasDesktop = !kIsWeb;

/// A browser on macOS: Cmd is the command key there.
bool get commandIsMeta => kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;

/// Ctrl is held; in a browser on macOS Cmd counts too.
bool get commandPressed {
  final keys = HardwareKeyboard.instance;
  return keys.isControlPressed || (commandIsMeta && keys.isMetaPressed);
}
