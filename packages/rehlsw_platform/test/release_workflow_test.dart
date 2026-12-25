/// 14 U51: the release workflow as a text, checked without a run: the folders it names exist, the
/// checkout leaves no token behind, the signing key reaches one step only.
library;

import 'dart:convert';
import 'dart:io';

import 'package:rehlsw_platform/rehlsw_platform.dart';
import 'package:test/test.dart';

void main() {
  final file = File('../../.github/workflows/release.yml');
  final text = file.existsSync() ? file.readAsStringSync().replaceAll('\r\n', '\n') : '';

  test('14 U51 audit S-34: every package folder of the Dependencies step exists', () {
    expect(text, isNotEmpty);
    final m = RegExp(r"foreach \(\$p in ([^)]*)\)").firstMatch(text);
    expect(m, isNotNull);
    final folders = [for (final x in RegExp(r"'([^']+)'").allMatches(m!.group(1)!)) x.group(1)!];
    expect(folders, isNotEmpty);
    for (final f in folders) {
      expect(Directory('../../$f').existsSync(), isTrue, reason: '$f is named in the workflow and is not in the repository: the job stops there');
    }
  });

  test('14 U51 audit S-34: the checkout keeps no token, no step runs on a foreign pull request, the key is in one step', () {
    expect(text.contains('pull_request'), isFalse);
    final checkouts = RegExp(r'- uses: actions/checkout@[^\n]+\n((?:\s+[^\n-][^\n]*\n)*)').allMatches(text).toList();
    expect(checkouts, isNotEmpty);
    for (final checkout in checkouts) {
      expect(checkout.group(1), contains('persist-credentials: false'));
    }
    expect('secrets.REHLSW_UPDATE_KEY'.allMatches(text).length, 1, reason: 'one step holds the release key');
    // the key is an environment value of its step, never part of a command line
    final at = text.indexOf(r'${{ secrets.REHLSW_UPDATE_KEY || secrets.LB_UPDATE_KEY }}');
    final line = text.substring(text.lastIndexOf('\n', at) + 1, text.indexOf('\n', at));
    expect(line.trim(), r'REHLSW_UPDATE_KEY: ${{ secrets.REHLSW_UPDATE_KEY || secrets.LB_UPDATE_KEY }}');
    expect(text.contains('--enforce-lockfile'), isTrue, reason: 'a release builds with the locked package versions');
  });

  test('SEC-01: release.yml splits build (win+linux) and sign-publish, pins Inno Setup, and publishes update.json', () {
    expect(text, contains('build:'));
    expect(text, contains('build-linux:'));
    expect(text, contains('sign-publish:'));
    expect(text, contains('needs: [build, build-linux]'));
    expect(text, contains('environment: release'));
    expect(text, contains('contents: read'));
    expect(text, contains('contents: write'));
    expect(text, contains('choco install innosetup --version='));
    expect(text, contains('dist/release/list/update.json'));
    expect(text, contains('rehlsw-*-linux-x64.tar.gz'));
    expect(text, contains('id-token: write'));
    expect(text, contains('attestations: write'));
    expect(text, matches(RegExp(r'actions/attest-build-provenance@[0-9a-f]{40}')));
    expect(text, contains('SHA256SUMS.txt'));
    // sign-publish must NOT run subosito/flutter-action in the same job as REHLSW_UPDATE_KEY.
    final signJob = text.substring(text.indexOf('sign-publish:'));
    expect(signJob, isNot(contains('subosito/flutter-action')));
    expect(signJob, contains('tools/app/sign_release.py'));
  });

  test('all workflow actions in .github/workflows/*.yml are pinned to 40-char commit SHAs', () {
    final dir = Directory('../../.github/workflows');
    final files = dir.listSync().whereType<File>().where((f) => f.path.endsWith('.yml')).toList();
    expect(files, isNotEmpty);
    final usesRx = RegExp(r'uses:\s*([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)@([^\s#]+)');
    for (final wf in files) {
      final src = wf.readAsStringSync();
      final allUses = usesRx.allMatches(src).toList();
      expect(allUses, isNotEmpty, reason: wf.path);
      for (final m in allUses) {
        expect(m.group(2), matches(RegExp(r'^[0-9a-f]{40}$')), reason: '${wf.path}: ${m.group(0)}');
      }
    }
  });

  test('tools/app/sign_release.py signs update.json verifiable by UpdateList.read', () {
    final tmp = Directory.systemTemp.createTempSync('rehlsw_py_sign_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final setupFile = File('${tmp.path}/rehlsw-0.2.0-setup.exe')..writeAsBytesSync(<int>[1, 2, 3, 4, 5]);
    final linuxX64File = File('${tmp.path}/rehlsw-0.2.0-linux-x64.tar.gz')..writeAsBytesSync(<int>[6, 7, 8, 9]);
    final linuxArm64File = File('${tmp.path}/rehlsw-0.2.0-linux-arm64.tar.gz')..writeAsBytesSync(<int>[10, 11, 12]);
    final notesFile = File('${tmp.path}/NOTES.txt')..writeAsStringSync('## 0.2.0\nTest release note.\n');
    final outDir = '${tmp.path}/out';
    final key = newP256Key();
    final pub = p256PublicKeyBase64(key);
    final dBytes = List<int>.filled(32, 0);
    var x = key.d!;
    for (var i = 31; i >= 0; i--) {
      dBytes[i] = (x & BigInt.from(255)).toInt();
      x >>= 8;
    }
    const head = 'EC PRIVATE' ' KEY';
    final pem = '-----BEGIN $head-----\n${base64.encode(<int>[0x30, 0x31, 0x02, 0x01, 0x01, 0x04, 0x20, ...dBytes])}\n-----END $head-----';
    final py = Platform.isWindows ? 'python' : 'python3';
    final res = Process.runSync(
      py,
      <String>[
        '-I',
        '../../tools/app/sign_release.py',
        'manifest',
        '0.2.0',
        'https://github.com/triple030/reHLSW/releases/download/v0.2.0',
        outDir,
        'win-x64=${setupFile.path}',
        'linux-x64=${linuxX64File.path}',
        'linux-arm64=${linuxArm64File.path}',
        'notes=${notesFile.path}',
        'keyId=primary-2026',
      ],
      environment: <String, String>{'REHLSW_UPDATE_KEY': pem},
    );
    expect(res.exitCode, 0, reason: '${res.stdout}\n${res.stderr}');
    final text = File('$outDir/update.json').readAsStringSync();
    final payload = UpdateList.payload(text, pub, trustedKeys: <String, String>{'primary-2026': pub});
    expect(payload['until'], isA<String>());
    final until = DateTime.parse(payload['until']! as String);
    final nowUtc = DateTime.now().toUtc();
    expect(until.difference(nowUtc).inDays, inInclusiveRange(179, 181));
    final expectedSizes = <String, int>{'win-x64': 5, 'linux-x64': 4, 'linux-arm64': 3};
    for (final entry in expectedSizes.entries) {
      final info = UpdateList.read(
        text,
        current: '0.1.0',
        rid: entry.key,
        publicKey: pub,
        trustedKeys: <String, String>{'primary-2026': pub},
        lastPublished: '',
        source: UpdateSource(updateUrl: 'https://github.com/triple030/reHLSW/releases/download/v0.2.0/update.json'),
        now: nowUtc,
      );
      expect(info?.version, '0.2.0', reason: entry.key);
      expect(info?.size, entry.value, reason: entry.key);
    }
    expect(
      () => UpdateList.read(
        text,
        current: '0.1.0',
        rid: 'win-x64',
        publicKey: pub,
        trustedKeys: <String, String>{'primary-2026': pub},
        lastPublished: '',
        source: UpdateSource(updateUrl: 'https://github.com/triple030/reHLSW/releases/download/v0.2.0/update.json'),
        now: until.add(const Duration(hours: 1)),
      ),
      throwsA(isA<DataError>()),
    );
    final notes = UpdateList.notes(text, from: '0.1.0', to: '0.2.0', publicKey: pub, trustedKeys: <String, String>{'primary-2026': pub});
    expect(notes.single.text, 'Test release note.');
  });

  test('SEC-01: tools/app/pack.ps1 passes release.json dart-defines, split-debug-info, and pre-zip signing hooks', () {
    final pack = File('../../tools/app/pack.ps1').readAsStringSync();
    expect(pack, contains('--dart-define-from-file=release.json'));
    expect(pack, contains('--split-debug-info='));
    expect(pack, isNot(contains('--obfuscate')));
    expect(pack, contains('REHLSW_SIGN_CMD'));
    expect(pack, contains('/Srehlsw='));
    expect(pack.indexOf('Invoke-SignFile'), lessThan(pack.indexOf('Write-Zip \$stage')));
    final iss = File('../../tools/app/installer.iss').readAsStringSync();
    expect(iss, contains('SignedUninstaller=yes'));
    expect(iss, contains('Name: "urlprotocol"'));
    expect(text, contains('--split-debug-info='));
    expect(text, isNot(contains('--obfuscate')));
    expect(text, contains('rehlsw-*-win-x64-symbols.zip'));
    expect(text, contains('rehlsw-*-linux-x64-symbols.tar.gz'));
  });

  test('SEC-01: release/NOTES.txt exists and parses cleanly', () {
    final notes = File('../../release/NOTES.txt');
    expect(notes.existsSync(), isTrue);
    final raw = notes.readAsStringSync();
    expect(raw.trim(), isNotEmpty);
    final parsed = ReleaseManifest.readNotes(raw);
    if (RegExp(r'^## ', multiLine: true).hasMatch(raw)) {
      expect(parsed, isNotEmpty);
    }
  });

  test('SEC-01: bin/release.dart self-verifies update.json before writing', () {
    final src = File('bin/release.dart').readAsStringSync();
    expect(src, contains('UpdateList.read('));
  });

  test('release.yml packs the desktop app only, verifies shipped flags/geoip, and triggers package-repo', () {
    expect(text.contains(RegExp('rehlsw[-_]cli|--cli-bin', caseSensitive: false)), isFalse);
    expect(text, contains('bash tools/package_linux_deb.sh'));
    expect(text, contains('bash tools/package_linux_rpm.sh'));
    expect(text, contains('data/shipped/icons/flags_atlas.png'));
    expect(text, contains('data/shipped/icons/flags_atlas.json'));
    expect(text, contains('data/shipped/geo/geoip.rgeo.gz'));
    expect(text, contains('uses: ./.github/workflows/package-repo.yml'));
    final pkgRepo = File('../../.github/workflows/package-repo.yml').readAsStringSync();
    expect(pkgRepo, contains('workflow_call:'));
  });
}
