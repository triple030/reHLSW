#!/usr/bin/env python3
"""Build-time web asset bundler for reHLSW Web.

Packs game icons into a single 16x16 sprite atlas, bundles shipped catalog files
into one JSON map for MapCatalogFiles, copies flag atlas files, the packed
geoip.rgeo.gz and the license texts, and emits lang_index.json plus individual
language files for lazy fetching. Files of an earlier run that are no longer made
are removed from the output folder.

With --prune-build DIR it makes nothing and removes the files of a finished
`flutter build web` that no page ever asks for.
"""

from __future__ import annotations

import argparse
import json
import math
import re
import shutil
from pathlib import Path

from PIL import Image


ATLAS_COLUMNS = 16
ICON_SIZE = 16
LANG_NAME = re.compile(r"^@name\s*=\s*(.+)$")
LANG_KEY = re.compile(r"^[A-Za-z0-9_-]{1,64}$")
# remote consoles do not run in a browser
SKIPPED_GAME_FILES = frozenset({"_rcon.yml"})
ROOT_LEGAL_FILES = ("LICENSE.txt", "TRADEMARKS.md")
REQUIRED_LICENSE_FILES = (
    "LICENSE.txt",
    "TRADEMARKS.md",
    "THIRD-PARTY-NOTICES.md",
    "Apache-2.0.txt",
    "Bitstream-Vera.txt",
    "GPL-2.0.txt",
    "GPL-3.0.txt",
    "LGPL-2.1.txt",
    "LGPL-3.0.txt",
    "MIT.txt",
)
# without one of these a folder is no web build, and nothing in it is removed
BUILD_MARKS = ("index.html", "flutter_bootstrap.js", "canvaskit")
# symbol tables, the two renderers no build of this app names, and a source map
DEAD_BUILD_FILES = (
    "canvaskit/**/*.symbols",
    "canvaskit/wimp.*",
    "canvaskit/webparagraph/**/*",
    "flutter.js.map",
)
# skwasm renderer files pruned only when flutter_bootstrap.js declares no skwasm build
SKWASM_BUILD_FILES = ("canvaskit/skwasm*",)


def by_name(path: Path) -> tuple[str, str]:
    """Sort key: the same order on every system, also for names that differ in case only."""
    return path.name.lower(), path.name


def write_text(path: Path, text: str) -> int:
    """Writes UTF-8 with LF line endings and returns the size."""
    path.write_bytes(text.replace("\r\n", "\n").replace("\r", "\n").encode("utf-8"))
    return path.stat().st_size


def compact_json(value: object) -> str:
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"))


def build_games_atlas(games_icons_dir: Path, out_dir: Path) -> tuple[int, int, int]:
    pngs = sorted(
        (p for p in games_icons_dir.iterdir() if p.is_file() and p.suffix.lower() == ".png"),
        key=by_name,
    )
    if not pngs:
        raise RuntimeError(f"No PNG icons found in {games_icons_dir}")

    cols = ATLAS_COLUMNS
    rows = math.ceil(len(pngs) / cols)
    sheet = Image.new("RGBA", (cols * ICON_SIZE, rows * ICON_SIZE), (0, 0, 0, 0))
    icons: dict[str, int] = {}

    for idx, png_path in enumerate(pngs):
        col = idx % cols
        row = idx // cols
        with Image.open(png_path) as im:
            rgba = im.convert("RGBA")
            if rgba.size != (ICON_SIZE, ICON_SIZE):
                rgba = rgba.resize((ICON_SIZE, ICON_SIZE), Image.Resampling.NEAREST)
            sheet.paste(rgba, (col * ICON_SIZE, row * ICON_SIZE))
        icons[png_path.stem] = idx

    atlas_png = out_dir / "games_atlas.png"
    atlas_json = out_dir / "games_atlas.json"
    sheet.save(atlas_png, format="PNG", optimize=True, compress_level=9)
    meta = {
        "tileWidth": ICON_SIZE,
        "tileHeight": ICON_SIZE,
        "columns": cols,
        "icons": icons,
    }
    return len(pngs), atlas_png.stat().st_size, write_text(atlas_json, compact_json(meta))


