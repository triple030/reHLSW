import 'package:rehlsw_core/rehlsw_core.dart' show DeepLink, steamUrlRx;

import '../web/browser.dart';
import '../web/file_names.dart';
import 'desktop_platform.dart';

DesktopPlatform hostDesktop() => const WebDesktopPlatform();

/// Opens [uri] (`steam://connect/...`, `rehlsw://join/...`) with the program registered for it; false for any address these
/// programs do not take.
bool openProgramLink(String uri) {
  if (!steamUrlRx.hasMatch(uri) && DeepLink.parse(uri) == null) {
    return false;
  }
  followLink(uri);
  return true;
}

/// The desktop as a browser tab has it: links, a file chooser, downloads. No folders, no processes.
class WebDesktopPlatform extends StubDesktopPlatform {
  const WebDesktopPlatform();

  @override
  String get folderOpener => '';

  @override
  void openHttpsUrl(String url) {
    if (isSafeHttpsUrl(url)) {
      openTab(url);
    }
  }

  /// [filter] as Windows has it (`Theme files\u0000*.yml;*.res\u0000...`): its first patterns.
  @override
  Future<String?> pickOpenFile(String title, {String folder = '', String? filter}) async {
    try {
      return await pickFile(accept: acceptOf(filter));
    } on PickedTooLarge {
      throw const PickRefused(pickTooLarge);
    }
  }

  @override
  void forgetPicked(String path) => pickedFiles.remove(path);

  /// A download goes where the browser puts it: only its name is chosen here.
  @override
  Future<String?> pickSaveFile(String title, {String folder = '', String defaultName = ''}) async => defaultName;
}
