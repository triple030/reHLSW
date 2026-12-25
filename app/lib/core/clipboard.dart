import 'package:flutter/services.dart';

/// Puts [text] on the clipboard; false when it was refused (a browser may, without a click or in a frame). The note of a
/// copy waits for the answer, so it never tells of a text that is not there.
Future<bool> copyText(String text) async {
  try {
    await Clipboard.setData(ClipboardData(text: text));
    return true;
  } on Object {
    return false;
  }
}
