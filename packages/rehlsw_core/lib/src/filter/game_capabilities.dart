/// Shared positive game-family capability allowlist for anti-fake filtering (Layer 2 + Layer 3).
///
/// Every unknown or newly added game defaults strictly to [GameCapability.limitsOnly]
/// (hard engine limits and structural bans only, zero synthetic-player subtraction).
library;

/// Safe detection capability tier assigned to a game key.
enum GameDetectionTier {
  /// Hard engine limits and structural bans only; strictly zero synthetic-player subtraction.
  limitsOnly,

  /// GoldSrc (Steam): multi-tick A2S, P48 signon, Q128, structural hard bans.
  goldsrcSteam,

  /// GoldSrc (WON / WON2 / Xash3D): hard limits and structural bans only, no modern A2S clock subtraction.
  goldsrcLegacy,

  /// Source engine A2S games eligible for multi-tick A2S live fake-player filtering.
  sourceA2s,

  /// Direct Counter-Strike 2 checks (SDR relays remain limitsOnly).
  source2Cs2,

  /// Quake 3 / Call of Duty family: multi-round getstatus score-drop and ping-0/999 classification.
  q3Score,

  /// Quake Live: INFO-vs-PLAYER phantom cap (never GoldSrc clock subtraction).
  quakeLive,

  /// Census-gated survival games: structural checks active, player checks shadow-only (no live A2S subtraction).
  survivalShadow,
}

/// Detection capabilities for one game key.
class GameCapability {
  const GameCapability({
    required this.tier,
    this.allowClientA2s = false,
    this.allowClientQ3 = false,
    this.allowP48 = false,
    this.allowQ128 = false,
    this.allowQuakeLiveCap = false,
    this.allowBackendPlayerCheck = false,
    this.shadowOnly = false,
  });

  final GameDetectionTier tier;
  final bool allowClientA2s;
  final bool allowClientQ3;
  final bool allowP48;
  final bool allowQ128;
  final bool allowQuakeLiveCap;
  final bool allowBackendPlayerCheck;
  final bool shadowOnly;

  static const GameCapability limitsOnly = GameCapability(tier: GameDetectionTier.limitsOnly);

  static const GameCapability goldsrcSteam = GameCapability(
    tier: GameDetectionTier.goldsrcSteam,
    allowClientA2s: true,
    allowP48: true,
    allowQ128: true,
    allowBackendPlayerCheck: true,
  );

  static const GameCapability goldsrcLegacy = GameCapability(
    tier: GameDetectionTier.goldsrcLegacy,
  );

  static const GameCapability sourceA2s = GameCapability(
    tier: GameDetectionTier.sourceA2s,
    allowClientA2s: true,
    allowBackendPlayerCheck: true,
  );

  static const GameCapability source2Cs2 = GameCapability(
    tier: GameDetectionTier.source2Cs2,
    allowClientA2s: true,
  );

  static const GameCapability q3Score = GameCapability(
    tier: GameDetectionTier.q3Score,
    allowClientQ3: true,
    allowBackendPlayerCheck: true,
  );

  static const GameCapability quakeLive = GameCapability(
    tier: GameDetectionTier.quakeLive,
    allowQuakeLiveCap: true,
  );

  static const GameCapability survivalShadow = GameCapability(
    tier: GameDetectionTier.survivalShadow,
    shadowOnly: true,
  );
}

