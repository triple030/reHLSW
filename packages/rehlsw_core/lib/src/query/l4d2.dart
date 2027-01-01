/// Left 4 Dead 2 campaign/chapter metadata, mode extraction, VTF lookup, and official Valve server matching.
library;

import 'dart:convert' show utf8;

import '../catalog/game_def.dart';
import '../common/bytes.dart' show utf8Of;
import '../common/text.dart' show stripRichTextTags;
import '../masters/lists.dart' show unmap, v4Bytes;
import 'hll.dart';

/// Official Left 4 Dead 2 campaign chapter entry.
class L4d2MapInfo {
  const L4d2MapInfo({
    required this.map,
    required this.campaign,
    required this.chapter,
    required this.total,
    required this.chapterTitle,
    required this.vtfName,
    required this.campaignId,
  });

  final String map;
  final String campaign;
  final int chapter;
  final int total;
  final String chapterTitle;
  final String vtfName;
  final String campaignId;

  /// Compact user-facing campaign + chapter label (e.g. `Dark Carnival 1/5`, or `The Last Stand` for single maps).
  String get label => total > 1 ? '$campaign $chapter/$total' : campaign;
}

/// All 14 official Left 4 Dead 2 campaigns (57 chapter BSPs `c1m1_hotel`..`c14m2_lighthouse`).
const Map<String, L4d2MapInfo> l4d2OfficialMaps = <String, L4d2MapInfo>{
  // C1: Dead Center (4)
  'c1m1_hotel': L4d2MapInfo(
    map: 'c1m1_hotel',
    campaign: 'Dead Center',
    chapter: 1,
    total: 4,
    chapterTitle: 'Hotel',
    vtfName: 'c1m1_hotel',
    campaignId: 'c1',
  ),
  'c1m2_streets': L4d2MapInfo(
    map: 'c1m2_streets',
    campaign: 'Dead Center',
    chapter: 2,
    total: 4,
    chapterTitle: 'Streets',
    vtfName: 'c1m2_streets',
    campaignId: 'c1',
  ),
  'c1m3_mall': L4d2MapInfo(
    map: 'c1m3_mall',
    campaign: 'Dead Center',
    chapter: 3,
    total: 4,
    chapterTitle: 'Mall',
    vtfName: 'c1m3_mall',
    campaignId: 'c1',
  ),
  'c1m4_atrium': L4d2MapInfo(
    map: 'c1m4_atrium',
    campaign: 'Dead Center',
    chapter: 4,
    total: 4,
    chapterTitle: 'Atrium',
    vtfName: 'c1m4_atrium',
    campaignId: 'c1',
  ),

  // C2: Dark Carnival (5)
  'c2m1_highway': L4d2MapInfo(
    map: 'c2m1_highway',
    campaign: 'Dark Carnival',
    chapter: 1,
    total: 5,
    chapterTitle: 'Highway',
    vtfName: 'c2m1_highway',
    campaignId: 'c2',
  ),
  'c2m2_fairgrounds': L4d2MapInfo(
    map: 'c2m2_fairgrounds',
    campaign: 'Dark Carnival',
    chapter: 2,
    total: 5,
    chapterTitle: 'Fairground',
    vtfName: 'c2m2_fairgrounds',
    campaignId: 'c2',
  ),
  'c2m3_coaster': L4d2MapInfo(
    map: 'c2m3_coaster',
    campaign: 'Dark Carnival',
    chapter: 3,
    total: 5,
    chapterTitle: 'Coaster',
    vtfName: 'c2m3_coaster',
    campaignId: 'c2',
  ),
  'c2m4_barns': L4d2MapInfo(
    map: 'c2m4_barns',
    campaign: 'Dark Carnival',
    chapter: 4,
    total: 5,
    chapterTitle: 'Barns',
    vtfName: 'c2m4_barns',
    campaignId: 'c2',
  ),
  'c2m5_concert': L4d2MapInfo(
    map: 'c2m5_concert',
    campaign: 'Dark Carnival',
    chapter: 5,
    total: 5,
    chapterTitle: 'Concert',
    vtfName: 'c2m5_concert',
    campaignId: 'c2',
  ),

  // C3: Swamp Fever (4)
  'c3m1_plankcountry': L4d2MapInfo(
    map: 'c3m1_plankcountry',
    campaign: 'Swamp Fever',
    chapter: 1,
    total: 4,
    chapterTitle: 'Plank Country',
    vtfName: 'c3m1_plankcountry',
    campaignId: 'c3',
  ),
  'c3m2_swamp': L4d2MapInfo(
    map: 'c3m2_swamp',
    campaign: 'Swamp Fever',
    chapter: 2,
    total: 4,
    chapterTitle: 'Swamp',
    vtfName: 'c3m2_swamp',
    campaignId: 'c3',
  ),
  'c3m3_shantytown': L4d2MapInfo(
    map: 'c3m3_shantytown',
    campaign: 'Swamp Fever',
    chapter: 3,
    total: 4,
    chapterTitle: 'Shanty Town',
    vtfName: 'c3m3_shantytown',
    campaignId: 'c3',
  ),
  'c3m4_plantation': L4d2MapInfo(
    map: 'c3m4_plantation',
    campaign: 'Swamp Fever',
    chapter: 4,
    total: 4,
    chapterTitle: 'Plantation',
    vtfName: 'c3m4_plantation',
    campaignId: 'c3',
  ),

  // C4: Hard Rain (5)
  'c4m1_milltown_a': L4d2MapInfo(
    map: 'c4m1_milltown_a',
    campaign: 'Hard Rain',
    chapter: 1,
    total: 5,
    chapterTitle: 'Milltown',
    vtfName: 'c4m1_milltown_a',
    campaignId: 'c4',
  ),
  'c4m2_sugarmill_a': L4d2MapInfo(
    map: 'c4m2_sugarmill_a',
    campaign: 'Hard Rain',
    chapter: 2,
    total: 5,
    chapterTitle: 'Sugar Mill',
    vtfName: 'c4m2_sugarmill_a',
    campaignId: 'c4',
  ),
  'c4m3_sugarmill_b': L4d2MapInfo(
    map: 'c4m3_sugarmill_b',
    campaign: 'Hard Rain',
    chapter: 3,
    total: 5,
    chapterTitle: 'Mill Escape',
    vtfName: 'c4m3_sugarmill_b',
    campaignId: 'c4',
  ),
  'c4m4_milltown_b': L4d2MapInfo(
    map: 'c4m4_milltown_b',
    campaign: 'Hard Rain',
    chapter: 4,
    total: 5,
    chapterTitle: 'Return to Town',
    vtfName: 'c4m4_milltown_b',
    campaignId: 'c4',
  ),
  'c4m5_milltown_escape': L4d2MapInfo(
    map: 'c4m5_milltown_escape',
    campaign: 'Hard Rain',
    chapter: 5,
    total: 5,
    chapterTitle: 'Town Escape',
    vtfName: 'c4m5_milltown_escape',
    campaignId: 'c4',
  ),

  // C5: The Parish (5)
  'c5m1_waterfront': L4d2MapInfo(
    map: 'c5m1_waterfront',
    campaign: 'The Parish',
    chapter: 1,
    total: 5,
    chapterTitle: 'Waterfront',
    vtfName: 'c5m1_waterfront',
    campaignId: 'c5',
  ),
  'c5m2_park': L4d2MapInfo(
    map: 'c5m2_park',
    campaign: 'The Parish',
    chapter: 2,
    total: 5,
    chapterTitle: 'Park',
    vtfName: 'c5m2_park',
    campaignId: 'c5',
  ),
  'c5m3_cemetery': L4d2MapInfo(
    map: 'c5m3_cemetery',
    campaign: 'The Parish',
    chapter: 3,
    total: 5,
    chapterTitle: 'Cemetery',
    vtfName: 'c5m3_cemetery',
    campaignId: 'c5',
  ),
  'c5m4_quarter': L4d2MapInfo(
    map: 'c5m4_quarter',
    campaign: 'The Parish',
    chapter: 4,
    total: 5,
    chapterTitle: 'Quarter',
    vtfName: 'c5m4_quarter',
    campaignId: 'c5',
  ),
  'c5m5_bridge': L4d2MapInfo(
    map: 'c5m5_bridge',
    campaign: 'The Parish',
    chapter: 5,
    total: 5,
    chapterTitle: 'Bridge',
    vtfName: 'c5m5_bridge',
    campaignId: 'c5',
  ),

  // C6: The Passing (3)
  'c6m1_riverbank': L4d2MapInfo(
    map: 'c6m1_riverbank',
    campaign: 'The Passing',
    chapter: 1,
    total: 3,
    chapterTitle: 'Riverbank',
    vtfName: 'c6m1_riverbank',
    campaignId: 'c6',
  ),
  'c6m2_bedlam': L4d2MapInfo(
    map: 'c6m2_bedlam',
    campaign: 'The Passing',
    chapter: 2,
    total: 3,
    chapterTitle: 'Underground',
    vtfName: 'c6m2_bedlam',
    campaignId: 'c6',
  ),
  'c6m3_port': L4d2MapInfo(
    map: 'c6m3_port',
    campaign: 'The Passing',
    chapter: 3,
    total: 3,
    chapterTitle: 'Port',
    vtfName: 'c6m3_port',
    campaignId: 'c6',
  ),

  // C7: The Sacrifice (3) - VTF names use l4d_river01..03
  'c7m1_docks': L4d2MapInfo(
    map: 'c7m1_docks',
    campaign: 'The Sacrifice',
    chapter: 1,
    total: 3,
    chapterTitle: 'Docks',
    vtfName: 'l4d_river01_docks',
    campaignId: 'c7',
  ),
  'c7m2_barge': L4d2MapInfo(
    map: 'c7m2_barge',
    campaign: 'The Sacrifice',
    chapter: 2,
    total: 3,
    chapterTitle: 'Barge',
    vtfName: 'l4d_river02_barge',
    campaignId: 'c7',
  ),
  'c7m3_port': L4d2MapInfo(
    map: 'c7m3_port',
    campaign: 'The Sacrifice',
    chapter: 3,
    total: 3,
    chapterTitle: 'Port',
    vtfName: 'l4d_river03_port',
    campaignId: 'c7',
  ),

  // C8: No Mercy (5) - VTF names use l4d_hospital01..05
  'c8m1_apartment': L4d2MapInfo(
    map: 'c8m1_apartment',
    campaign: 'No Mercy',
    chapter: 1,
    total: 5,
    chapterTitle: 'The Apartments',
    vtfName: 'l4d_hospital01_apartment',
    campaignId: 'c8',
  ),
  'c8m2_subway': L4d2MapInfo(
    map: 'c8m2_subway',
    campaign: 'No Mercy',
    chapter: 2,
    total: 5,
    chapterTitle: 'The Subway',
    vtfName: 'l4d_hospital02_subway',
    campaignId: 'c8',
  ),
  'c8m3_sewers': L4d2MapInfo(
    map: 'c8m3_sewers',
    campaign: 'No Mercy',
    chapter: 3,
    total: 5,
    chapterTitle: 'The Sewer',
    vtfName: 'l4d_hospital03_sewers',
    campaignId: 'c8',
  ),
  'c8m4_interior': L4d2MapInfo(
    map: 'c8m4_interior',
    campaign: 'No Mercy',
    chapter: 4,
    total: 5,
    chapterTitle: 'The Hospital',
    vtfName: 'l4d_hospital04_interior',
    campaignId: 'c8',
  ),
  'c8m5_rooftop': L4d2MapInfo(
    map: 'c8m5_rooftop',
    campaign: 'No Mercy',
    chapter: 5,
    total: 5,
    chapterTitle: 'Rooftop Finale',
    vtfName: 'l4d_hospital05_rooftop',
    campaignId: 'c8',
  ),

  // C9: Crash Course (2)
  'c9m1_alleys': L4d2MapInfo(
    map: 'c9m1_alleys',
    campaign: 'Crash Course',
    chapter: 1,
    total: 2,
    chapterTitle: 'The Alleys',
    vtfName: 'c9m1_alleys',
    campaignId: 'c9',
  ),
  'c9m2_lots': L4d2MapInfo(
    map: 'c9m2_lots',
    campaign: 'Crash Course',
    chapter: 2,
    total: 2,
    chapterTitle: 'The Truck Depot Finale',
    vtfName: 'c9m2_lots',
    campaignId: 'c9',
  ),

  // C10: Death Toll (5)
  'c10m1_caves': L4d2MapInfo(
    map: 'c10m1_caves',
    campaign: 'Death Toll',
    chapter: 1,
    total: 5,
    chapterTitle: 'The Turnpike',
    vtfName: 'c10m1_caves',
    campaignId: 'c10',
  ),
  'c10m2_drainage': L4d2MapInfo(
    map: 'c10m2_drainage',
    campaign: 'Death Toll',
    chapter: 2,
    total: 5,
    chapterTitle: 'The Drains',
    vtfName: 'c10m2_drainage',
    campaignId: 'c10',
  ),
  'c10m3_ranchhouse': L4d2MapInfo(
    map: 'c10m3_ranchhouse',
    campaign: 'Death Toll',
    chapter: 3,
    total: 5,
    chapterTitle: 'The Church',
    vtfName: 'c10m3_ranchhouse',
    campaignId: 'c10',
  ),
  'c10m4_mainstreet': L4d2MapInfo(
    map: 'c10m4_mainstreet',
    campaign: 'Death Toll',
    chapter: 4,
    total: 5,
    chapterTitle: 'The Town',
    vtfName: 'c10m4_mainstreet',
    campaignId: 'c10',
  ),
  'c10m5_houseboat': L4d2MapInfo(
    map: 'c10m5_houseboat',
    campaign: 'Death Toll',
    chapter: 5,
    total: 5,
    chapterTitle: 'Boathouse Finale',
    vtfName: 'c10m5_houseboat',
    campaignId: 'c10',
  ),

  // C11: Dead Air (5)
  'c11m1_greenhouse': L4d2MapInfo(
    map: 'c11m1_greenhouse',
    campaign: 'Dead Air',
    chapter: 1,
    total: 5,
    chapterTitle: 'The Greenhouse',
    vtfName: 'c11m1_greenhouse',
    campaignId: 'c11',
  ),
  'c11m2_offices': L4d2MapInfo(
    map: 'c11m2_offices',
    campaign: 'Dead Air',
    chapter: 2,
    total: 5,
    chapterTitle: 'The Crane',
    vtfName: 'c11m2_offices',
    campaignId: 'c11',
  ),
  'c11m3_garage': L4d2MapInfo(
    map: 'c11m3_garage',
    campaign: 'Dead Air',
    chapter: 3,
    total: 5,
    chapterTitle: 'The Construction Site',
    vtfName: 'c11m3_garage',
    campaignId: 'c11',
  ),
  'c11m4_terminal': L4d2MapInfo(
    map: 'c11m4_terminal',
    campaign: 'Dead Air',
    chapter: 4,
    total: 5,
    chapterTitle: 'The Terminal',
    vtfName: 'c11m4_terminal',
    campaignId: 'c11',
  ),
  'c11m5_runway': L4d2MapInfo(
    map: 'c11m5_runway',
    campaign: 'Dead Air',
    chapter: 5,
    total: 5,
    chapterTitle: 'Runway Finale',
    vtfName: 'c11m5_runway',
    campaignId: 'c11',
  ),

  // C12: Blood Harvest (5)
  'c12m1_hilltop': L4d2MapInfo(
    map: 'c12m1_hilltop',
    campaign: 'Blood Harvest',
    chapter: 1,
    total: 5,
    chapterTitle: 'The Woods',
    vtfName: 'c12m1_hilltop',
    campaignId: 'c12',
  ),
  'c12m2_traintunnel': L4d2MapInfo(
    map: 'c12m2_traintunnel',
    campaign: 'Blood Harvest',
    chapter: 2,
    total: 5,
    chapterTitle: 'The Tunnel',
    vtfName: 'c12m2_traintunnel',
    campaignId: 'c12',
  ),
  'c12m3_bridge': L4d2MapInfo(
    map: 'c12m3_bridge',
    campaign: 'Blood Harvest',
    chapter: 3,
    total: 5,
    chapterTitle: 'The Bridge',
    vtfName: 'c12m3_bridge',
    campaignId: 'c12',
  ),
  'c12m4_barn': L4d2MapInfo(
    map: 'c12m4_barn',
    campaign: 'Blood Harvest',
    chapter: 4,
    total: 5,
    chapterTitle: 'The Train Station',
    vtfName: 'c12m4_barn',
    campaignId: 'c12',
  ),
  'c12m5_cornfield': L4d2MapInfo(
    map: 'c12m5_cornfield',
    campaign: 'Blood Harvest',
    chapter: 5,
    total: 5,
    chapterTitle: 'Farmhouse Finale',
    vtfName: 'c12m5_cornfield',
    campaignId: 'c12',
  ),

  // C13: Cold Stream (4)
  'c13m1_alpinecreek': L4d2MapInfo(
    map: 'c13m1_alpinecreek',
    campaign: 'Cold Stream',
    chapter: 1,
    total: 4,
    chapterTitle: 'Alpine Creek',
    vtfName: 'c13m1_alpinecreek',
    campaignId: 'c13',
  ),
  'c13m2_southpinestream': L4d2MapInfo(
    map: 'c13m2_southpinestream',
    campaign: 'Cold Stream',
    chapter: 2,
    total: 4,
    chapterTitle: 'South Pine Stream',
    vtfName: 'c13m2_southpinestream',
    campaignId: 'c13',
  ),
  'c13m3_memorialbridge': L4d2MapInfo(
    map: 'c13m3_memorialbridge',
    campaign: 'Cold Stream',
    chapter: 3,
    total: 4,
    chapterTitle: 'Memorial Bridge',
    vtfName: 'c13m3_memorialbridge',
    campaignId: 'c13',
  ),
  'c13m4_cutthroatcreek': L4d2MapInfo(
    map: 'c13m4_cutthroatcreek',
    campaign: 'Cold Stream',
    chapter: 4,
    total: 4,
    chapterTitle: 'Cut-throat Creek',
    vtfName: 'c13m4_cutthroatcreek',
    campaignId: 'c13',
  ),

  // C14: The Last Stand (2)
  'c14m1_junkyard': L4d2MapInfo(
    map: 'c14m1_junkyard',
    campaign: 'The Last Stand',
    chapter: 1,
    total: 2,
    chapterTitle: 'The Junkyard',
    vtfName: 'c14m1_junkyard',
    campaignId: 'c14',
  ),
  'c14m2_lighthouse': L4d2MapInfo(
    map: 'c14m2_lighthouse',
    campaign: 'The Last Stand',
    chapter: 2,
    total: 2,
    chapterTitle: 'Lighthouse Finale',
    vtfName: 'c14m2_lighthouse',
    campaignId: 'c14',
  ),
};