def without_skipped(index: str) -> str:
    """The index without the lines of files the bundle leaves out: a file it names and does not hold is a problem."""
    lines = index.splitlines(keepends=True)
    return "".join(x for x in lines if x.strip().removeprefix("- ") not in SKIPPED_GAME_FILES)


def build_shipped_catalog(data_dir: Path, out_dir: Path) -> tuple[int, int]:
    bundle: dict[str, str] = {}

    games_dir = data_dir / "games"
    for yml in sorted(
        (p for p in games_dir.iterdir() if p.is_file() and p.suffix.lower() == ".yml" and p.name not in SKIPPED_GAME_FILES),
        key=by_name,
    ):
        text = yml.read_text(encoding="utf-8")
        bundle[f"games/{yml.name}"] = without_skipped(text) if yml.name == "index.yml" else text

    # redist/redist.yml stays out: a page installs nothing

    blacklists_dir = data_dir / "blacklists"
    if blacklists_dir.is_dir():
        for bl in sorted(
            (p for p in blacklists_dir.iterdir() if p.is_file()),
            key=by_name,
        ):
            bundle[f"blacklists/{bl.name}"] = bl.read_text(encoding="utf-8")

    return len(bundle), write_text(out_dir / "shipped_catalog.json", compact_json(bundle))


def copy_flags_atlas(icons_dir: Path, out_dir: Path) -> tuple[int, int]:
    png_dst = out_dir / "flags_atlas.png"
    json_dst = out_dir / "flags_atlas.json"
    shutil.copyfile(icons_dir / "flags_atlas.png", png_dst)
    shutil.copyfile(icons_dir / "flags_atlas.json", json_dst)
    return png_dst.stat().st_size, json_dst.stat().st_size


def copy_geoip(data_dir: Path, out_dir: Path) -> int:
    dst = out_dir / "geoip.rgeo.gz"
    shutil.copyfile(data_dir / "geo" / "geoip.rgeo.gz", dst)
    return dst.stat().st_size


def copy_licenses(repo_root: Path, out_dir: Path) -> tuple[list[str], int]:
    dst = out_dir / "licenses"
    dst.mkdir(exist_ok=True)
    sources: dict[str, Path] = {}
    for name in ROOT_LEGAL_FILES:
        src = repo_root / name
        if not src.is_file():
            raise RuntimeError(f"Missing required legal file: {src}")
        sources[name] = src
    licenses_dir = repo_root / "LICENSES"
    for src in sorted((p for p in licenses_dir.iterdir() if p.is_file()), key=by_name):
        sources[src.name] = src
    missing = [name for name in REQUIRED_LICENSE_FILES if name not in sources]
    if missing:
        raise RuntimeError(f"Missing required license files: {', '.join(missing)}")
    names = sorted(sources, key=lambda n: (n.lower(), n))
    total = sum(write_text(dst / name, sources[name].read_text(encoding="utf-8")) for name in names)
    return names, total


def parse_lang_name(text: str, fallback: str) -> str:
    for line in text.splitlines()[:12]:
        match = LANG_NAME.match(line.strip())
        if match:
            return match.group(1).strip()
    return fallback


def build_languages(data_dir: Path, out_dir: Path) -> tuple[int, int, int]:
    lang_src = data_dir / "lang"
    lang_dst = out_dir / "lang"
    lang_dst.mkdir(exist_ok=True)

    index: dict[str, str] = {}
    total_txt_bytes = 0
    for txt in sorted(
        (p for p in lang_src.iterdir() if p.is_file() and p.suffix.lower() == ".txt" and not p.name.startswith("_")),
        key=by_name,
    ):
        key = txt.stem
        # the page asks for a language by this key only, and English is built in
        if not LANG_KEY.match(key) or key.lower() == "english":
            continue
        content = txt.read_text(encoding="utf-8-sig")
        index[key] = parse_lang_name(content, key)
        total_txt_bytes += write_text(lang_dst / txt.name, content)

    return len(index), write_text(out_dir / "lang_index.json", compact_json(index)), total_txt_bytes


