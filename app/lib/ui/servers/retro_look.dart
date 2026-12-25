import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../../core/host_caps.dart';
import '../widgets/controls.dart' show Pointer;
import '../widgets/paint.dart' show RehlswIcon;

/// Places of the one-window Servers window (13 S100b) in a look: rows, boxes, tool bar, list, status bar. Window pixels
/// below the caption.
@immutable
class RetroPlaces {
  const RetroPlaces({
    required this.menuH,
    required this.comboX,
    required this.comboY,
    required this.addrY,
    required this.comboH,
    required this.rightGap,
    required this.gameGap,
    required this.spinW,
    required this.spinH,
    required this.toolTop,
    required this.toolW,
    required this.toolH,
    required this.toolXs,
    required this.sepXs,
    required this.tableTop,
    required this.statusH,
    required this.statusTextLeft,
    required this.statusTextRight,
    this.maxGameW = 260,
  });

  /// Height of the menu bar.
  final double menuH;

  /// Left of the boxes (right of the label column of Game and IP/Port), top of the first row and of the IP/Port row,
  /// box height.
  final double comboX, comboY, addrY, comboH;

  /// The boxes end [rightGap] from the right edge; the spin buttons stand in it.
  final double rightGap;

  /// Room between the Game box and the Server list box: the label Server list with room on both sides.
  final double gameGap;

  /// The spin buttons beside IP/Port.
  final double spinW, spinH;

  /// The tool bar: top, size of a picture button, x of each tool and of each separator (after the tools of
  /// [sepAfter]). A tool with a word ([RetroTool.label]) is as wide as its look draws it.
  final double toolTop, toolW, toolH;
  final List<double> toolXs, sepXs;

  /// The tools of the bar (13 S100b, S100j): Connect, Rcon, Quick refresh, Refresh all, Games, Server info, Preview.
  static const int toolCount = 7;

  /// A separator stands after these tools (13 S100j): Connect, Rcon, Refresh all, Games; none ends the bar.
  static const List<int> sepAfter = <int>[0, 1, 3, 4];

  /// Tools the host has nothing behind: Rcon (1). Games stays visible (muted on Web Lite).
  static const Set<int> hidden = <int>{if (!hostHasRcon) 1};

  /// The name each tool shows beside its picture in the mode Icons + text (13 S100p, 05 L0): the menus' names of the
  /// same actions (design rules T1).
  static const List<String> toolNames = <String>['Connect', 'Rcon', 'Quick refresh', 'Refresh all', 'Games', 'Server info', 'Preview'];

  /// Top of the list, height of the status bar.
  final double tableTop, statusH;

  /// The status bar's text from [statusTextLeft] to [statusTextRight] before the right edge.
  final double statusTextLeft, statusTextRight;

  /// The widest Game box.
  final double maxGameW;
}

/// The first row of the Servers window (13 S100b): the Game box at [RetroPlaces.comboX], then the label Server list at
/// [listLabelX] and the Server list box in the rest of the row.
@immutable
class RetroRow {
  const RetroRow({required this.gameW, required this.listLabelX, required this.listX, required this.listW});

  /// The row in a window part [width] wide: the Game box half the boxes' room, at most [RetroPlaces.maxGameW].
  factory RetroRow.of(RetroPlaces p, double width) {
    final comboW = math.max(60.0, width - p.rightGap - p.comboX);
    final gameW = math.min(p.maxGameW, (comboW / 2).floorToDouble());
    final listX = p.comboX + gameW + p.gameGap;
    return RetroRow(gameW: gameW, listLabelX: p.comboX + gameW + 8, listX: listX, listW: math.max(0, p.comboX + comboW - listX));
  }

  final double gameW, listLabelX, listX, listW;
}

/// One action of the tool bar (13 S100b): its id (keys `win-tool:ID`), the old picture cell, the reHLSW icon, the tip.
@immutable
class RetroTool {
  const RetroTool(this.id, this.cell, this.icon, this.tip, this.onTap, {this.toggle = false, this.checked = false, this.muted = false, this.label});

  /// The word beside the picture (13 S100p, Icons + text); null: the picture alone with [tip].
  final String? label;

