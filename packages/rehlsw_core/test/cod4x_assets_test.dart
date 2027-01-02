import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  group('CoD4X pinned asset list', () {
    test('contains exactly 7 valid SHA-256-pinned official GitHub release assets totaling 7,030,434 bytes', () {
      expect(cod4xPinnedAssets, hasLength(7));
      expect(cod4xTotalPayloadBytes, 7030434);
      expect(cod4xShimAsset.fileName, 'mss32.dll');
      expect(cod4xShimAsset.root, Cod4xAssetRoot.gameDir);
      expect(cod4xAppDataAssets, hasLength(6));

      final ids = <String>{};
      final urls = <String>{};
      final dests = <String>{};
      for (final a in cod4xPinnedAssets) {
        expect(isValidCod4xAsset(a), isTrue, reason: a.id);
        expect(ids.add(a.id), isTrue, reason: 'unique id ${a.id}');
        expect(urls.add(a.url), isTrue, reason: 'unique url ${a.url}');
        expect(dests.add('${a.root.name}:${a.relativePath.toLowerCase()}'), isTrue, reason: 'unique dest ${a.relativePath}');
        final ra = a.toReleaseAsset();
        expect(ra.hasHash, isTrue);
        expect(ra.sha256, a.sha256);
        expect(ra.size, a.size);
        expect(ra.url, startsWith('https://github.com/callofduty4x/'));
      }
    });

    test('enforces hard exclusions against core, mss, proprietary binaries, PunkBuster, and installers', () {
      for (final bad in const <String>[
        'core',
        'core.zip',
        'mss',
        'mss.zip',
        'iw3mp.exe',
        'miles32.dll',
        'pbcl.dll',
        'pbsv.dll',
        'CoD4x.21.5.Setup.exe',
        'install.cmd',
        'install.bat',
        'cod4x_21_client.zip',
        'patch_1_7.exe',
      ]) {
        expect(isForbiddenCod4xAssetName(bad), isTrue, reason: 'must forbid $bad');
      }
      expect(isForbiddenCod4xAssetName('mss32.dll'), isFalse);
      expect(isForbiddenCod4xAssetName('launcher.dll'), isFalse);
      expect(isForbiddenCod4xAssetName('cod4x_021.dll'), isFalse);
    });
  });
}
