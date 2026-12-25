// 14 U38, U39: an update the look found is offered in the Update dialog; Update now runs the install, its lines show.
// The install itself (download, checks, swap) is the platform's, tested there; here the app's wiring to it.
import 'dart:async';
import 'dart:io' show FileSystemException;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/desktop.dart';
import 'package:rehlsw/core/env.dart' show appVersion;
import 'package:rehlsw/ui/servers/join_dialogs.dart' show updateReleasePageUrl, updateReleasesPageUrl;
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart';

class _RecordingDesktop extends StubDesktopPlatform {
  final List<String> opened = <String>[];

  @override
  void openHttpsUrl(String url) => opened.add(url);
}

const plat.UpdateInfo info = plat.UpdateInfo('0.2.0', 'https://example.org/rehlsw.exe', 1572864, 'ab');

void main() {
  testWidgets('14 U39: the offer dialog with the spec texts; Update now installs and shows its progress and failure', (t) async {
    final m = model();
    final asked = <String>[];
    m.installUpdate = (i, progress) async {
      asked.add(i.version);
      progress(plat.UpdateFlow.downloading('42'));
      progress(plat.UpdateFlow.installing);
      return plat.UpdateFlow.failed('The checksum does not match. Nothing was changed.');
    };
    await pumpApp(t, m);
    m.offerUpdate(info);
    await t.pump();
    await t.pump();
    expect(find.text('Update'), findsWidgets);
    expect(find.textContaining('reHLSW 0.2.0 is available.'), findsOneWidget);
    expect(find.textContaining('You have $appVersion. The download is 1.5 MB, checked before it is used.'), findsOneWidget);
    await t.tap(find.text('Update now'));
    await t.pump();
    await t.pump();
    expect(asked, ['0.2.0']);
    expect(m.note, 'Update failed: The checksum does not match. Nothing was changed.');
    expect(find.text('Update now'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('14 U39: Later installs nothing; a version that did not start says so (U31)', (t) async {
    final m = model();
    var installs = 0;
    m.installUpdate = (i, p) async {
      installs++;
      return null;
    };
    await pumpApp(t, m);
    m.offerUpdate(info, badBefore: true);
    await t.pump();
    await t.pump();
    expect(find.textContaining('This version did not start last time.'), findsOneWidget);
    await t.tap(find.text('Later'));
    await t.pump();
    expect(installs, 0);
    expect(find.text('Update now'), findsNothing);
    expect(m.updateOffer, isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Portable build update offer (canReplace=false) shows data/user/ hint, GitHub release link, and Close button', (t) async {
    final prevDesktop = DesktopPlatform.current;
    final desktop = _RecordingDesktop();
    DesktopPlatform.current = desktop;
    addTearDown(() => DesktopPlatform.current = prevDesktop);

    const ghInfo = plat.UpdateInfo(
      '0.2.0',
      'https://github.com/triple030/reHLSW/releases/download/v0.2.0/reHLSW-0.2.0-linux-x64.tar.gz',
      1572864,
      'ab',
    );
    final m = model();
    await pumpApp(t, m);
    m.offerUpdate(ghInfo, canReplace: false);
    await t.pump();
    await t.pump();
    expect(find.textContaining('reHLSW 0.2.0 is available.'), findsOneWidget);
    expect(find.textContaining('data/user/'), findsOneWidget);
    expect(find.text('Update now'), findsNothing);
    expect(find.text('GitHub release'), findsOneWidget);
    await t.tap(find.text('GitHub release'));
    await t.pump();
    expect(desktop.opened, <String>['https://github.com/triple030/reHLSW/releases/tag/v0.2.0']);
    await t.tap(find.text('Close'));
    await t.pump();
    expect(m.updateOffer, isNull);
    await t.pumpWidget(const SizedBox());
  });

  test('updateReleasePageUrl rewrites GitHub download URLs to tag page and falls back safely', () {
    expect(
      updateReleasePageUrl(const plat.UpdateInfo('0.5.0', 'https://github.com/triple030/reHLSW/releases/download/v0.5.0/reHLSW-0.5.0-setup.exe', 1024, 'ab')),
      'https://github.com/triple030/reHLSW/releases/tag/v0.5.0',
    );
    expect(
      updateReleasePageUrl(const plat.UpdateInfo('0.5.0', 'https://github.com/triple030/reHLSW/releases/latest/download/reHLSW.tar.gz', 1024, 'ab')),
      'https://github.com/triple030/reHLSW/releases/latest',
    );
    expect(
      updateReleasePageUrl(const plat.UpdateInfo('0.5.0', 'https://example.org/releases/0.5.0', 1024, 'ab')),
      'https://example.org/releases/0.5.0',
    );
    expect(
      updateReleasePageUrl(const plat.UpdateInfo('0.5.0', 'https://example.invalid/rehlsw.exe', 1024, 'ab')),
      updateReleasesPageUrl,
    );
    expect(
      updateReleasePageUrl(const plat.UpdateInfo('0.5.0', 'http://insecure.example/rehlsw.exe', 1024, 'ab')),
      updateReleasesPageUrl,
    );
    expect(
      updateReleasePageUrl(const plat.UpdateInfo('0.5.0', '', 1024, 'ab')),
      updateReleasesPageUrl,
    );
  });

  test('14 U22a: no second offer or install while one runs; an install that throws shows its failure', () async {
    final m = model();
    final gate = Completer<String?>();
    var installs = 0;
    m.installUpdate = (i, p) {
      installs++;
      return gate.future;
    };
    m.offerUpdate(info);
    final first = m.answerUpdate(true);
    expect(m.updating, isTrue);
    m.offerUpdate(info);
    expect(m.updateOffer, isNull, reason: 'no offer while an install runs');
    gate.complete(null);
    await first;
    expect((installs, m.updating), (1, false));
    m.installUpdate = (i, p) async => throw const FileSystemException('cannot start');
    m.offerUpdate(info);
    await m.answerUpdate(true);
    // 14 U38a: no exception text in the line
    expect(m.note, 'Update failed: The update could not be completed.');
    expect(m.updating, isFalse);
  });
}