  final String id;
  final int cell;
  final RehlswIcon icon;
  final String tip;
  /// Null: off, nothing to do (05 L2e).
  final VoidCallback? onTap;
  /// A switch (Rcon, Preview): [checked] while its band shows; Games while its window is open.
  final bool toggle;
  final bool checked;
  /// Muted visual style while keeping [onTap] active (desktop-only Games on Web Lite).
  final bool muted;
}

/// How the one-window Servers window draws (13 S100e): the shell ([RetroServersView]) places and acts, while a look draws the
/// parts (classic shell looks and reHLSW Retro).
abstract class RetroLook {
  const RetroLook({this.iconsOnly = false});

  /// The tool bar mode of 05 L0 and 13 S100p: the pictures alone; false: each with its name.
  final bool iconsOnly;

  /// The word of each tool in this mode ([RetroPlaces.toolNames]); null: the picture alone.
  List<String?> get toolLabels => toolLabelsFor();

  /// Tool labels for [refreshing] state (tool 3 switches between Refresh all and Stop refresh).
  List<String?> toolLabelsFor({bool refreshing = false}) {
    if (iconsOnly) {
      return List<String?>.filled(RetroPlaces.toolCount, null);
    }
    if (!refreshing) {
      return RetroPlaces.toolNames;
    }
    return <String?>[
      for (var i = 0; i < RetroPlaces.toolNames.length; i++) i == 3 ? 'Stop refresh' : RetroPlaces.toolNames[i],
    ];
  }

  /// This look in a window part [width] wide: with the pictures alone where the words of the tools do not fit.
  RetroLook fitted(BuildContext context, double width) => this;

  /// The places at the current sizes (density and text zoom under reHLSW).
  RetroPlaces places(BuildContext context, {bool refreshing = false});

  /// The caption above the menu bar: Windows tells the window frame and takes no room; reHLSW its title bar.
  Widget caption(BuildContext context, {required String title, required String version});

  /// The window's ground with the still parts: lines, the labels Game, Server list and IP/Port (at [labelRect]), grips.
  Widget ground(BuildContext context, Size size, RetroPlaces p, RetroRow row);

  /// Where the label [label] (`Game:`, `Server list:` or `IP/Port:`) stands: its text's left and width, its row's top
  /// and height.
  Rect labelRect(BuildContext context, String label, RetroPlaces p, RetroRow row);

  /// Width of the menu bar item of [label] and its rect at [x].
  Rect menuItemRect(BuildContext context, String label, double x);

  /// A menu bar item: [open] while its menu is shown.
  Widget menuItem(BuildContext context, String label, {required bool open, required Pointer state});

  /// The Server list box: the source, its game or list, the count, the drop button.
  Widget sourceBox(BuildContext context, {required String source, required String second, required String count, required Pointer state});

  /// The up and down buttons beside IP/Port ([pressed] 1 up, 2 down).
  Widget spin(BuildContext context, int pressed);

  /// A tool bar button with its tip at [at] in the window.
  Widget toolButton(BuildContext context, RetroTool tool, Offset at);

  /// The list and its bands inside the look's list box.
  Widget listWell(BuildContext context, Widget child);

  /// The status bar's ground with the panes Users, Send, Receive and the grip.
  Widget statusGround(BuildContext context, {required int users, required String send, required String receive});

  /// Room the panes take beyond their old places (a longer word of a language, a count of many digits): the notice
  /// and the count line end that much earlier, so nothing lies over a pane (design rules T1, 13 S100n).
  double statusExtra(BuildContext context, {required int users}) => 0;

  /// Text style and ink of the status bar's notice and count line.
  TextStyle statusStyle(BuildContext context);
  Color statusInk(BuildContext context);
}

/// The [RetroLook] of a window under reHLSW Retro (main.dart `Skin`); null under every other skin.
class RetroScope extends InheritedWidget {
  const RetroScope({super.key, required this.look, required super.child});

  final RetroLook look;

  static RetroLook? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<RetroScope>()?.look;

  @override
  bool updateShouldNotify(RetroScope old) => old.look != look;
}
