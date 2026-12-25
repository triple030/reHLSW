import 'package:flutter/widgets.dart';
import 'package:rehlsw_platform/pure.dart' as plat;

/// The windows of the start (13 S40 to S45): Start window and Last.
class StartWindows {
  StartWindows(this.settings, this.saveSoon);

  final plat.Settings settings;
  final VoidCallback saveSoon;

  /// Ending the program, closing for a game launch or the start itself: the remembered windows stay (S41).
  static bool keep = false;

  /// The program hides the main window itself (start, game launch): no notice, nothing dropped.
  static bool quietHide = false;

  /// The one of the running program (null in tests and check runs).
  static StartWindows? current;

  /// What opens now: [tray] a notification area icon.
  plat.StartPlan plan({required bool tray}) =>
      plat.StartPlan.of(settings.get('app.startWindow', 'Servers'), settings.get('app.lastWindow'), tray: tray);

  /// A window of S41 opened: it goes to the end of app.lastWindow (the newest last, in front).
  void opened(String w) => _set((plat.LastWindows(settings.get('app.lastWindow'))..opened(w)).value);

  /// Windows closed for a game (S41a): their next close is not by hand.
  static final Set<String> _forGame = <String>{};
  static void closingForGame(String w) => _forGame.add(w);

  /// A window closed by hand drops out, unless [keep].
  void closedByHand(String w) {
    if (!_forGame.remove(w) && !keep) {
      _set((plat.LastWindows(settings.get('app.lastWindow'))..closedByHand(w)).value);
    }
  }

  void _set(String v) {
    if (settings.get('app.lastWindow') != v) {
      settings.set('app.lastWindow', v);
      saveSoon();
    }
  }
}

/// The steps of a plan in this app, where Servers is the main window (S45): tray actions that open the other windows in
/// order, and whether the main window goes to the notification area (S43: only the chosen windows show).
({List<String> open, bool hideMain}) startSteps(plat.StartPlan p) => (
  open: [
    for (final w in p.opens)
      ?const {'Games': 'games', 'Settings': 'settings'}[w],
  ],
  hideMain: !p.mainMenu && p.opens.isNotEmpty && !p.opens.contains('Servers'),
);

/// Marks its window as opened while it lives; its end by hand drops it from app.lastWindow (S41).
class RememberWindow extends StatefulWidget {
  const RememberWindow(this.name, {super.key, required this.child});

  final String name;
  final Widget child;

  @override
  State<RememberWindow> createState() => _RememberWindowState();
}

class _RememberWindowState extends State<RememberWindow> {
  @override
  void initState() {
    super.initState();
    StartWindows.current?.opened(widget.name);
  }

  @override
  void dispose() {
    StartWindows.current?.closedByHand(widget.name);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 13 S45f: the start hides Servers quietly; where the runner has no tray icon the window stays, counted as shown.
Future<void> hideForStart(Future<bool> Function() hide, StartWindows starts) async {
  StartWindows.quietHide = true;
  if (!await hide()) {
    StartWindows.quietHide = false;
    starts.opened('Servers');
  }
}

/// 13 S43d: what a tray click and Open reHLSW open: the Servers window, then every remembered window (S41,
/// `app.lastWindow`) in its order; the start window counts only at the start. Windows still open come to the front
/// apart from this list.
List<String> trayClickOpens(String lastWindow) => <String>[
  'servers',
  for (final w in plat.LastWindows(lastWindow).value.split(','))
    ?const {'Games': 'games', 'Settings': 'settings'}[w],
];

/// 13 S45b: the start steps, known before the first frame; a start into the tray tells the runner first ([startHidden]
/// answers once the runner has it), so the main window never shows, not even for one frame.
Future<({List<String> open, bool hideMain})> prepareStart(plat.StartPlan p, Future<void> Function() startHidden) async {
  final s = startSteps(p);
  if (s.hideMain) {
    await startHidden();
  }
  return s;
}
