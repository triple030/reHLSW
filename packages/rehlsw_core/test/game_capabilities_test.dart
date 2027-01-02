/// Unit tests for the shared 57-game positive anti-fake capability allowlist.
library;

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  group('game_capabilities positive allowlist', () {
    test('explicitly maps all 57 published feed games with exact tier assignments', () {
      expect(kFeedGameCapabilities.length, 57);

      // GoldSrc (Steam): multi-tick A2S + P48 + Q128 + backend player check.
      for (final key in const <String>[
        'counterstrike16',
        'cs_cz',
        'dod_13',
        'halflife_steam',
        'svencoop',
        'tfc',
      ]) {
        final cap = gameCapabilityOf(key);
        expect(cap.tier, GameDetectionTier.goldsrcSteam, reason: key);
        expect(cap.allowClientA2s, isTrue, reason: key);
        expect(cap.allowP48, isTrue, reason: key);
        expect(cap.allowQ128, isTrue, reason: key);
        expect(cap.allowBackendPlayerCheck, isTrue, reason: key);
        expect(FakePlayerFilter.supportsA2s('goldsrc', key), isTrue, reason: key);
      }

      // GoldSrc (WON / WON2 / Xash3D): strictly no modern A2S clock subtraction.
      for (final key in const <String>['halflife_won', 'halflife_xash3d']) {
        final cap = gameCapabilityOf(key);
        expect(cap.tier, GameDetectionTier.goldsrcLegacy, reason: key);
        expect(cap.allowClientA2s, isFalse, reason: key);
        expect(cap.allowClientQ3, isFalse, reason: key);
        expect(FakePlayerFilter.supportsA2s('goldsrc', key), isFalse, reason: key);
      }

      // Source A2S games: multi-tick A2S + backend player check, no P48/Q128.
      for (final key in const <String>[
        'cs_source',
        'teamfortress2',
        'garrysmod',
        'left4dead2',
        'counterstrike_go',
        'insurgency',
        'nmrih',
      ]) {
        final cap = gameCapabilityOf(key);
        expect(cap.tier, GameDetectionTier.sourceA2s, reason: key);
        expect(cap.allowClientA2s, isTrue, reason: key);
        expect(cap.allowP48, isFalse, reason: key);
        expect(cap.allowQ128, isFalse, reason: key);
        expect(FakePlayerFilter.supportsA2s('source', key), isTrue, reason: key);
      }

      // CS2 direct A2S allowed; SDR relays handled by transport guard.
      final cs2 = gameCapabilityOf('counterstrike2');
      expect(cs2.tier, GameDetectionTier.source2Cs2);
      expect(cs2.allowClientA2s, isTrue);

      // Validated Q3 / CoD family: Q3 score/ping classification only, never A2S.
      for (final key in const <String>['quake3', 'callofduty4', 'callofduty2', 'cod2']) {
        final cap = gameCapabilityOf(key);
        expect(cap.tier, GameDetectionTier.q3Score, reason: key);
        expect(cap.allowClientQ3, isTrue, reason: key);
        expect(cap.allowClientA2s, isFalse, reason: key);
        expect(FakePlayerFilter.supportsQ3('q3', key), isTrue, reason: key);
        expect(FakePlayerFilter.supportsA2s('source', key), isFalse, reason: key);
      }

      // Unvalidated catalog Q3 / CoD / Plutonium / IW4x games stay strictly limitsOnly.
      for (final key in const <String>[
        'callofduty',
        'callofduty_uo',
        'callofduty_waw',
        'callofduty_mw2',
        'callofduty_mw3',
        'callofduty_bo',
        'callofduty_bo2',
        'moh_allied',
        'wolfenstein_et',
        'rtcw',
        'urbanterror',
        'jediacademy',
        'jediknight2',
        'soldierfortune2',
        'openarena',
        'xonotic',
        'warsow',
        'warfork',
      ]) {
        final cap = gameCapabilityOf(key);
        expect(cap.tier, GameDetectionTier.limitsOnly, reason: key);
        expect(cap.allowClientQ3, isFalse, reason: key);
        expect(cap.allowClientA2s, isFalse, reason: key);
        expect(FakePlayerFilter.supportsQ3('q3', key), isFalse, reason: key);
      }

      // Quake Live: INFO-vs-PLAYER phantom cap only, never GoldSrc/Source clock subtraction.
      final ql = gameCapabilityOf('quakelive');
      expect(ql.tier, GameDetectionTier.quakeLive);
      expect(ql.allowQuakeLiveCap, isTrue);
      expect(ql.allowClientA2s, isFalse);
      expect(FakePlayerFilter.supportsA2s('source', 'quakelive'), isFalse);

      // Census-gated survival games: shadow-only, strictly zero client A2S subtraction.
      for (final key in const <String>['arma3', 'hellletloose', 'projectzomboid', 'unturned', 'vrising']) {
        final cap = gameCapabilityOf(key);
        expect(cap.tier, GameDetectionTier.survivalShadow, reason: key);
        expect(cap.shadowOnly, isTrue, reason: key);
        expect(cap.allowClientA2s, isFalse, reason: key);
        expect(FakePlayerFilter.supportsA2s('source', key), isFalse, reason: key);
      }

      // Flat-uptime / non-Source A2S / survival / legacy games: strictly limitsOnly.
      for (final key in const <String>[
        '7daystodie',
        'ark_evolved',
        'dayz',
        'rust',
        'valheim',
        'barotrauma',
        'mordhau',
        'spaceengineers',
        'ut99',
        'samp',
        'teeworlds',
      ]) {
        final cap = gameCapabilityOf(key);
        expect(cap.tier, GameDetectionTier.limitsOnly, reason: key);
        expect(cap.allowClientA2s, isFalse, reason: key);
        expect(cap.allowClientQ3, isFalse, reason: key);
        expect(FakePlayerFilter.supportsA2s('source', key), isFalse, reason: key);
      }
    });

    test('unknown, empty, or newly added games default strictly to limitsOnly', () {
      for (final key in const <String>['', '   ', 'brand_new_game_2027', 'unknown_a2s_mod']) {
        final cap = gameCapabilityOf(key);
        expect(cap.tier, GameDetectionTier.limitsOnly, reason: key);
        expect(cap.allowClientA2s, isFalse, reason: key);
        expect(cap.allowClientQ3, isFalse, reason: key);
        expect(cap.allowBackendPlayerCheck, isFalse, reason: key);
        expect(FakePlayerFilter.supportsA2s('source', key), isFalse, reason: key);
        expect(FakePlayerFilter.supportsQ3('q3', key), isFalse, reason: key);
      }
    });

    test('lookup normalizes case and surrounding whitespace', () {
      expect(gameCapabilityOf('  CounterStrike16  ').tier, GameDetectionTier.goldsrcSteam);
      expect(gameCapabilityOf('QUAKE3').tier, GameDetectionTier.q3Score);
      expect(gameCapabilityOf('DayZ').tier, GameDetectionTier.limitsOnly);
    });
  });
}