/// Official Left 4 Dead 1 campaign and survival maps (`l4d_*`; `l4d_vs_*` resolves via [l4d1MapInfo]).
const Map<String, L4d2MapInfo> l4d1OfficialMaps = <String, L4d2MapInfo>{
  // No Mercy (5)
  'l4d_hospital01_apartment': L4d2MapInfo(
    map: 'l4d_hospital01_apartment',
    campaign: 'No Mercy',
    chapter: 1,
    total: 5,
    chapterTitle: 'The Apartments',
    vtfName: 'l4d_hospital01_apartment',
    campaignId: 'l4d_hospital',
  ),
  'l4d_hospital02_subway': L4d2MapInfo(
    map: 'l4d_hospital02_subway',
    campaign: 'No Mercy',
    chapter: 2,
    total: 5,
    chapterTitle: 'The Subway',
    vtfName: 'l4d_hospital02_subway',
    campaignId: 'l4d_hospital',
  ),
  'l4d_hospital03_sewers': L4d2MapInfo(
    map: 'l4d_hospital03_sewers',
    campaign: 'No Mercy',
    chapter: 3,
    total: 5,
    chapterTitle: 'The Sewer',
    vtfName: 'l4d_hospital03_sewers',
    campaignId: 'l4d_hospital',
  ),
  'l4d_hospital04_interior': L4d2MapInfo(
    map: 'l4d_hospital04_interior',
    campaign: 'No Mercy',
    chapter: 4,
    total: 5,
    chapterTitle: 'The Hospital',
    vtfName: 'l4d_hospital04_interior',
    campaignId: 'l4d_hospital',
  ),
  'l4d_hospital05_rooftop': L4d2MapInfo(
    map: 'l4d_hospital05_rooftop',
    campaign: 'No Mercy',
    chapter: 5,
    total: 5,
    chapterTitle: 'Rooftop Finale',
    vtfName: 'l4d_hospital05_rooftop',
    campaignId: 'l4d_hospital',
  ),

  // Crash Course (2)
  'l4d_garage01_alleys': L4d2MapInfo(
    map: 'l4d_garage01_alleys',
    campaign: 'Crash Course',
    chapter: 1,
    total: 2,
    chapterTitle: 'The Alleys',
    vtfName: 'l4d_garage01_alleys',
    campaignId: 'l4d_garage',
  ),
  'l4d_garage02_lots': L4d2MapInfo(
    map: 'l4d_garage02_lots',
    campaign: 'Crash Course',
    chapter: 2,
    total: 2,
    chapterTitle: 'The Truck Depot Finale',
    vtfName: 'l4d_garage02_lots',
    campaignId: 'l4d_garage',
  ),

  // Death Toll (5)
  'l4d_smalltown01_caves': L4d2MapInfo(
    map: 'l4d_smalltown01_caves',
    campaign: 'Death Toll',
    chapter: 1,
    total: 5,
    chapterTitle: 'The Turnpike',
    vtfName: 'l4d_smalltown01_caves',
    campaignId: 'l4d_smalltown',
  ),
  'l4d_smalltown02_drainage': L4d2MapInfo(
    map: 'l4d_smalltown02_drainage',
    campaign: 'Death Toll',
    chapter: 2,
    total: 5,
    chapterTitle: 'The Drains',
    vtfName: 'l4d_smalltown02_drainage',
    campaignId: 'l4d_smalltown',
  ),
  'l4d_smalltown03_ranchhouse': L4d2MapInfo(
    map: 'l4d_smalltown03_ranchhouse',
    campaign: 'Death Toll',
    chapter: 3,
    total: 5,
    chapterTitle: 'The Church',
    vtfName: 'l4d_smalltown03_ranchhouse',
    campaignId: 'l4d_smalltown',
  ),
  'l4d_smalltown04_mainstreet': L4d2MapInfo(
    map: 'l4d_smalltown04_mainstreet',
    campaign: 'Death Toll',
    chapter: 4,
    total: 5,
    chapterTitle: 'The Town',
    vtfName: 'l4d_smalltown04_mainstreet',
    campaignId: 'l4d_smalltown',
  ),
  'l4d_smalltown05_houseboat': L4d2MapInfo(
    map: 'l4d_smalltown05_houseboat',
    campaign: 'Death Toll',
    chapter: 5,
    total: 5,
    chapterTitle: 'Boathouse Finale',
    vtfName: 'l4d_smalltown05_houseboat',
    campaignId: 'l4d_smalltown',
  ),

  // Dead Air (5)
  'l4d_airport01_greenhouse': L4d2MapInfo(
    map: 'l4d_airport01_greenhouse',
    campaign: 'Dead Air',
    chapter: 1,
    total: 5,
    chapterTitle: 'The Greenhouse',
    vtfName: 'l4d_airport01_greenhouse',
    campaignId: 'l4d_airport',
  ),
  'l4d_airport02_offices': L4d2MapInfo(
    map: 'l4d_airport02_offices',
    campaign: 'Dead Air',
    chapter: 2,
    total: 5,
    chapterTitle: 'The Crane',
    vtfName: 'l4d_airport02_offices',
    campaignId: 'l4d_airport',
  ),
  'l4d_airport03_garage': L4d2MapInfo(
    map: 'l4d_airport03_garage',
    campaign: 'Dead Air',
    chapter: 3,
    total: 5,
    chapterTitle: 'The Construction Site',
    vtfName: 'l4d_airport03_garage',
    campaignId: 'l4d_airport',
  ),
  'l4d_airport04_terminal': L4d2MapInfo(
    map: 'l4d_airport04_terminal',
    campaign: 'Dead Air',
    chapter: 4,
    total: 5,
    chapterTitle: 'The Terminal',
    vtfName: 'l4d_airport04_terminal',
    campaignId: 'l4d_airport',
  ),
  'l4d_airport05_runway': L4d2MapInfo(
    map: 'l4d_airport05_runway',
    campaign: 'Dead Air',
    chapter: 5,
    total: 5,
    chapterTitle: 'Runway Finale',
    vtfName: 'l4d_airport05_runway',
    campaignId: 'l4d_airport',
  ),

  // Blood Harvest (5)
  'l4d_farm01_hilltop': L4d2MapInfo(
    map: 'l4d_farm01_hilltop',
    campaign: 'Blood Harvest',
    chapter: 1,
    total: 5,
    chapterTitle: 'The Woods',
    vtfName: 'l4d_farm01_hilltop',
    campaignId: 'l4d_farm',
  ),
  'l4d_farm02_traintunnel': L4d2MapInfo(
    map: 'l4d_farm02_traintunnel',
    campaign: 'Blood Harvest',
    chapter: 2,
    total: 5,
    chapterTitle: 'The Tunnel',
    vtfName: 'l4d_farm02_traintunnel',
    campaignId: 'l4d_farm',
  ),
  'l4d_farm03_bridge': L4d2MapInfo(
    map: 'l4d_farm03_bridge',
    campaign: 'Blood Harvest',
    chapter: 3,
    total: 5,
    chapterTitle: 'The Bridge',
    vtfName: 'l4d_farm03_bridge',
    campaignId: 'l4d_farm',
  ),
  'l4d_farm04_barn': L4d2MapInfo(
    map: 'l4d_farm04_barn',
    campaign: 'Blood Harvest',
    chapter: 4,
    total: 5,
    chapterTitle: 'The Train Station',
    vtfName: 'l4d_farm04_barn',
    campaignId: 'l4d_farm',
  ),
  'l4d_farm05_cornfield': L4d2MapInfo(
    map: 'l4d_farm05_cornfield',
    campaign: 'Blood Harvest',
    chapter: 5,
    total: 5,
    chapterTitle: 'Farmhouse Finale',
    vtfName: 'l4d_farm05_cornfield',
    campaignId: 'l4d_farm',
  ),

  // The Sacrifice (3)
  'l4d_river01_docks': L4d2MapInfo(
    map: 'l4d_river01_docks',
    campaign: 'The Sacrifice',
    chapter: 1,
    total: 3,
    chapterTitle: 'Docks',
    vtfName: 'l4d_river01_docks',
    campaignId: 'l4d_river',
  ),
  'l4d_river02_barge': L4d2MapInfo(
    map: 'l4d_river02_barge',
    campaign: 'The Sacrifice',
    chapter: 2,
    total: 3,
    chapterTitle: 'Barge',
    vtfName: 'l4d_river02_barge',
    campaignId: 'l4d_river',
  ),
  'l4d_river03_port': L4d2MapInfo(
    map: 'l4d_river03_port',
    campaign: 'The Sacrifice',
    chapter: 3,
    total: 3,
    chapterTitle: 'Port',
    vtfName: 'l4d_river03_port',
    campaignId: 'l4d_river',
  ),

  // The Last Stand (Survival)
  'l4d_sv_lighthouse': L4d2MapInfo(
    map: 'l4d_sv_lighthouse',
    campaign: 'The Last Stand',
    chapter: 1,
    total: 1,
    chapterTitle: 'The Lighthouse',
    vtfName: 'l4d_sv_lighthouse',
    campaignId: 'l4d_sv_lighthouse',
  ),
};

