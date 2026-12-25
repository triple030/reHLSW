import '../common/errors.dart';

/// When the program looks for updates and what it says (14 U37 to U39).
abstract final class UpdateFlow {
  static const Duration firstLook = Duration(seconds: 20), between = Duration(hours: 20);

  /// The automatic look (U37): update.auto not 0, the last look 20 h or more ago (or unreadable), no game runs,
  /// the program can replace itself, no look running.
  static bool autoLook({
    required String updateAuto,
    required String lastCheck,
    required DateTime now,
    required bool gameRunning,
    required bool canReplace,
    required bool looking,
  }) {
    if (updateAuto == '0' || gameRunning || !canReplace || looking) return false;
    final last = DateTime.tryParse(lastCheck);
    // U37a: a last look after now (the clock jumped) counts as no look
    return last == null || last.toUtc().isAfter(now.toUtc()) || now.toUtc().difference(last.toUtc()) >= between;
  }

  static String upToDate(String version) => 'reHLSW $version is up to date.';
  static const String noSource = 'No update source is set.';
  static String lookFailed(String reason) => 'Could not look for updates: $reason';
  static const String title = 'Update';
  static String available(String v) => 'reHLSW $v is available.';
  static String youHave(String current, String size) => 'You have $current. The download is $size, checked before it is used.';
  static const List<String> buttons = ['Update now', 'Later'];
  static const String badVersionLine = 'This version did not start last time.';
  static const String folderProgram =
      'Download the update from the release page. Portable builds: keep your data/user/ folder (and data/usergames/ or data/games_user.yml if present) when replacing the app folder.';
  static String downloading(String percent) => 'Downloading $percent%';
  static String percent(double f) => '${(f * 100).floor().clamp(0, 100)}';
  static const String installing = 'Installing ...';
  static const String installRuns = 'An update is being installed already.';
  static String failed(String reason) => 'Update failed: $reason';

  static const String unreachable = 'The update server could not be reached.', notDone = 'The update could not be completed.';

  /// U38a: the text of an error of the program's own (a sentence), else [plain]: never `SocketException: ...`.
  static String reasonOf(Object e, String plain) => e is DataError || e is LookError || e is FsError ? '$e' : plain;

  static String sizeText(int bytes) {
    if (bytes >= 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '$bytes bytes';
  }

}