def made_files(out_dir: Path, license_names: list[str]) -> set[Path]:
    """Every file this run stands for, below out_dir."""
    index = json.loads((out_dir / "lang_index.json").read_text(encoding="utf-8"))
    names = [
        "games_atlas.png",
        "games_atlas.json",
        "shipped_catalog.json",
        "flags_atlas.png",
        "flags_atlas.json",
        "geoip.rgeo.gz",
        "lang_index.json",
    ]
    names += [f"licenses/{name}" for name in license_names]
    names += [f"lang/{key}.txt" for key in index]
    return {out_dir / name for name in names}


def _within_without_symlinks(path: Path, root: Path) -> bool:
    if path.is_symlink():
        return False
    cur = path.parent
    while cur != root:
        if cur.is_symlink() or cur == cur.parent:
            return False
        cur = cur.parent
    return True


def remove_empty_dirs(root: Path) -> None:
    if not root.exists() or root.is_symlink():
        return
    for folder in sorted(
        (p for p in root.rglob("*") if p.is_dir() and _within_without_symlinks(p, root)),
        key=lambda p: len(p.parts),
        reverse=True,
    ):
        if not any(folder.iterdir()):
            folder.rmdir()


def clean_stale(out_dir: Path, license_names: list[str]) -> list[str]:
    """Removes what earlier runs left behind."""
    if out_dir.is_symlink():
        raise SystemExit(f"refusing to clean symlinked output directory: {out_dir}")
    made = made_files(out_dir, license_names)
    stale = sorted(
        p for p in out_dir.rglob("*") if p.is_file() and _within_without_symlinks(p, out_dir) and p not in made
    )
    for path in stale:
        path.unlink()
    remove_empty_dirs(out_dir)
    return [p.relative_to(out_dir).as_posix() for p in stale]


def _build_uses_skwasm(build_dir: Path) -> bool:
    """True when flutter_bootstrap.js declares a skwasm build (fail-closed if unreadable)."""
    if (build_dir / "main.dart.wasm").exists():
        return True
    bootstrap = build_dir / "flutter_bootstrap.js"
    if not bootstrap.is_file() or bootstrap.is_symlink():
        return True
    text = bootstrap.read_text(encoding="utf-8", errors="replace")
    m = re.search(r"_flutter\.buildConfig\s*=\s*", text)
    if not m:
        return True
    try:
        cfg, _ = json.JSONDecoder().raw_decode(text, m.end())
    except json.JSONDecodeError:
        return True
    if not isinstance(cfg, dict):
        return True
    builds = cfg.get("builds")
    if not isinstance(builds, list) or not builds:
        return True
    non_empty = []
    for entry in builds:
        if not isinstance(entry, dict):
            return True
        # Flutter 3.50+ wasm dry-run emits an empty {} placeholder entry alongside the dart2js build.
        if entry:
            non_empty.append(entry)
    if not non_empty:
        return True
    for entry in non_empty:
        if entry.get("renderer") not in ("canvaskit", "html"):
            return True
    return False


