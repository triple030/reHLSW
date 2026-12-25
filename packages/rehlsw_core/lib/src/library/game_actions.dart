/// The actions on a game (08-library G0f): one table for every menu and every look. Each action is one constant with
/// one handler in the app; the two menus that show them keep the names and the order of each:
/// the row menu of the Games window (08 G0) and the game menu of the Servers window (05 L28, 13 S100k).
library;

/// An action, named as the row menu of the Games window names it (08 G0).
abstract final class GameAct {
  static const String launch = 'Launch';
  static const String configure = 'Configure...';
  static const String findServers = 'Find servers';
  static const String install = 'Install Client...';
  static String update(String version) => 'Update to $version';
  static const String rename = 'Rename...';
  static const String duplicate = 'Duplicate';

  /// The program file selected in the file manager (Games window).
  static const String location = 'Open File Location';
  static const String shortcut = 'Add Desktop Shortcut';
  static const String remove = 'Remove from library';
  static const String masters = 'Master servers...';
  static const String options = 'Options...';

  /// Only in the game menu of the Servers window: which install Launch and joins start.
  static const String chooseVersion = 'Choose version...';

  /// Only in the game menu of the Servers window: the game's folder in the file manager.
  static const String folder = 'Open game folder';
}

/// The row menu of the Games window (08 G0), in its order; '' is a separator. [config]: the game has a config program
/// (G23b); [update]: a newer client.
List<String> gameActs({bool config = false, String? update}) => [
      GameAct.launch,
      if (config) GameAct.configure,
      GameAct.findServers,
      GameAct.install,
      if (update != null) GameAct.update(update),
      '',
      GameAct.rename,
      GameAct.duplicate,
      GameAct.location,
      GameAct.shortcut,
      '',
      GameAct.remove,
      '',
      GameAct.masters,
      GameAct.options,
    ];

/// The game entries of the game menu of the Servers window (05 L28), as actions in that menu's order; '' is a
/// separator. Install gives way to Update to X. [masters] false: without the master servers entry (the Games menu of
/// reHLSW Retro, 13 S100k). The label of each: [gameMenuName].
List<String> gameMenuActs({bool config = false, String? update, bool masters = true}) => [
      GameAct.launch,
      if (config) GameAct.configure,
      GameAct.chooseVersion,
      '',
      GameAct.options,
      GameAct.folder,
      GameAct.shortcut,
      '',
      if (update != null) GameAct.update(update) else GameAct.install,
      if (masters) GameAct.masters,
    ];

/// The name of an action in the game menu of the Servers window (05 L28): where that menu
/// names it another way than the Games window does.
String gameMenuName(String act) => switch (act) {
      GameAct.options => 'Game options...',
      GameAct.shortcut => 'Add desktop shortcut',
      GameAct.install => 'Install client...',
      GameAct.masters => 'Master servers...',
      _ => act,
    };