/// Explicit policy map covering all 57 published feed game keys.
const Map<String, GameCapability> kFeedGameCapabilities = <String, GameCapability>{
  // GoldSrc (Steam)
  'counterstrike16': GameCapability.goldsrcSteam,
  'cs_cz': GameCapability.goldsrcSteam,
  'dod_13': GameCapability.goldsrcSteam,
  'halflife_steam': GameCapability.goldsrcSteam,
  'svencoop': GameCapability.goldsrcSteam,
  'tfc': GameCapability.goldsrcSteam,

  // GoldSrc (WON / WON2)
  'halflife_won': GameCapability.goldsrcLegacy,

  // Source & Source 2
  'ageofchivalry': GameCapability.sourceA2s,
  'blackmesa': GameCapability.sourceA2s,
  'counterstrike_go': GameCapability.sourceA2s,
  'counterstrike2': GameCapability.source2Cs2,
  'cs_source': GameCapability.sourceA2s,
  'dinodday': GameCapability.sourceA2s,
  'dod_source': GameCapability.sourceA2s,
  'dystopia': GameCapability.sourceA2s,
  'empires': GameCapability.sourceA2s,
  'fistfulfrags': GameCapability.sourceA2s,
  'fortressforever': GameCapability.sourceA2s,
  'garrysmod': GameCapability.sourceA2s,
  'halflife2dm': GameCapability.sourceA2s,
  'insurgency': GameCapability.sourceA2s,
  'left4dead': GameCapability.sourceA2s,
  'left4dead2': GameCapability.sourceA2s,
  'nmrih': GameCapability.sourceA2s,
  'nucleardawn': GameCapability.sourceA2s,
  'piratesvikings': GameCapability.sourceA2s,
  'synergy': GameCapability.sourceA2s,
  'teamfortress2': GameCapability.sourceA2s,
  'zombiepanic': GameCapability.sourceA2s,

  // Q3 / CoD / Quake Live
  'callofduty4': GameCapability.q3Score,
  'quake3': GameCapability.q3Score,
  'quakelive': GameCapability.quakeLive,

  // Census-gated survival (structural active, player checks shadow-only -> no live A2S subtraction)
  'arma3': GameCapability.survivalShadow,
  'hellletloose': GameCapability.survivalShadow,
  'projectzomboid': GameCapability.survivalShadow,
  'unturned': GameCapability.survivalShadow,
  'vrising': GameCapability.survivalShadow,

  // Survival / flat-uptime / non-Source A2S / zero-UDP / legacy -> strictly limitsOnly
  '7daystodie': GameCapability.limitsOnly,
  'ark_evolved': GameCapability.limitsOnly,
  'arma2': GameCapability.limitsOnly,
  'automobilista2': GameCapability.limitsOnly,
  'barotrauma': GameCapability.limitsOnly,
  'dayz': GameCapability.limitsOnly,
  'killingfloor2': GameCapability.limitsOnly,
  'mordhau': GameCapability.limitsOnly,
  'natselection2': GameCapability.limitsOnly,
  'netquake': GameCapability.limitsOnly,
  'quake2': GameCapability.limitsOnly,
  'quakeworld': GameCapability.limitsOnly,
  'redorchestra2': GameCapability.limitsOnly,
  'risingstorm2': GameCapability.limitsOnly,
  'rust': GameCapability.limitsOnly,
  'samp': GameCapability.limitsOnly,
  'spaceengineers': GameCapability.limitsOnly,
  'teeworlds': GameCapability.limitsOnly,
  'ut99': GameCapability.limitsOnly,
  'valheim': GameCapability.limitsOnly,
};

/// Explicit policy map for non-feed catalog games (client-side Q3/CoD/legacy families).
/// Only validated games with proven score-rerollers (`callofduty2`/`cod2`) stay on `q3Score`;
/// unvalidated Q3/CoD/Plutonium/IW4x titles stay strictly `limitsOnly` (native `ping == 0` and
/// `^bot\d+$` bot classification in `q3.dart` remains active independently).
const Map<String, GameCapability> kCatalogExtraCapabilities = <String, GameCapability>{
  'halflife_xash3d': GameCapability.goldsrcLegacy,
  'callofduty2': GameCapability.q3Score,
  'cod2': GameCapability.q3Score,
  'callofduty': GameCapability.limitsOnly,
  'callofduty_uo': GameCapability.limitsOnly,
  'callofduty_waw': GameCapability.limitsOnly,
  'callofduty_mw2': GameCapability.limitsOnly,
  'callofduty_mw3': GameCapability.limitsOnly,
  'callofduty_bo': GameCapability.limitsOnly,
  'callofduty_bo2': GameCapability.limitsOnly,
  'eliteforce': GameCapability.limitsOnly,
  'eliteforce2': GameCapability.limitsOnly,
  'jediacademy': GameCapability.limitsOnly,
  'jediknight2': GameCapability.limitsOnly,
  'moh_allied': GameCapability.limitsOnly,
  'nexuiz': GameCapability.limitsOnly,
  'openarena': GameCapability.limitsOnly,
  'padman': GameCapability.limitsOnly,
  'q3rally': GameCapability.limitsOnly,
  'rtcw': GameCapability.limitsOnly,
  'smokinguns': GameCapability.limitsOnly,
  'soldierfortune2': GameCapability.limitsOnly,
  'tremulous': GameCapability.limitsOnly,
  'unvanquished': GameCapability.limitsOnly,
  'urbanterror': GameCapability.limitsOnly,
  'warfork': GameCapability.limitsOnly,
  'warsow': GameCapability.limitsOnly,
  'wolfenstein_et': GameCapability.limitsOnly,
  'xonotic': GameCapability.limitsOnly,
};

/// Resolves the detection capability for [gameKey], defaulting strictly to [GameCapability.limitsOnly].
GameCapability gameCapabilityOf(String gameKey) {
  final key = gameKey.trim().toLowerCase();
  if (key.isEmpty) {
    return GameCapability.limitsOnly;
  }
  return kFeedGameCapabilities[key] ?? kCatalogExtraCapabilities[key] ?? GameCapability.limitsOnly;
}
