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

  test('release.yml verifies tagged commit is an ancestor of origin/main before building and signing', () {
    final buildJob = text.substring(text.indexOf('  build:'), text.indexOf('  build-linux:'));
    final linuxJob = text.substring(text.indexOf('  build-linux:'), text.indexOf('  sign-publish:'));
    final signJob = text.substring(text.indexOf('  sign-publish:'));

    for (final entry in <String, String>{'build': buildJob, 'build-linux': linuxJob, 'sign-publish': signJob}.entries) {
      expect(entry.value, contains('git fetch --no-tags --depth=50 origin +refs/heads/main:refs/remotes/origin/main'), reason: entry.key);
      expect(entry.value, contains('git merge-base --is-ancestor HEAD origin/main'), reason: entry.key);
    }
    expect(
      signJob.indexOf('git merge-base --is-ancestor HEAD origin/main'),
      lessThan(signJob.indexOf('tools/app/sign_release.py')),
    );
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

  test('SEC-01: release/NOTES.txt exists, matches current version, and parses cleanly', () {
    final notes = File('../../release/NOTES.txt');
    expect(notes.existsSync(), isTrue);
    final raw = notes.readAsStringSync().replaceAll('\r\n', '\n');
    expect(raw.trim(), isNotEmpty);
    final verSrc = File('../../app/lib/core/version.dart').readAsStringSync();
    final appVer = RegExp(r"appVersion = '([0-9]+\.[0-9]+\.[0-9]+)'").firstMatch(verSrc)!.group(1)!;
    expect(raw, startsWith('## $appVer\n'));
    expect(raw, isNot(contains('https://github.com/')));
    final parsed = ReleaseManifest.readNotes(raw);
    expect(parsed, isNotEmpty);
    expect(parsed.any((n) => n.version == appVer), isTrue);
    final metainfo = File('../../packaging/linux/io.github.triple030.reHLSW.metainfo.xml').readAsStringSync();
    expect(metainfo, contains('<release version="$appVer"'));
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

  test('release.yml creates draft release with verify-tag, draft-only cleanup, metadata checks, and generated body', () {
    final buildJob = text.substring(text.indexOf('  build:'), text.indexOf('  build-linux:'));
    final linuxJob = text.substring(text.indexOf('  build-linux:'), text.indexOf('  sign-publish:'));
    final signJob = text.substring(text.indexOf('  sign-publish:'));

    expect(buildJob, contains(r'^version:\s*([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)\s*$'));
    expect(buildJob, contains('release/NOTES.txt'));
    expect(buildJob, contains('packaging/linux/io.github.triple030.reHLSW.metainfo.xml'));

    expect(linuxJob, contains(r'^version:[[:space:]]*[0-9]+\.[0-9]+\.[0-9]+\+[0-9]+[[:space:]]*$'));
    expect(linuxJob, contains('release/NOTES.txt'));
    expect(linuxJob, contains('packaging/linux/io.github.triple030.reHLSW.metainfo.xml'));

    expect(signJob, contains(r'gh release view "$env:REF_NAME" --json isDraft'));
    expect(signJob, contains(r'if ($existing.isDraft -eq $true)'));
    expect(signJob, contains(r'gh release delete "$env:REF_NAME" --yes'));
    expect(signJob, isNot(contains('--cleanup-tag')));
    expect(signJob, contains(r'gh release create "$env:REF_NAME" --draft --verify-tag'));
    expect(signJob, contains(r'--notes-file "$env:RUNNER_TEMP\gh_release_body.md"'));
    expect(signJob, contains('### Downloads'));
    expect(signJob, contains('### Changelog'));
    expect(signJob, contains('### Checksums'));
    expect(signJob, contains("dist/release/SHA256SUMS.txt"));
    expect(signJob, contains("Join-Path (Get-Location) 'release/CHANGELOG.txt'"));
    expect(signJob, contains("Join-Path (Get-Location) 'release/NOTES.txt'"));
  });

  test('release.yml archives debug symbols for 90 days and sets compression-level 0 only on Linux uploads', () {
    final buildJob = text.substring(text.indexOf('  build:'), text.indexOf('  build-linux:'));
    final linuxJob = text.substring(text.indexOf('  build-linux:'), text.indexOf('  sign-publish:'));

    expect(buildJob, contains('name: release-win-x64-symbols'));
    expect(buildJob, contains('retention-days: 90'));
    expect(buildJob, isNot(contains('compression-level: 0')));

    expect(linuxJob, contains(r'name: release-linux-${{ matrix.arch }}-symbols'));
    expect(linuxJob, contains('retention-days: 90'));
    expect('compression-level: 0'.allMatches(linuxJob).length, 2);
  });

  test('package-repo.yml skips pages.yml on drafts, guards prereleases, and uses inputs.tag', () {
    final pkgRepo = File('../../.github/workflows/package-repo.yml').readAsStringSync().replaceAll('\r\n', '\n');
    expect(pkgRepo, contains(r'TARGET_TAG: ${{ inputs.tag }}'));
    expect(pkgRepo, isNot(contains('github.event.release')));
    expect(pkgRepo, contains('--json isPrerelease --jq .isPrerelease'));
    expect(pkgRepo, contains('gh release view "\$TARGET_TAG" --json isDraft --jq .isDraft'));
    expect(pkgRepo, contains('if [ "\$IS_DRAFT" = "true" ]; then'));
    expect(pkgRepo, contains('gh workflow run pages.yml --ref main --repo "\$GITHUB_REPO"'));
  });

  test('pages.yml deploys on published non-draft non-prerelease releases', () {
    final pages = File('../../.github/workflows/pages.yml').readAsStringSync().replaceAll('\r\n', '\n');
    expect(pages, contains('release:\n    types: [published]'));
    expect(pages, contains("if: github.event_name != 'release' || (!github.event.release.draft && !github.event.release.prerelease)"));
  });

  test('ci.yml keeps guard always-on, gates builds on run_builds, avoids cancelling main, and sets compression-level 0 only on Linux', () {
    final ci = File('../../.github/workflows/ci.yml').readAsStringSync().replaceAll('\r\n', '\n');
    expect(ci, isNot(contains('paths-ignore')));
    expect(ci, contains("cancel-in-progress: \${{ github.event_name == 'pull_request' }}"));
    final guardJob = ci.substring(ci.indexOf('  guard:'), ci.indexOf('  static:'));
    expect(guardJob, contains('outputs:\n      run_builds: \${{ steps.changes.outputs.run_builds }}'));
    expect(guardJob, contains('fetch-depth: 0'));
    expect(guardJob, contains('site/*|docs/*'));
    expect(guardJob, contains('?*.md'));

    final jobs = ['static', 'windows-build', 'windows-core', 'windows-app', 'linux-tests', 'linux-build', 'web'];
    for (var i = 0; i < jobs.length; i++) {
      final start = ci.indexOf('  ${jobs[i]}:');
      final end = i + 1 < jobs.length ? ci.indexOf('  ${jobs[i + 1]}:') : ci.indexOf('  linux-app-trial:');
      expect(start, greaterThan(0), reason: jobs[i]);
      expect(end, greaterThan(start), reason: jobs[i]);
      final section = ci.substring(start, end);
      expect(section, contains('needs: [guard]'), reason: jobs[i]);
      expect(section, contains("if: needs.guard.outputs.run_builds == 'true'"), reason: jobs[i]);
      if (jobs[i] == 'linux-build') {
        expect(section, contains('compression-level: 0'));
      } else if (jobs[i] == 'windows-build') {
        expect(section, isNot(contains('compression-level: 0')));
        expect(section, contains('--split-debug-info='));
        expect(section, contains('tools/app/package_check.py'));
      }
    }

    final trialSection = ci.substring(ci.indexOf('  linux-app-trial:'), ci.indexOf('  ci-required:'));
    expect(trialSection, contains('needs: [guard]'));
    expect(trialSection, contains("if: github.event_name == 'workflow_dispatch' && needs.guard.outputs.run_builds == 'true'"));
    expect(trialSection, contains('continue-on-error: true'));

    final staticSection = ci.substring(ci.indexOf('  static:'), ci.indexOf('  windows-build:'));
    expect(staticSection, isNot(contains('flutter build web')));

    final winAppSection = ci.substring(ci.indexOf('  windows-app:'), ci.indexOf('  linux-tests:'));
    expect(winAppSection, contains("'^test/web_.*_test\\.dart\$'"));

    final linuxTestsSection = ci.substring(ci.indexOf('  linux-tests:'), ci.indexOf('  linux-build:'));
    expect(linuxTestsSection, isNot(contains('test/web_')));
    expect(linuxTestsSection, contains('test/join_test.dart'));
    expect(linuxTestsSection, contains('test/sevenzip_and_manual_install_test.dart'));

    final reqSection = ci.substring(ci.indexOf('  ci-required:'));
    expect(reqSection, contains('name: ci / required'));
    expect(reqSection, contains('if: always()'));
    expect(reqSection, isNot(contains('linux-app-trial')));
    for (final j in ['guard', ...jobs]) {
      expect(reqSection, contains(j));
    }
  });

  test('release.yml wires REHLSW_FEED_KID and REHLSW_FEED_HMAC via ephemeral --dart-define-from-file and never in ci.yml', () {
    final buildJob = text.substring(text.indexOf('  build:'), text.indexOf('  build-linux:'));
    final linuxJob = text.substring(text.indexOf('  build-linux:'), text.indexOf('  sign-publish:'));
    final signJob = text.substring(text.indexOf('  sign-publish:'));

    for (final entry in <String, String>{'build': buildJob, 'build-linux': linuxJob}.entries) {
      expect(entry.value, contains(r'REHLSW_FEED_KID: ${{ secrets.REHLSW_FEED_KID }}'), reason: entry.key);
      expect(entry.value, contains(r'REHLSW_FEED_HMAC: ${{ secrets.REHLSW_FEED_HMAC }}'), reason: entry.key);
      expect(entry.value, contains('RUNNER_TEMP'), reason: entry.key);
      expect(entry.value, contains(r'^[a-z0-9_-]{1,16}$'), reason: entry.key);
      expect(entry.value, contains(r'^[A-Za-z0-9+/]+={0,2}$'), reason: entry.key);
      expect(entry.value, contains('32..64 bytes'), reason: entry.key);
    }
    expect(buildJob, contains('[Convert]::FromBase64String'));
    expect(buildJob, contains(r'[Convert]::ToBase64String($hmacBytes) -cne $feedHmac'));
    expect(buildJob, contains('-cnotmatch'));
    expect(buildJob, contains('-lt 32 -or'));
    expect(buildJob, contains('-gt 64'));
    expect(buildJob.indexOf('FromBase64String'), lessThan(buildJob.indexOf('tools/app/pack.ps1')));
    expect(buildJob, contains('-FeedDefinesFile'));
    expect(buildJob, contains('finally'));

    expect(linuxJob, contains('base64.b64decode(hmac_b64, validate=True)'));
    expect(linuxJob, contains('base64.b64encode(raw).decode("ascii") != hmac_b64'));
    expect(linuxJob, contains('32 <= len(raw) <= 64'));
    expect(linuxJob.indexOf('b64decode'), lessThan(linuxJob.indexOf('flutter build linux')));
    expect(linuxJob, contains('--dart-define-from-file="\$FEED_JSON"'));
    expect(linuxJob, contains('chmod 600 "\$FEED_JSON"'));
    expect(linuxJob, contains("trap 'rm -f \"\$FEED_JSON\"' EXIT"));
    expect(signJob, isNot(contains('REHLSW_FEED_KID')));
    expect(signJob, isNot(contains('REHLSW_FEED_HMAC')));

    final pack = File('../../tools/app/pack.ps1').readAsStringSync();
    expect(pack, contains('REHLSW_FEED_KID'));
    expect(pack, contains('REHLSW_FEED_HMAC'));
    expect(pack, contains('Assert-FeedDefines'));
    expect(pack, contains(r'^[a-z0-9_-]{1,16}$'));
    expect(pack, contains('[Convert]::FromBase64String'));
    expect(pack, contains(r'[Convert]::ToBase64String($raw) -cne $hmac'));
    expect(pack, contains('-lt 32 -or'));
    expect(pack, contains('-gt 64'));
    expect(pack, contains('.PSObject.Properties'));
    expect(pack, contains("-ceq 'REHLSW_FEED_KID'"));
    expect(pack, contains("-ceq 'REHLSW_FEED_HMAC'"));
    expect(pack.indexOf(r'Resolve-Path -LiteralPath $FeedDefinesFile'), lessThan(pack.indexOf('Push-Location')));
    expect(pack, contains('--dart-define-from-file=\$activeFeedDefines'));
    expect(pack, contains('feed defines file must not reside inside the Release directory'));

    final packMsix = File('../../tools/app/pack_msix.ps1').readAsStringSync();
    expect(packMsix, contains('REHLSW_FEED_KID'));
    expect(packMsix, contains('REHLSW_FEED_HMAC'));
    expect(packMsix, contains('Assert-FeedDefines'));
    expect(packMsix, contains(r'^[a-z0-9_-]{1,16}$'));
    expect(packMsix, contains('[Convert]::FromBase64String'));
    expect(packMsix, contains(r'[Convert]::ToBase64String($raw) -cne $hmac'));
    expect(packMsix, contains('-lt 32 -or'));
    expect(packMsix, contains('-gt 64'));
    expect(packMsix, contains('.PSObject.Properties'));
    expect(packMsix, contains("-ceq 'REHLSW_FEED_KID'"));
    expect(packMsix, contains("-ceq 'REHLSW_FEED_HMAC'"));
    expect(packMsix, contains('REHLSW_BUILD_DATE'));
    expect(packMsix, contains('REHLSW_BUILD_COMMIT'));
    expect(packMsix, contains('REHLSW_BUILD_ARCH=x64'));
    expect(packMsix, contains('-FeedDefinesFile requires -Build'));
    expect(packMsix, contains('feed defines file must not reside inside the Release directory'));
    expect(packMsix.indexOf(r'Resolve-Path -LiteralPath $FeedDefinesFile'), lessThan(packMsix.indexOf('Push-Location')));
    expect(packMsix, contains('--dart-define-from-file=\$activeFeedDefines'));

    final ci = File('../../.github/workflows/ci.yml').readAsStringSync();
    expect(ci, isNot(contains('REHLSW_FEED_KID')));
    expect(ci, isNot(contains('REHLSW_FEED_HMAC')));
  });
}