final RegExp _l4d2MutationTokenRx = RegExp(r'^(?:team)?(?:mutation|community)\d+$');
final RegExp _workshopPrefixRx = RegExp(r'^workshop/\d+/', caseSensitive: false);
final RegExp _bareWorkshopPrefixRx = RegExp(r'^(?:workshop/|/)\d+/', caseSensitive: false);
final RegExp _pzMediaMapsPrefixRx = RegExp(r'^media[/\\]maps[/\\]', caseSensitive: false);
final RegExp _trailingReplCharRx = RegExp(r'\uFFFD+$');

int _utf8CharBytes(int cp) => cp <= 0x7F ? 1 : (cp <= 0x7FF ? 2 : (cp <= 0xFFFF ? 3 : 4));

/// True when [game] or [folder] identifies Valheim.
bool isValheimServer({String game = '', String folder = ''}) {
  final g = game.trim().toLowerCase();
  if (g == 'valheim') return true;
  return folder.trim().toLowerCase() == 'valheim';
}

/// True when a Valheim server's A2S `map` duplicates its server [name] (exact equality or Steam's 31-byte UTF-8 prefix).
bool isValheimDuplicateMapName(String map, String name) {
  if (map.isEmpty || name.isEmpty) return false;
  final cleanMap = stripRichTextTags(map, unityBare: true).trim();
  final cleanName = stripRichTextTags(name, unityBare: true).trim();
  if (cleanMap.isEmpty || cleanName.isEmpty) return false;
  if (cleanMap == cleanName) return true;
  final nameBytes = utf8.encode(cleanName);
  if (nameBytes.length <= 31) return false;
  var prefixBytes = 0;
  final prefix = StringBuffer();
  for (final cp in cleanName.runes) {
    final w = _utf8CharBytes(cp);
    if (prefixBytes + w > 31) break;
    prefix.writeCharCode(cp);
    prefixBytes += w;
  }
  final p = prefix.toString().trim();
  if (p.isEmpty) return false;
  if (cleanMap == p) return true;
  if (cleanMap.endsWith('\uFFFD')) {
    final withoutRepl = cleanMap.replaceFirst(_trailingReplCharRx, '').trimRight();
    if (withoutRepl.isNotEmpty && withoutRepl == p) return true;
  }
  if (prefixBytes < 31) {
    final wire31 = stripRichTextTags(utf8Of(nameBytes, 0, 31), unityBare: true).trim();
    if (wire31.isNotEmpty && cleanMap == wire31) return true;
  }
  return false;
}