def prune_build(build_dir: Path) -> tuple[list[tuple[str, int]], int]:
    """Removes the dead files of a Flutter web build. Returns them with their sizes, and the size of what stays."""
    if build_dir.is_symlink():
        raise SystemExit(f"refusing to prune symlinked build directory: {build_dir}")
    missing = [name for name in BUILD_MARKS if not (build_dir / name).exists()]
    if missing:
        raise SystemExit(f"{build_dir} is no Flutter web build: {', '.join(missing)} not found")
    patterns = DEAD_BUILD_FILES if _build_uses_skwasm(build_dir) else DEAD_BUILD_FILES + SKWASM_BUILD_FILES
    dead = sorted(
        {
            p
            for pattern in patterns
            for p in build_dir.glob(pattern)
            if p.is_file() and _within_without_symlinks(p, build_dir)
        }
    )
    removed = [(p.relative_to(build_dir).as_posix(), p.stat().st_size) for p in dead]
    for path in dead:
        path.unlink()
    remove_empty_dirs(build_dir / "canvaskit")
    return removed, sum(
        p.stat().st_size for p in build_dir.rglob("*") if p.is_file() and _within_without_symlinks(p, build_dir)
    )


def report_prune(build_dir: Path) -> None:
    removed, left = prune_build(build_dir)
    print(f"Pruned: {build_dir}")
    for name, size in removed:
        print(f"  {name}: {size:,} bytes")
    saved = sum(size for _, size in removed)
    print(f"Removed {len(removed)} files, {saved:,} bytes ({saved / 1_000_000:.2f} MB)")
    print(f"Left {left:,} bytes ({left / 1_000_000:.2f} MB)")


def main() -> None:
    repo_root = Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser(description="Bundle web assets for reHLSW Web.")
    parser.add_argument(
        "--out",
        type=Path,
        default=repo_root / "app" / "web" / "web_assets",
        help="Output directory (default: app/web/web_assets)",
    )
    parser.add_argument(
        "--prune-build",
        type=Path,
        metavar="BUILD_WEB_DIR",
        help="Only remove the dead files of this Flutter web build (app/build/web)",
    )
    args = parser.parse_args()
    if args.prune_build is not None:
        if args.prune_build.is_symlink():
            raise SystemExit(f"refusing to prune symlinked build directory: {args.prune_build}")
        report_prune(args.prune_build.resolve())
        return

    if args.out.is_symlink():
        raise SystemExit(f"refusing to write symlinked output directory: {args.out}")
    out_dir: Path = args.out.resolve()
    out_dir.mkdir(parents=True, exist_ok=True)
    # everything else in the folder is removed at the end, so it has to be a folder of this script
    if any(out_dir.iterdir()) and not (out_dir / "shipped_catalog.json").is_file():
        raise SystemExit(f"{out_dir} holds other files: choose an empty folder")

    data_dir = repo_root / "data"
    icons_dir = repo_root / "assets" / "icons"

    icon_count, games_png_sz, games_json_sz = build_games_atlas(icons_dir / "games", out_dir)
    cat_count, cat_sz = build_shipped_catalog(data_dir, out_dir)
    flags_png_sz, flags_json_sz = copy_flags_atlas(icons_dir, out_dir)
    geoip_sz = copy_geoip(data_dir, out_dir)
    lang_count, lang_idx_sz, lang_txt_sz = build_languages(data_dir, out_dir)
    license_names, licenses_sz = copy_licenses(repo_root, out_dir)
    stale = clean_stale(out_dir, license_names)

    print(f"Output: {out_dir}")
    print(f"  games_atlas.png:      {games_png_sz:>9,} bytes ({icon_count} icons)")
    print(f"  games_atlas.json:     {games_json_sz:>9,} bytes")
    print(f"  shipped_catalog.json: {cat_sz:>9,} bytes ({cat_count} files)")
    print(f"  flags_atlas.png:      {flags_png_sz:>9,} bytes")
    print(f"  flags_atlas.json:     {flags_json_sz:>9,} bytes")
    print(f"  geoip.rgeo.gz:        {geoip_sz:>9,} bytes")
    print(f"  lang_index.json:      {lang_idx_sz:>9,} bytes ({lang_count} languages)")
    print(f"  lang/*.txt total:     {lang_txt_sz:>9,} bytes ({lang_count} files)")
    print(f"  licenses total:       {licenses_sz:>9,} bytes ({len(license_names)} files)")
    for name in stale:
        print(f"  removed stale:        {name}")


if __name__ == "__main__":
    main()
