import 'package:flutter/widgets.dart';
import 'package:rehlsw_platform/pure.dart' show UpdateNote;

import 'dialog_frame.dart';

/// The lines of the notes: each version, its text, a blank line between versions.
List<(String, DText)> whatsNewLines(List<UpdateNote> notes) => [
  if (notes.isEmpty) ('No notes for this version.', DText.dim),
  for (var i = 0; i < notes.length; i++) ...[
    if (i > 0) ('', DText.sec),
    (notes[i].version, DText.bold),
    for (final l in notes[i].text.split('\n').take(200)) (l, DText.sec),
  ],
];

/// What's New dialog, shown once after an update: "reHLSW was
/// updated.", the version, the notes of every version since the old one, Close.
Future<void> showWhatsNew(BuildContext context, String version, List<UpdateNote> notes) => showWindowDialog<void>(
  context,
  name: 'whats-new',
  width: 420,
  height: 330,
  title: "What's New",
  body: (ctx, close) {
    final p = Place(ctx);
    // the old coordinates count from a 20 px title bar: under the taller bar of the other looks 13 px lower (13 S100h)
    final y = p.look == null ? 13.0 : 0.0;
    return Stack(
      children: <Widget>[
        p.text(20, 34 + y, 'reHLSW was updated.', kind: DText.head, key: const ValueKey<String>('whats-new:head')),
        p.text(20, 54 + y, 'reHLSW $version', kind: DText.dim),
        p.box(20, 70 + y, 400, 270, whatsNewLines(notes), key: const ValueKey<String>('whats-new:notes')),
        p.button(320, 400, 300, 'Close', primary: true, onTap: close),
      ],
    );
  },
);