/// Strips a leading Steam Workshop directory prefix (`workshop/<id>/`, or `/<id>/` when [allowBareSlashId] is true)
/// for list display.
String stripWorkshopPrefix(String map, {bool allowBareSlashId = false}) {
  if (map.isEmpty) return map;
  final rx = allowBareSlashId ? _bareWorkshopPrefixRx : _workshopPrefixRx;
  final stripped = map.replaceFirst(rx, '');
  return stripped.isEmpty ? map : stripped;
}

bool _isCsWorkshopBareGame(String game) {
  final g = game.trim().toLowerCase();
  return g == 'counterstrike_go' ||
      g == 'counterstrike2' ||
      g == 'counter-strike: global offensive' ||
      g == 'counter-strike 2';
}

/// True when [game] or [folder] identifies Project Zomboid.
bool isProjectZomboidServer({String game = '', String folder = ''}) {
  final g = game.trim().toLowerCase();
  if (g == 'project zomboid' || g == 'projectzomboid') return true;
  return folder.trim().toLowerCase() == 'zomboid';
}

/// Cleans Project Zomboid semicolon-joined map paths for list display
/// (e.g. `Muldraugh, KY;media/maps/West P` -> `Muldraugh, KY`, `;media\maps\West Point` -> `West Point`).
String cleanProjectZomboidMap(String map) {
  if (map.isEmpty) return '';
  for (final rawPart in map.split(';')) {
    var seg = rawPart.trim();
    if (seg.isEmpty) continue;
    while (seg.startsWith('/') || seg.startsWith(r'\')) {
      seg = seg.substring(1).trimLeft();
    }
    seg = seg.replaceFirst(_pzMediaMapsPrefixRx, '').trim();
    if (seg.isNotEmpty) return seg;
  }
  return '';
}

/// True when [name] names Left 4 Dead 1 (display title or game key).
bool isL4d1GameName(String name) {
  final g = name.trim().toLowerCase();
  return g == 'left 4 dead' || g == 'left4dead';
}

/// True when a server belongs to Left 4 Dead 1 by game name/key, gamedir [folder], or Steam [appId] (500).
bool isL4d1Server({String game = '', String folder = '', int appId = 0}) {
  if (appId == 500) return true;
  if (game.isNotEmpty && isL4d1GameName(game)) return true;
  return folder.trim().toLowerCase() == 'left4dead';
}

/// True when [game] names Left 4 Dead 2 (display title or game key).
bool isL4d2GameName(String game) {
  final g = game.trim().toLowerCase();
  return g == 'left 4 dead 2' || g == 'left4dead2';
}

/// True when a server belongs to Left 4 Dead 2 by game name/key, gamedir [folder], or Steam [appId] (550).
bool isL4d2Server({String game = '', String folder = '', int appId = 0}) {
  if (appId == 550) return true;
  if (game.isNotEmpty && isL4d2GameName(game)) return true;
  return folder.trim().toLowerCase() == 'left4dead2';
}

/// Normalizes an L4D1/L4D2 map string (strips directory prefix, `.bsp` extension, trims and lowercases).
String normL4d2MapName(String map) {
  var s = map.trim().toLowerCase();
  if (s.isEmpty) return '';
  final slash = s.lastIndexOf('/');
  final bslash = s.lastIndexOf('\\');
  final cut = slash > bslash ? slash : bslash;
  if (cut >= 0) s = s.substring(cut + 1);
  if (s.endsWith('.bsp')) s = s.substring(0, s.length - 4);
  return s;
}

/// Official Left 4 Dead 1 chapter metadata for [map] (including `l4d_vs_*` variants), or null for custom maps.
L4d2MapInfo? l4d1MapInfo(String map) {
  final key = normL4d2MapName(map);
  if (key.isEmpty) return null;
  final direct = l4d1OfficialMaps[key];
  if (direct != null) return direct;
  if (key.startsWith('l4d_vs_')) {
    return l4d1OfficialMaps['l4d_${key.substring(7)}'];
  }
  return null;
}

/// User-facing campaign + chapter label for Left 4 Dead 1 (e.g. `No Mercy 1/5`), or null if unknown.
String? l4d1MapLabel(String map) => l4d1MapInfo(map)?.label;

/// Simplified and Traditional Chinese official L4D2 campaign names mapped to campaign IDs (`c1`..`c14`).
const Map<String, String> _l4d2CnCampaignAliases = <String, String>{
  '\u6b7b\u4ea1\u4e2d\u5fc3': 'c1',
  '\u9ed1\u8272\u72c2\u6b22\u8282': 'c2',
  '\u9ed1\u8272\u5609\u5e74\u534e': 'c2',
  '\u9ed1\u8272\u5609\u5e74\u83ef': 'c2',
  '\u9ed1\u8272\u72c2\u6b61\u7bc0': 'c2',
  '\u6cbc\u6cfd\u6fc0\u6218': 'c3',
  '\u6cbc\u6fa4\u6fc0\u6230': 'c3',
  '\u66b4\u98ce\u9aa4\u96e8': 'c4',
  '\u66b4\u98a8\u9a5f\u96e8': 'c4',
  '\u5927\u96e8': 'c4',
  '\u6559\u533a': 'c5',
  '\u6559\u5340': 'c5',
  '\u77ed\u6682\u65f6\u523b': 'c6',
  '\u77ed\u66ab\u6642\u523b': 'c6',
  '\u6d88\u901d': 'c6',
  '\u727a\u7272': 'c7',
  '\u72a7\u7272': 'c7',
  '\u6beb\u4e0d\u7559\u60c5': 'c8',
  '\u5760\u673a\u9669\u9014': 'c9',
  '\u589c\u6a5f\u96aa\u9014': 'c9',
  '\u8feb\u964d': 'c9',
  '\u6b7b\u4ea1\u4e27\u949f': 'c10',
  '\u6b7b\u4ea1\u55aa\u9418': 'c10',
  '\u9759\u5bc2\u65f6\u5206': 'c11',
  '\u975c\u5bc2\u6642\u5206': 'c11',
  '\u6b7b\u4ea1\u673a\u573a': 'c11',
  '\u6b7b\u4ea1\u6a5f\u5834': 'c11',
  '\u8840\u8165\u6536\u83b7': 'c12',
  '\u8840\u8165\u6536\u7a6b': 'c12',
  '\u523a\u9aa8\u5bd2\u6eaa': 'c13',
  '\u5bd2\u6d41': 'c13',
  '\u4e34\u6b7b\u4e00\u640f': 'c14',
  '\u81e8\u6b7b\u4e00\u640f': 'c14',
  '\u6700\u540e\u4e00\u640f': 'c14',
  '\u6700\u5f8c\u4e00\u640f': 'c14',
  '\u80cc\u6c34\u4e00\u6218': 'c14',
  '\u80cc\u6c34\u4e00\u6230': 'c14',
};

final RegExp _cnChapterNumRx = RegExp(r'^[\s\-_:\uFF1A/\[\]\(\)\u3010\u3011\u7b2c]*(?:ch(?:apter)?\s*)?([1-5])(?!\d)');

const Map<String, Map<String, int>> _l4d2CnChapterTitles = <String, Map<String, int>>{
  'c1': {
    '\u65c5\u9986': 1, '\u9152\u5e97': 1,
    '\u8857\u9053': 2,
    '\u8d2d\u7269\u4e2d\u5fc3': 3, '\u5546\u573a': 3,
    '\u4e2d\u5ead': 4,
  },
  'c2': {
    '\u9ad8\u901f\u516c\u8def': 1, '\u516c\u8def': 1,
    '\u6e38\u4e50\u573a': 2, '\u5609\u5e74\u534e': 2,
    '\u8fc7\u5c71\u8f66': 3, '\u4e91\u9704\u98de\u8f66': 3,
    '\u8c37\u4ed3': 4,
    '\u97f3\u4e50\u4f1a': 5, '\u6f14\u5531\u4f1a': 5,
  },
  'c3': {
    '\u6728\u677f\u4e61\u6751': 1, '\u4e61\u6751': 1, '\u4e61\u95f4': 1,
    '\u6cbc\u6cfd': 2,
    '\u8d2b\u6c11\u7a9f': 3, '\u68da\u6237\u533a': 3,
    '\u79cd\u690d\u56ed': 4,
  },
  'c4': {
    '\u5bc6\u5c14\u57ce': 1, '\u5de5\u5382\u5c0f\u9547': 1, '\u78e8\u574a\u9547': 1,
    '\u9003\u79bb\u7cd6\u5382': 3,
    '\u7cd6\u5382': 2,
    '\u91cd\u8fd4\u5c0f\u9547': 4, '\u8fd4\u56de\u5c0f\u9547': 4,
    '\u9003\u79bb\u5c0f\u9547': 5,
  },
  'c5': {
    '\u7801\u5934': 1, '\u6cb3\u7554': 1,
    '\u516c\u56ed': 2,
    '\u5893\u5730': 3,
    '\u5e02\u533a': 4, '\u6cd5\u56fd\u533a': 4,
    '\u5927\u6865': 5, '\u6865\u6881': 5,
  },
  'c6': {
    '\u6cb3\u5cb8': 1,
    '\u5730\u4e0b\u901a\u9053': 2, '\u5730\u4e0b': 2,
    '\u6e2f\u53e3': 3,
  },
  'c7': {
    '\u7801\u5934': 1,
    '\u9a73\u8239': 2,
    '\u6e2f\u53e3': 3,
  },
  'c8': {
    '\u516c\u5bd3': 1,
    '\u5730\u94c1': 2,
    '\u4e0b\u6c34\u9053': 3,
    '\u533b\u9662': 4,
    '\u5c4b\u9876': 5,
  },
  'c9': {
    '\u5c0f\u5df7': 1, '\u5df7\u5b50': 1,
    '\u5361\u8f66\u4ed3\u5e93': 2, '\u4ed3\u5e93': 2,
  },
  'c10': {
    '\u6536\u8d39\u516c\u8def': 1, '\u516c\u8def': 1,
    '\u6392\u6c34\u6c9f': 2, '\u6c34\u6c9f': 2,
    '\u6559\u5802': 3,
    '\u5c0f\u9547': 4,
    '\u8239\u5c4b': 5, '\u7801\u5934': 5,
  },
  'c11': {
    '\u6e29\u5ba4': 1,
    '\u8d77\u91cd\u673a': 2, '\u540a\u8f66': 2,
    '\u5efa\u7b51\u5de5\u5730': 3, '\u5de5\u5730': 3,
    '\u822a\u7ad9\u697c': 4, '\u5019\u673a\u697c': 4,
    '\u8dd1\u9053': 5,
  },
  'c12': {
    '\u6811\u6797': 1, '\u68ee\u6797': 1,
    '\u96a7\u9053': 2,
    '\u6865\u6881': 3, '\u5927\u6865': 3,
    '\u706b\u8f66\u7ad9': 4, '\u8c37\u4ed3': 4,
    '\u519c\u820d': 5, '\u519c\u573a': 5,
  },
  'c13': {
    '\u9ad8\u5c71\u6eaa\u6d41': 1, '\u6eaa\u6d41': 1,
    '\u5357\u677e\u6eaa': 2,
    '\u7eaa\u5ff5\u5927\u6865': 3, '\u5927\u6865': 3,
    '\u5272\u5589\u6eaa': 4,
  },
  'c14': {
    '\u5e9f\u8f66\u573a': 1, '\u5783\u573e\u573a': 1,
    '\u706f\u5854': 2,
  },
};

final Map<String, String> _l4d2CampaignNameById = <String, String>{
  for (final info in l4d2OfficialMaps.values) info.campaignId: info.campaign,
};

final Map<String, L4d2MapInfo> _l4d2ByCampaignChapter = <String, L4d2MapInfo>{
  for (final info in l4d2OfficialMaps.values) '${info.campaignId}:${info.chapter}': info,
};

L4d2MapInfo? _l4d2CnMapInfo(String raw) {
  var key = raw.trim().toLowerCase();
  if (key.isEmpty || key.codeUnitAt(0) < 0x80) return null;
  if (key.endsWith('.bsp')) key = key.substring(0, key.length - 4);
  for (final e in _l4d2CnCampaignAliases.entries) {
    if (!key.startsWith(e.key)) continue;
    final rest = key.substring(e.key.length);
    final m = _cnChapterNumRx.firstMatch(rest);
    if (m != null) {
      final chapter = int.parse(m.group(1)!);
      return _l4d2ByCampaignChapter['${e.value}:$chapter'];
    }
    final titles = _l4d2CnChapterTitles[e.value];
    if (titles != null && rest.isNotEmpty) {
      for (final t in titles.entries) {
        if (rest.contains(t.key)) {
          return _l4d2ByCampaignChapter['${e.value}:${t.value}'];
        }
      }
    }
    return null;
  }
  return null;
}

String? _l4d2CnCampaignOnlyLabel(String raw) {
  final key = raw.trim().toLowerCase();
  if (key.isEmpty || key.codeUnitAt(0) < 0x80) return null;
  final campaignId = _l4d2CnCampaignAliases[key];
  return campaignId == null ? null : _l4d2CampaignNameById[campaignId];
}

/// Official Left 4 Dead 2 chapter metadata for [map] (including localized Chinese campaign names), or null for custom maps.
L4d2MapInfo? l4d2MapInfo(String map) {
  final cn = _l4d2CnMapInfo(map);
  if (cn != null) return cn;
  final key = normL4d2MapName(map);
  if (key.isEmpty) return null;
  return l4d2OfficialMaps[key] ?? _l4d2CnMapInfo(key);
}

/// Chapter stage for a Left 4 Dead 1 or 2 [map]: `'start'` for chapter 1, `'finale'` for the final chapter, `''` otherwise.
String l4dChapterStage(GameDef? d, String map) {
  if (map.isEmpty) return '';
  final L4d2MapInfo? info;
  if (d == null) {
    info = l4d2MapInfo(map) ?? l4d1MapInfo(map);
  } else if (isL4d2Server(game: d.name, appId: d.steamApp)) {
    info = l4d2MapInfo(map);
  } else if (isL4d1Server(game: d.name, appId: d.steamApp)) {
    info = l4d1MapInfo(map);
  } else {
    return '';
  }
  if (info == null || info.total <= 1) return '';
  if (info.chapter == 1) return 'start';
  if (info.chapter == info.total) return 'finale';
  return '';
}

/// User-facing campaign + chapter label (e.g. `Dark Carnival 1/5`), or null if unknown.
String? l4d2MapLabel(String map) => l4d2MapInfo(map)?.label ?? _l4d2CnCampaignOnlyLabel(map);

bool _isMtaGameName(String game) {
  final g = game.trim().toLowerCase();
  return g == 'multi theft auto' || g == 'multitheftauto' || g == 'mta';
}

/// Display map name for list columns: human-readable labels for L4D1, L4D2, and Hell Let Loose,
/// cleaned paths for Project Zomboid, suppressed duplicate server names for Valheim,
/// hidden `<empty>` placeholders, MTA `None` placeholders, and stripped Workshop prefixes otherwise.
String displayMapName(String game, String map, {String folder = '', String name = ''}) {
  final trimmed = map.trim();
  if (trimmed.isEmpty) return '';
  if (trimmed.toLowerCase() == '<empty>') return '';
  if (_isMtaGameName(game) && trimmed.toLowerCase() == 'none') return '';
  if (isL4d2Server(game: game, folder: folder)) {
    return l4d2MapLabel(trimmed) ?? stripWorkshopPrefix(trimmed);
  }
  if (isL4d1Server(game: game, folder: folder)) {
    return l4d1MapLabel(trimmed) ?? stripWorkshopPrefix(trimmed);
  }
  if (isHllServer(game, gamedir: folder)) {
    return hllMapLabel(trimmed) ?? stripWorkshopPrefix(trimmed);
  }
  if (isProjectZomboidServer(game: game, folder: folder)) {
    return cleanProjectZomboidMap(trimmed);
  }
  if (isValheimServer(game: game, folder: folder) && isValheimDuplicateMapName(trimmed, name)) {
    return '';
  }
  return stripWorkshopPrefix(trimmed, allowBareSlashId: _isCsWorkshopBareGame(game));
}

final RegExp _openRaHexHashRx = RegExp(r'^(?:[0-9a-fA-F]{8}|[0-9a-fA-F]{40})$');

/// Detail view map name: readable label with raw code for L4D1, L4D2, and Hell Let Loose,
/// cleaned primary map for Project Zomboid, suppressed duplicate server names for Valheim,
/// hidden `<empty>` placeholders and OpenRA SHA-1 hashes, raw [map] otherwise.
String detailMapName(String game, String map, {String folder = '', String name = ''}) {
  final trimmed = map.trim();
  if (trimmed.isEmpty) return '';
  if (trimmed.toLowerCase() == '<empty>') return '';
  if (_isMtaGameName(game) && trimmed.toLowerCase() == 'none') return '';
  final gameLower = game.trim().toLowerCase();
  if ((gameLower.startsWith('openra') || gameLower == 'openhv') && _openRaHexHashRx.hasMatch(trimmed)) {
    return '';
  }
  if (isL4d2GameName(game)) {
    final label = l4d2MapLabel(map);
    return label == null ? map : '$label ($map)';
  }
  if (isL4d1GameName(game)) {
    final label = l4d1MapLabel(map);
    return label == null ? map : '$label ($map)';
  }
  if (isHllGameName(game)) return hllDetailMapName(map);
  if (isProjectZomboidServer(game: game, folder: folder)) {
    final cleaned = cleanProjectZomboidMap(map);
    return cleaned.isEmpty ? map : cleaned;
  }
  if (isValheimServer(game: game, folder: folder) && isValheimDuplicateMapName(map, name)) {
    return '';
  }
  return map;
}

/// Ordered candidate VTF basenames (under `materials/vgui/maps/*.vtf`, without `.vtf`) for an L4D2 [map].
/// Official maps try exact chapter VTF -> raw map VTF -> official campaign fallback (`c1`..`c14`).
/// Non-official/custom maps try exact map VTF -> `addon` (never inheriting official campaign artwork).
List<String> l4d2VtfCandidates(String map) {
  final raw = normL4d2MapName(map);
  if (raw.isEmpty) return const <String>[];
  final out = <String>[];
  void add(String name) {
    if (name.isNotEmpty && !out.contains(name)) out.add(name);
  }

  final info = l4d2MapInfo(map);
  if (info != null) {
    add(info.vtfName);
    add(info.map);
    add(info.campaignId);
    return out;
  }
  add(raw);
  add('addon');
  return out;
}

/// Official Valve Left 4 Dead 2 numbered and community mutations (`mutation6` was never released by Valve).
const Map<String, String> l4d2OfficialMutations = <String, String>{
  'mutation1': 'Last Man on Earth',
  'mutation2': 'Headshot!',
  'mutation3': 'Bleed Out',
  'mutation4': 'Hard Eight',
  'mutation5': 'Four Swordsmen',
  'mutation7': 'Chainsaw Massacre',
  'mutation8': 'Iron Man',
  'mutation9': 'Last Gnome on Earth',
  'mutation10': 'Room for One',
  'mutation11': 'Healthpackalypse!',
  'mutation12': 'Realism Versus',
  'mutation13': 'Follow the Liter',
  'mutation14': 'Gib Fest',
  'mutation15': 'Versus Survival',
  'mutation16': 'Hunting Party',
  'mutation17': 'Lone Gunman',
  'mutation18': 'Bleed Out Versus',
  'mutation19': 'Taaannnk!!',
  'mutation20': 'Healing Gnome',
  'community1': 'Special Delivery',
  'community2': 'Flu Season',
  'community3': 'Riding My Survivor',
  'community4': 'Nightmare',
  'community5': "Death's Door",
  'community6': 'Confogl',
};

/// Official Valve Left 4 Dead 2 team-mode variants of Versus, Scavenge, and Survival mutations.
const Map<String, String> _l4d2OfficialTeamMutations = <String, String>{
  'teammutation11': 'Team Healthpackalypse!',
  'teammutation12': 'Team Realism Versus',
  'teammutation13': 'Team Follow the Liter',
  'teammutation15': 'Team Versus Survival',
  'teammutation18': 'Team Bleed Out Versus',
  'teammutation19': 'Team Taaannnk!!',
  'teamcommunity3': 'Team Riding My Survivor',
  'teamcommunity6': 'Team Confogl',
};

final Map<String, String> _l4d2MutationByLabel = <String, String>{
  for (final v in l4d2OfficialMutations.values) v.toLowerCase(): v,
  for (final v in _l4d2OfficialTeamMutations.values) v.toLowerCase(): v,
  'taaannnkk!': 'Taaannnk!!',
  'team taaannnkk!': 'Team Taaannnk!!',
};

(int, String) _resolveL4d2ModeToken(String token) {
  final teamMut = _l4d2OfficialTeamMutations[token];
  if (teamMut != null) return (11, teamMut);
  final namedMut = l4d2OfficialMutations[token];
  if (namedMut != null) return (10, namedMut);
  return switch (token) {
    'teaml4d1vs' => (10, 'Team L4D1 Versus'),
    'l4d1coop' => (9, 'L4D1 Coop'),
    'l4d1vs' => (9, 'L4D1 Versus'),
    'tankrun' => (9, 'Tank Run'),
    'rocketdude' => (9, 'RocketDude'),
    'holdout' => (9, 'Holdout'),
    'dash' => (9, 'Dash'),
    'shootzones' => (9, 'Shoot Zones'),
    'teamversus' => (8, 'Team Versus'),
    'teamscavenge' => (8, 'Team Scavenge'),
    'realism' => (6, 'Realism'),
    'versus' => (5, 'Versus'),
    'scavenge' => (5, 'Scavenge'),
    'survival' => (5, 'Survival'),
    'coop' => (4, 'Coop'),
    _ => _l4d2MutationTokenRx.hasMatch(token) ? (7, 'Mutation') : (0, ''),
  };
}

/// Canonical Left 4 Dead 2 mode label for either a raw Valve token (`mp_gamemode`/keyword) or an existing label.
/// Returns `''` when unrecognized.
String l4d2CanonicalMode(String? raw) {
  if (raw == null) return '';
  final m = raw.trim().toLowerCase();
  if (m.isEmpty) return '';
  final direct = _resolveL4d2ModeToken(m).$2;
  if (direct.isNotEmpty) return direct;
  final mutLabel = _l4d2MutationByLabel[m];
  if (mutLabel != null) return mutLabel;
  return switch (m) {
    'co-op' => 'Coop',
    'team l4d1 versus' => 'Team L4D1 Versus',
    'l4d1 coop' || 'l4d1 co-op' => 'L4D1 Coop',
    'l4d1 versus' => 'L4D1 Versus',
    'tank run' => 'Tank Run',
    'rocket dude' => 'RocketDude',
    'shoot zones' => 'Shoot Zones',
    'team versus' => 'Team Versus',
    'team scavenge' => 'Team Scavenge',
    'mutation' || 'mutations' => 'Mutation',
    _ => '',
  };
}

/// Normalizes an explicit Left 4 Dead 1/2 `z_difficulty` rule value (`Easy`, `Normal`, `Hard` -> `Advanced`,
/// `Impossible` -> `Expert`). Returns `''` when absent, empty, or unrecognized.
String l4dDifficultyFromRules(String? zDifficulty) {
  if (zDifficulty == null) return '';
  return switch (zDifficulty.trim().toLowerCase()) {
    'easy' => 'Easy',
    'normal' => 'Normal',
    'hard' || 'advanced' => 'Advanced',
    'impossible' || 'expert' => 'Expert',
    _ => '',
  };
}

/// Factual reservation hint for official Valve Left 4 Dead 2 dedicated servers.
const String l4d2OfficialServerHint = 'Official Valve server (may be lobby-reserved)';

/// Canonical Left 4 Dead 2 mode label from an `mp_gamemode` cvar value, or `''` when unrecognized.
String l4d2ModeFromRules(String? mpGamemode) {
  if (mpGamemode == null) return '';
  final m = mpGamemode.trim().toLowerCase();
  if (m.isEmpty) return '';
  return _resolveL4d2ModeToken(m).$2;
}

/// Extracts the canonical Left 4 Dead 2 mode from comma-separated Steam `gametype` or A2S `keywords`.
/// Specific mutations and team modes take priority over base mode tags; noise tags (`secure`, `empty`, etc.) are ignored.
String l4d2ModeFromKeywords(String keywords) {
  if (keywords.isEmpty) return '';
  var bestRank = 0;
  var bestMode = '';
  for (final raw in keywords.split(',')) {
    final token = raw.trim().toLowerCase();
    if (token.isEmpty) continue;
    final (rank, mode) = _resolveL4d2ModeToken(token);
    if (rank > bestRank) {
      bestRank = rank;
      bestMode = mode;
    }
  }
  return bestMode;
}

/// Official Valve L4D2 server hostname pattern (closing `)` optional only when truncated near the 63-byte wire limit).
final RegExp _l4d2ValveNameRx = RegExp(
  r'^Valve Left4Dead 2 ([^\x00-\x1F\x7F]{1,36}) Server \(srcds\d+[A-Za-z0-9._-]*\)?$',
);

/// True when [name] matches Valve's official Left 4 Dead 2 dedicated server naming format.
bool isL4d2OfficialValveName(String name) {
  final s = name.trim();
  if (!s.startsWith('Valve Left4Dead 2 ')) return false;
  if (!s.endsWith(')') && s.length < 60) return false;
  final m = _l4d2ValveNameRx.firstMatch(s);
  if (m == null) return false;
  final region = m.group(1)!.trim();
  if (region.isEmpty || region.toLowerCase().contains('srcds')) return false;
  return true;
}

/// True when [host] belongs to Valve AS32590 IPv4 space or verified Hetzner/DataPacket Valve L4D2 partner `/24`s.
bool isValveOfficialIp(String host) {
  final q = v4Bytes(unmap(host.trim()));
  if (q == null) return false;
  final a = q[0];
  final b = q[1];
  final c = q[2];
  // Valve AS32590 allocations
  if (a == 45 && b == 121 && c >= 184 && c <= 187) return true; // 45.121.184.0/22
  if (a == 103 && b == 10 && (c == 124 || c == 125)) return true; // 103.10.124.0/23
  if (a == 103 && b == 28 && (c == 54 || c == 55)) return true; // 103.28.54.0/23
  if (a == 143 && b == 137 && c == 146) return true; // 143.137.146.0/24
  if (a == 146 && b == 66 && c >= 152 && c <= 159) return true; // 146.66.152.0/21
  if (a == 153 && b == 254 && c == 86) return true; // 153.254.86.0/24
  if (a == 155 && b == 133 && c >= 224 && c <= 255) return true; // 155.133.224.0/19
  if (a == 162 && b == 254 && c >= 192 && c <= 199) return true; // 162.254.192.0/21
  if (a == 185 && b == 25 && c >= 180 && c <= 183) return true; // 185.25.180.0/22
  if (a == 190 && b == 217 && c >= 32 && c <= 35) return true; // 190.217.32.0/22
  if (a == 192 && b == 69 && c >= 96 && c <= 99) return true; // 192.69.96.0/22
  if (a == 193 && b == 111 && c == 198) return true; // 193.111.198.0/24
  if (a == 205 && b == 196 && c == 6) return true; // 205.196.6.0/24
  if (a == 208 && b == 64 && c >= 200 && c <= 203) return true; // 208.64.200.0/22
  if (a == 208 && b == 78 && c >= 164 && c <= 167) return true; // 208.78.164.0/22
  if (a == 209 && b == 197 && (c == 25 || c == 29)) return true; // 209.197.25.0/24, 209.197.29.0/24
  // Verified Valve L4D2 Hetzner / DataPacket partner /24s
  if (a == 138 && b == 199 && c == 142) return true; // Hetzner Falkenstein (fsn-hetz)
  if (a == 157 && b == 180 && c == 58) return true; // Hetzner Helsinki (hel-hetz)
  if (a == 65 && b == 109 && c == 72) return true; // Hetzner Helsinki (hel-hetz)
  if (a == 89 && b == 222 && c == 108) return true; // DataPacket Frankfurt (fra-dpkt)
  return false;
}

/// Minimum number of official-named Valve L4D2 instances on a single IP to treat an unknown partner IP as a Valve cluster.
const int l4d2ValveClusterMinCount = 16;

/// True when a server passes strict official Valve L4D2 checks:
/// official Valve hostname, standard Valve max players (`4` or `8` on answered rows; `0`, `4`, or `8` before answer),
/// and either a known Valve/partner IP or a dense Valve cluster (`valveIpClusterCount >= 16`).
bool isL4d2OfficialServer({
  required String name,
  required String host,
  required int maxPlayers,
  bool answered = false,
  int valveIpClusterCount = 0,
}) {
  final validMax = answered ? (maxPlayers == 4 || maxPlayers == 8) : (maxPlayers == 0 || maxPlayers == 4 || maxPlayers == 8);
  if (!validMax) return false;
  if (!isL4d2OfficialValveName(name)) return false;
  return isValveOfficialIp(host) || valveIpClusterCount >= l4d2ValveClusterMinCount;
}
