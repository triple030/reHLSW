// Game installers and .7z archives are refused at parse and install time; downloaded and extracted binaries get MOTW.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/install.dart';
import 'package:rehlsw_core/io.dart' show lanInflate;
import 'package:rehlsw_core/rehlsw_core.dart';

import 'install_test.dart' show FakeDl, makeZip, sha;
import 'support.dart';

class _MotwRecordingFs extends MemLibFs {
  final List<(String path, String? hostUrl)> marked = <(String, String?)>[];

  @override
  void markDownloaded(String path, {String? hostUrl}) {
    marked.add((path, hostUrl));
  }
}

void main() {
  test('installer: yes is refused at manifest parse time and at install time', () async {
    const yml = '''
game: wolfenstein_et
name: ET Legacy Installer
exe: etl.exe
items:
  - name: ET Legacy setup
    url: https://www.etlegacy.com/download/file/792
    sha256: c4db041eafe5c7446145f6a53ad7b22da45960d80e5c0e1889f818e609259612
    required: yes
    installer: yes
''';
    expect(() => parseManifests(yml, 'et.yml', 'windows'), throwsA(isA<ManifestError>()));

    final m = ClientManifest()
      ..game = 'wolfenstein_et'
      ..games = const ['wolfenstein_et']
      ..name = 'Installer'
      ..exe = 'etl.exe'
      ..items.add(
        ClientItem(
          name: 'Setup',
          url: 'https://www.etlegacy.com/download/file/792',
          spec: 'url:https://www.etlegacy.com/download/file/792#${'a' * 64}',
          required: true,
          installer: true,
        ),
      );
    final plan = InstallPlan(catalog.byKey('wolfenstein_et')!, [m]);
    final fs = MemLibFs();
    final env = InstallEnv(
      fs: fs,
      library: Library(fs, '/user'),
      downloader: Downloader(FakeDl()),
      resolve: (_) async => throw const DownloadRefused('must not be called'),
      downloadDir: '/user/downloads',
      inflate: lanInflate,
      newId: () => '00000000-0000-4000-8000-000000000001',
    );
    final job = JobState();
    expect(await runInstall(plan, '/games/ETLegacy', env, job), isNull);
    expect(job.problem, contains('game installers are not supported'));
  });

  test('.7z archives are refused before download', () async {
    expect(unpackable('engine.7z'), isFalse);
    expect(unpackable('engine.zip'), isTrue);
    expect(unpackable('engine.tar.gz'), isTrue);
    expect(unpackable('engine.tar.bz2'), isTrue);
    expect(unpackable('engine.tar.xz'), isTrue);
    expect(unpackable('engine.rar'), isFalse);
    expect(unpackable('engine.tar.zst'), isFalse);

    final m = ClientManifest()
      ..game = 'quake3'
      ..games = const ['quake3']
      ..name = 'SevenZip'
      ..exe = 'q3.exe'
      ..items.add(
        ClientItem(
          name: 'SevenZip Client',
          url: 'https://files.ioquake3.org/q3.7z',
          spec: 'url:https://files.ioquake3.org/q3.7z#${'a' * 64}',
          required: true,
        ),
      );
    final plan = InstallPlan(catalog.byKey('quake3')!, [m]);
    final fs = MemLibFs();
    final dl = FakeDl();
    final env = InstallEnv(
      fs: fs,
      library: Library(fs, '/user'),
      downloader: Downloader(dl),
      resolve: (_) async => ReleaseAsset(
        url: 'https://files.ioquake3.org/q3.7z',
        size: 16,
        sha256: 'a' * 64,
        name: 'q3.7z',
      ),
      downloadDir: '/user/downloads',
      inflate: lanInflate,
      newId: () => '00000000-0000-4000-8000-000000000002',
    );
    final job = JobState();
    expect(await runInstall(plan, '/games/Q3', env, job), isNull);
    expect(job.problem, contains('cannot be unpacked'));
    expect(dl.asked, isEmpty);
  });

  test('runInstall and moveLibraryTo call markDownloaded on archives, executables, DLLs, and scripts', () async {
    final zip = makeZip([
      ('quake3e.x64.exe', const <int>[0x4D, 0x5A, 0x90, 0x00], false),
      ('SDL2.dll', const <int>[0x4D, 0x5A, 0x00, 0x00], false),
      ('launch.bat', utf8.encode('@echo off\r\n'), false),
      ('baseq3/readme.txt', utf8.encode('hello'), false),
    ]);
    const url = 'https://github.com/ec-/Quake3e/releases/download/2026-10-14/quake3e-windows-x86_64.zip';
    final yml = '''
game: quake3
name: Quake3e
exe: quake3e.x64.exe
items:
  - name: Quake3e
    url: $url
    sha256: ${sha(zip)}
    required: yes
''';
    final clients = parseManifests(yml, 'quake3.yml', 'windows');
    final plan = InstallPlan(catalog.byKey('quake3')!, clients);
    final fs = _MotwRecordingFs();
    final lib = Library(fs, '/user');
    final dl = FakeDl()..file(url, zip);
    final env = InstallEnv(
      fs: fs,
      library: lib,
      downloader: Downloader(dl),
      resolve: (_) async => ReleaseAsset(
        url: url,
        size: zip.length,
        sha256: sha(zip),
        release: '2026-10-14',
        name: 'quake3e-windows-x86_64.zip',
      ),
      downloadDir: '/user/downloads',
      inflate: lanInflate,
      newId: () => '00000000-0000-4000-8000-000000000003',
    );

    final job = JobState();
    final g = await runInstall(plan, '/games/Quake3', env, job);
    expect(job.problem, isNull, reason: job.text);
    expect(g, isNotNull);

    expect(
      fs.marked.any((e) => e.$1 == '/user/downloads/quake3-quake3e-windows-x86_64.zip' && e.$2 == url),
      isTrue,
      reason: 'downloaded archive must be marked with MOTW',
    );
    expect(
      fs.marked.any((e) => e.$1 == '/games/Quake3/quake3e.x64.exe' && e.$2 == url),
      isTrue,
      reason: 'extracted executable must be marked with MOTW',
    );
    expect(
      fs.marked.any((e) => e.$1 == '/games/Quake3/SDL2.dll' && e.$2 == url),
      isTrue,
      reason: 'extracted DLL must be marked with MOTW',
    );
    expect(
      fs.marked.any((e) => e.$1 == '/games/Quake3/launch.bat' && e.$2 == url),
      isTrue,
      reason: 'extracted script must be marked with MOTW',
    );
    expect(
      fs.marked.any((e) => e.$1.endsWith('readme.txt')),
      isFalse,
      reason: 'plain text data file does not need MOTW',
    );

    fs.marked.clear();
    final moveJob = JobState();
    expect(await moveLibraryTo(lib, '/moved', moveJob), isNull);
    expect(fs.marked.any((e) => e.$1 == '/moved/Quake3/quake3e.x64.exe'), isTrue);
    expect(fs.marked.any((e) => e.$1 == '/moved/Quake3/SDL2.dll'), isTrue);
    expect(fs.marked.any((e) => e.$1 == '/moved/Quake3/launch.bat'), isTrue);
  });
}
