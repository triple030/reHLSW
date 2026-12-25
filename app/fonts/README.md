# Fonts of the app

`px-tahoma-*.ttf` are the pixel fonts of the 2003 Original theme. `roboto-*.ttf` is the text font of the web version, see the last section.

The pixel fonts are generated from `tools/fonts/tahoma-atlas.json` by `tools/fonts/atlas2ttf.py`. Do not edit their `.ttf` files by hand.

## Coverage
- 508 glyphs per face across sizes 10, 11, and 13 px (Regular and synthetic Bold).
- Basic Latin, Latin-1 Supplement, Latin Extended-A (`U+0100..U+017F`), Romanian comma-below (`U+0218..U+021B`), monotonic Greek (`U+0384..U+03CE`), Cyrillic (`U+0400..U+045F`, `U+0490..U+0491`), and common European punctuation (`U+2013..U+2014`, `U+2018..U+201A`, `U+201C..U+201E`, `U+2022`, `U+2026`, `U+2039..U+203A`, `U+20AC`, `U+2116`, `U+2122`).
- Covers all 27 European UI languages (Western, Nordic, Polish, Czech, Slovak, Hungarian, Romanian, Croatian, Slovenian, Serbian Latin and Cyrillic, Bulgarian, Ukrainian, Russian, Turkish, Estonian, Latvian, Lithuanian, and Greek).

## Origin and license
- `px-tahoma-10.ttf`, `px-tahoma-11.ttf`, `px-tahoma-13.ttf`: FreeType monochrome pixel rasters of official Wine Tahoma (`wine-10.0`, Copyright (c) 2004 Larry Snyder, GNU LGPL-2.1-or-later, based on Bitstream Vera Sans, Copyright (c) 2003 Bitstream, Inc.), converted to TrueType square-pixel outlines for reHLSW.
- Codepoints absent from Wine Tahoma (Greek `U+0384..U+03CE`, 10 Serbian Cyrillic letters, and 35 Latin Extended-A letters including Latvian comma-below letters) are rasterized from official DejaVu Sans 2.37 (Bitstream Vera License, Arev glyphs Copyright (c) 2006 Tavmjong Bah, DejaVu changes in public domain).
- `px-tahoma-10-bold.ttf`, `px-tahoma-11-bold.ttf`, `px-tahoma-13-bold.ttf`: synthetic bold variants made by doubling each pixel horizontally by 1 px.
- Full license texts ship in `LICENSES/LGPL-2.1.txt`, `LICENSES/LGPL-3.0.txt`, and `LICENSES/Bitstream-Vera.txt`.

## Regeneration
```sh
python -I tools/fonts/extend_wine_tahoma.py
python -I tools/fonts/atlas2ttf.py
```

## Roboto
- `roboto-regular.ttf`, `roboto-bold.ttf`: Roboto 2.137, Copyright 2011 Google Inc., Apache License 2.0 (`LICENSES/Apache-2.0.txt`). Unchanged copies out of the Flutter SDK (`bin/cache/artifacts/material_fonts`).
- Bundled with every version, drawn by the web version. A page has no system fonts to name, and without its own file Flutter would load Roboto from Google.
