"""Check and update pinned FOSS game client manifests in data/gamedownloader/*.yml.

Scans all shipped client manifests for pinned GitHub release URLs and known
versioned direct CDN URLs (OpenTTD, DDNet, Yamagi Quake II). Queries upstream
for newer non-draft, non-prerelease, non-rolling releases, downloads matching
assets into temporary storage, verifies archive readability and SHA-256
checksums, updates manifests in place while preserving formatting and comments,
and outputs a Markdown summary table.

Usage:
    python3 -I tools/qa/check_client_updates.py --dry-run
    python3 -I tools/qa/check_client_updates.py --check
    python3 -I tools/qa/check_client_updates.py --markdown updates.md
"""

from __future__ import annotations

import argparse
import glob
import hashlib
import ipaddress
import json
import os
import re
import socket
import sys
import tarfile
import tempfile
import urllib.error
import urllib.parse
import urllib.request
import zipfile
from dataclasses import dataclass, field
from typing import Dict, List, Optional, Sequence, Tuple

USER_AGENT = "reHLSW-client-pin-check/1.0 (+https://github.com/triple030/reHLSW)"

MAX_ASSET_BYTES = 1024 * 1024 * 1024
MAX_META_BYTES = 4 * 1024 * 1024
TAG_RX = re.compile(r"^[A-Za-z0-9._\-+]{1,60}$")

ALLOWED_DOWNLOAD_HOSTS = frozenset({
    "github.com",
    "objects.githubusercontent.com",
    "release-assets.githubusercontent.com",
    "cdn.openttd.org",
    "ddnet.org",
    "deponie.yamagi.org",
})
ALLOWED_META_HOSTS = frozenset({
    "api.github.com",
    "cdn.openttd.org",
    "ddnet.org",
    "deponie.yamagi.org",
})
SUPPORTED_ARCHIVE_EXTS = (".tar.gz", ".tar.bz2", ".tar.xz", ".tgz", ".tar", ".zip", ".appimage")

GH_PINNED_RX = re.compile(
    r"^https://github\.com/([A-Za-z0-9._\-]{1,60})/([A-Za-z0-9._\-]{1,100})"
    r"/releases/download/([A-Za-z0-9._\-+]{1,60})/([A-Za-z0-9._\-+]{1,160})$"
)
OPENTTD_RX = re.compile(
    r"^https://cdn\.openttd\.org/openttd-releases/([0-9]+(?:\.[0-9]+)+)/"
    r"openttd-([0-9]+(?:\.[0-9]+)+)-([A-Za-z0-9._\-]+)$"
)
DDNET_RX = re.compile(
    r"^https://ddnet\.org/downloads/DDNet-([0-9]+(?:\.[0-9]+)+)-([A-Za-z0-9._\-]+)$"
)
YAMAGI_Q2_RX = re.compile(
    r"^https://deponie\.yamagi\.org/quake2/windows/quake2-([0-9]+\.[0-9]+[a-z]?)\.zip$"
)

DATED_TAG_RX = re.compile(r"-\d{4}-\d{2}(?:-\d{2})?$")
ROLLING_TAG_RX = re.compile(
    r"^(continuous|nightly|latest|devbuild|dev|snapshot)(?:$|[_\-\.])",
    re.IGNORECASE,
)
UNSUPPORTED_EXTS = (".7z", ".rar", ".tar.zst")
DATE_TOKEN_RX = re.compile(r"_(\d{4})_(\d{2})_(\d{2})(?=\.)")


def is_rolling_tag(tag: str) -> bool:
    return (not DATED_TAG_RX.search(tag)) and bool(ROLLING_TAG_RX.match(tag))


def is_supported_asset_name(name: str) -> bool:
    low = name.lower()
    if any(low.endswith(ext) for ext in UNSUPPORTED_EXTS):
        return False
    return bool(archive_ext(low))


def archive_ext(name: str) -> str:
    low = name.lower()
    for ext in SUPPORTED_ARCHIVE_EXTS:
        if low.endswith(ext):
            return ext
    return ""


def is_safe_yaml_scalar(value: str) -> bool:
    if not value:
        return False
    for ch in value:
        o = ord(ch)
        if o < 0x20 or o == 0x7F or ch in ("#", "'", '"'):
            return False
    return True


def is_allowed_candidate_url(url: str) -> bool:
    if not is_safe_yaml_scalar(url):
        return False
    return bool(
        GH_PINNED_RX.match(url)
        or OPENTTD_RX.match(url)
        or DDNET_RX.match(url)
        or YAMAGI_Q2_RX.match(url)
    )


def _check_public_host(host: str) -> None:
    if not host:
        raise ValueError("empty host")
    try:
        ip_objs = [ipaddress.ip_address(host)]
    except ValueError:
        try:
            infos = socket.getaddrinfo(host, 443, type=socket.SOCK_STREAM)
        except OSError as exc:
            raise ValueError(f"DNS lookup failed for {host}: {exc}") from exc
        if not infos:
            raise ValueError(f"DNS lookup returned no addresses for {host}")
        ip_objs = [ipaddress.ip_address(info[4][0]) for info in infos]
    for ip in ip_objs:
        mapped = getattr(ip, "ipv4_mapped", None)
        check_ip = mapped if mapped is not None else ip
        if (
            check_ip.is_private
            or check_ip.is_loopback
            or check_ip.is_link_local
            or check_ip.is_multicast
            or check_ip.is_reserved
            or check_ip.is_unspecified
            or not check_ip.is_global
        ):
            raise ValueError(f"refusing non-public IP {ip} for host {host}")


def validate_fetch_url(url: str, allowed_hosts: frozenset[str]) -> str:
    if not isinstance(url, str) or not url or any(ord(c) < 0x20 or ord(c) == 0x7F for c in url):
        raise ValueError("invalid characters in URL")
    parsed = urllib.parse.urlsplit(url)
    if parsed.scheme.lower() != "https":
        raise ValueError(f"refusing non-HTTPS URL scheme: {parsed.scheme!r}")
    if parsed.username is not None or parsed.password is not None:
        raise ValueError("refusing URL with userinfo")
    host = (parsed.hostname or "").lower().rstrip(".")
    if host not in allowed_hosts:
        raise ValueError(f"host not in allowlist: {host!r}")
    if parsed.port not in (None, 443):
        raise ValueError(f"refusing non-443 port: {parsed.port!r}")
    _check_public_host(host)
    return url


class SafeHttpsRedirectHandler(urllib.request.HTTPRedirectHandler):
    max_redirections = 5

    def __init__(self, allowed_hosts: frozenset[str]) -> None:
        super().__init__()
        self._allowed_hosts = allowed_hosts

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        resolved = urllib.parse.urljoin(req.full_url, newurl)
        validate_fetch_url(resolved, self._allowed_hosts)
        new_req = super().redirect_request(req, fp, code, msg, headers, resolved)
        if new_req is not None:
            old_host = (urllib.parse.urlsplit(req.full_url).hostname or "").lower()
            new_host = (urllib.parse.urlsplit(resolved).hostname or "").lower()
            if old_host != new_host:
                new_req.remove_header("Authorization")
                new_req.remove_unredirected_header("Authorization")
        return new_req


def build_https_opener(allowed_hosts: frozenset[str]) -> urllib.request.OpenerDirector:
    opener = urllib.request.OpenerDirector()
    opener.add_handler(urllib.request.HTTPSHandler())
    opener.add_handler(SafeHttpsRedirectHandler(allowed_hosts))
    opener.add_handler(urllib.request.HTTPDefaultErrorHandler())
    opener.add_handler(urllib.request.HTTPErrorProcessor())
    opener.add_handler(urllib.request.UnknownHandler())
    return opener


def sanitize_md_cell(value: str) -> str:
    cleaned = "".join(ch if (ord(ch) >= 0x20 and ord(ch) != 0x7F) else " " for ch in str(value))
    cleaned = cleaned.replace("|", "/").replace("`", "'")
    return " ".join(cleaned.split())


def version_key(ver: str) -> Tuple[Tuple[int, object], ...]:
    """Convert a version string like '8.81', '8.70a', 'v0.9.1' into a sortable tuple."""
    clean = ver.lstrip("vV")
    tokens = re.findall(r"\d+|[A-Za-z]+", clean)
    out: List[Tuple[int, object]] = []
    for tok in tokens:
        if tok.isdigit():
            out.append((0, int(tok)))
        else:
            out.append((1, tok.lower()))
    return tuple(out)


def strip_inline_comment(line: str) -> str:
    q = None
    for i, ch in enumerate(line):
        if q is not None:
            if ch == q:
                q = None
        elif ch in ("'", '"'):
            q = ch
        elif ch == "#" and (i == 0 or line[i - 1] in (" ", "\t")):
            return line[:i]
    return line


def parse_kv(raw_line: str) -> Tuple[int, bool, str, str]:
    """Return (indent, is_list_item, key, value) for a YAML line, or (-1, False, '', '')."""
    code = strip_inline_comment(raw_line).rstrip("\r\n")
    stripped = code.lstrip(" ")
    if not stripped:
        return -1, False, "", ""
    indent = len(code) - len(stripped)
    is_list = stripped.startswith("- ")
    body = stripped[2:].lstrip(" ") if is_list else stripped
    m = re.match(r"^([A-Za-z0-9_\-]+):(?:\s+(.*))?$", body)
    if not m:
        return indent, is_list, "", body
    key = m.group(1)
    val = (m.group(2) or "").strip()
    return indent, is_list, key, val


def unquote(val: str) -> str:
    if len(val) >= 2 and val[0] == val[-1] and val[0] in ("'", '"'):
        return val[1:-1]
    return val


@dataclass
class ManifestItem:
    rel_path: str
    abs_path: str
    client_name: str = ""
    client_name_line: Optional[int] = None
    client_info: str = ""
    client_info_line: Optional[int] = None
    client_exe: str = ""
    client_exe_linux: str = ""
    item_name: str = ""
    item_name_line: Optional[int] = None
    url: str = ""
    url_line: Optional[int] = None
    sha256: str = ""
    sha256_line: Optional[int] = None
    url_linux: str = ""
    url_linux_line: Optional[int] = None
    sha256_linux: str = ""
    sha256_linux_line: Optional[int] = None
    only_raw: str = ""
    into_raw: str = ""
    manual: bool = False


@dataclass
class AssetCandidate:
    platform: str  # "windows" or "linux"
    old_url: str
    new_url: str
    old_sha: str
    expected_sha: str = ""
    new_sha: str = ""
    new_size: Optional[int] = None
    url_line: int = -1
    sha_line: int = -1


@dataclass
class ProposedUpdate:
    item: ManifestItem
    provider: str
    old_version: str
    new_version: str
    assets: List[AssetCandidate] = field(default_factory=list)
    manual_reason: str = ""
    applied: bool = False


def parse_manifest_items(rel_path: str, abs_path: str) -> List[ManifestItem]:
    with open(abs_path, "r", encoding="utf-8") as fh:
        lines = fh.readlines()

    items: List[ManifestItem] = []
    has_clients = any(
        parse_kv(ln)[2] == "clients" and parse_kv(ln)[0] == 0
        for ln in lines
    )

    root_name = ""
    root_name_line: Optional[int] = None
    root_info = ""
    root_info_line: Optional[int] = None
    root_exe = ""
    root_exe_linux = ""

    cur_client_name = ""
    cur_client_name_line: Optional[int] = None
    cur_client_info = ""
    cur_client_info_line: Optional[int] = None
    cur_client_exe = ""
    cur_client_exe_linux = ""

    in_items = False
    items_indent = -1
    item_entry_indent = -1
    cur_item: Optional[ManifestItem] = None

    def flush_item() -> None:
        nonlocal cur_item
        if cur_item is not None:
            if (cur_item.url or cur_item.url_linux) and not cur_item.manual:
                items.append(cur_item)
            cur_item = None

    for idx, raw_line in enumerate(lines):
        indent, is_list, key, val = parse_kv(raw_line)
        if indent < 0:
            continue
        uval = unquote(val)

        if in_items:
            if indent < items_indent or (indent == items_indent and not is_list):
                flush_item()
                in_items = False
                items_indent = -1
                item_entry_indent = -1
            elif is_list and (item_entry_indent < 0 or indent == item_entry_indent):
                flush_item()
                item_entry_indent = indent
                cur_item = ManifestItem(
                    rel_path=rel_path,
                    abs_path=abs_path,
                    client_name=cur_client_name or root_name,
                    client_name_line=cur_client_name_line if cur_client_name else root_name_line,
                    client_info=cur_client_info or root_info,
                    client_info_line=cur_client_info_line if cur_client_info else root_info_line,
                    client_exe=cur_client_exe or root_exe,
                    client_exe_linux=cur_client_exe_linux or root_exe_linux,
                )

        if not in_items:
            if indent == 0 and not is_list:
                if key == "name":
                    root_name = uval
                    root_name_line = idx
                elif key == "info":
                    root_info = uval
                    root_info_line = idx
                elif key == "exe":
                    root_exe = uval
                elif key == "exe-linux":
                    root_exe_linux = uval
                elif key in ("items", "extras"):
                    in_items = True
                    items_indent = indent
                    item_entry_indent = -1
                    if key == "extras":
                        cur_client_name = ""
                        cur_client_name_line = None
                        cur_client_info = ""
                        cur_client_info_line = None
            elif has_clients and indent == 2 and is_list and key == "name":
                cur_client_name = uval
                cur_client_name_line = idx
                cur_client_info = ""
                cur_client_info_line = None
                cur_client_exe = ""
                cur_client_exe_linux = ""
            elif has_clients and indent == 4 and not is_list:
                if key == "info":
                    cur_client_info = uval
                    cur_client_info_line = idx
                elif key == "exe":
                    cur_client_exe = uval
                elif key == "exe-linux":
                    cur_client_exe_linux = uval
                elif key == "items":
                    in_items = True
                    items_indent = indent
                    item_entry_indent = -1
            continue

        if cur_item is None:
            continue

        if key == "name":
            cur_item.item_name = uval
            cur_item.item_name_line = idx
        elif key == "url":
            cur_item.url = uval
            cur_item.url_line = idx
        elif key == "sha256":
            cur_item.sha256 = uval.lower()
            cur_item.sha256_line = idx
        elif key == "url-linux":
            cur_item.url_linux = uval
            cur_item.url_linux_line = idx
        elif key == "sha256-linux":
            cur_item.sha256_linux = uval.lower()
            cur_item.sha256_linux_line = idx
        elif key in ("only", "only-linux"):
            cur_item.only_raw += " " + raw_line.strip()
        elif key in ("into", "into-linux"):
            cur_item.into_raw += " " + uval
        elif key in ("manual", "manual-windows", "manual-linux") and uval.lower() in ("yes", "true"):
            cur_item.manual = True

    flush_item()
    return items


class UpstreamClient:
    def __init__(self, token: str, timeout: float = 25.0) -> None:
        self._token = token
        self._timeout = timeout
        self._opener = build_https_opener(ALLOWED_META_HOSTS)
        self._gh_cache: Dict[str, Tuple[Optional[List[dict]], str]] = {}
        self._text_cache: Dict[str, Tuple[Optional[str], str]] = {}

    def fetch_text(self, url: str, headers: Optional[Dict[str, str]] = None) -> Tuple[Optional[str], str]:
        if url in self._text_cache and headers is None:
            return self._text_cache[url]
        hdrs = {"User-Agent": USER_AGENT}
        if headers:
            hdrs.update(headers)
        try:
            validate_fetch_url(url, ALLOWED_META_HOSTS)
            req = urllib.request.Request(url, headers=hdrs, method="GET")
            with self._opener.open(req, timeout=self._timeout) as resp:
                raw = resp.read(MAX_META_BYTES + 1)
                if len(raw) > MAX_META_BYTES:
                    res = (None, f"Response exceeded {MAX_META_BYTES} bytes for {url}")
                else:
                    txt = raw.decode("utf-8", errors="replace")
                    res = (txt, "")
        except urllib.error.HTTPError as exc:
            res = (None, f"HTTP {exc.code} for {url}")
        except Exception as exc:
            res = (None, f"Error for {url}: {exc}")
        if headers is None:
            self._text_cache[url] = res
        return res

    def github_releases(self, owner: str, repo: str) -> Tuple[Optional[List[dict]], str]:
        key = f"{owner.lower()}/{repo.lower()}"
        if key in self._gh_cache:
            return self._gh_cache[key]
        url = f"https://api.github.com/repos/{owner}/{repo}/releases?per_page=15"
        hdrs = {
            "User-Agent": USER_AGENT,
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
        }
        if self._token:
            hdrs["Authorization"] = f"Bearer {self._token}"
        body, err = self.fetch_text(url, headers=hdrs)
        if body is None:
            res = (None, err)
        else:
            try:
                data = json.loads(body)
                if isinstance(data, list):
                    res = (data, "")
                else:
                    res = (None, f"Unexpected JSON for {owner}/{repo}")
            except Exception as exc:
                res = (None, f"JSON parse error for {owner}/{repo}: {exc}")
        self._gh_cache[key] = res
        return res


def match_github_asset(old_asset: str, old_tag: str, new_tag: str, assets: List[dict]) -> Optional[dict]:
    """Match an asset in a newer GitHub release by exact name, tag/version swap, or date swap."""
    valid = [
        a for a in assets
        if isinstance(a, dict)
        and isinstance(a.get("name"), str)
        and is_supported_asset_name(a["name"])
    ]
    by_name = {a["name"]: a for a in valid}
    if old_asset in by_name:
        return by_name[old_asset]

    old_ver = old_tag.lstrip("vV")
    new_ver = new_tag.lstrip("vV")

    candidates = set()
    if old_tag and old_tag in old_asset:
        candidates.add(old_asset.replace(old_tag, new_tag))
    if old_ver and old_ver in old_asset:
        candidates.add(old_asset.replace(old_ver, new_ver))
        candidates.add(old_asset.replace(old_ver, new_tag))
    if old_ver and "-" in old_ver:
        dash_old = old_ver.replace(".", "-")
        dash_new = new_ver.replace(".", "-")
        if dash_old in old_asset:
            candidates.add(old_asset.replace(dash_old, dash_new))
    elif old_ver and "." in old_ver:
        dash_old = old_ver.replace(".", "-")
        dash_new = new_ver.replace(".", "-")
        if dash_old in old_asset:
            candidates.add(old_asset.replace(dash_old, dash_new))

    for cand in candidates:
        if cand in by_name:
            return by_name[cand]

    # Date-stamped asset fallback (for example TSE1.07_2026_10_25.zip -> TSE1.07_2027_01_10.zip).
    if DATE_TOKEN_RX.search(old_asset):
        parts = DATE_TOKEN_RX.split(old_asset)
        if len(parts) == 5:
            prefix, _, _, _, suffix = parts
            date_rx = re.compile(r"^" + re.escape(prefix) + r"_\d{4}_\d{2}_\d{2}" + re.escape(suffix) + r"$")
            hits = [a for a in valid if date_rx.match(a["name"])]
            if len(hits) == 1:
                return hits[0]

    return None


def extract_github_sha(asset: dict) -> str:
    dg = str(asset.get("digest") or "")
    if re.match(r"^sha256:[0-9a-fA-F]{64}$", dg):
        return dg[7:].lower()
    return ""


def check_github_item(item: ManifestItem, client: UpstreamClient, errors: List[str]) -> Optional[ProposedUpdate]:
    m_win = GH_PINNED_RX.match(item.url) if item.url else None
    m_lin = GH_PINNED_RX.match(item.url_linux) if item.url_linux else None
    if not m_win and not m_lin:
        return None
    if item.url and not m_win:
        return None
    if item.url_linux and not m_lin:
        return None

    primary = m_win or m_lin
    assert primary is not None
    owner, repo, old_tag, _ = primary.groups()
    if m_win and m_lin:
        if (
            m_win.group(1).lower() != m_lin.group(1).lower()
            or m_win.group(2).lower() != m_lin.group(2).lower()
            or m_win.group(3) != m_lin.group(3)
        ):
            return None

    releases, err = client.github_releases(owner, repo)
    if releases is None:
        errors.append(f"{item.rel_path} ({owner}/{repo}): {err}")
        return None

    stable = [
        r for r in releases
        if isinstance(r, dict)
        and not r.get("draft")
        and not r.get("prerelease")
        and isinstance(r.get("tag_name"), str)
        and r["tag_name"]
        and not is_rolling_tag(r["tag_name"])
    ]
    if not stable:
        return None

    for rel in stable:
        new_tag = str(rel["tag_name"])
        if not TAG_RX.match(new_tag) or not is_safe_yaml_scalar(new_tag):
            continue
        if new_tag == old_tag:
            # Already pinned to the newest matching stable release.
            return None
        assets = rel.get("assets") or []
        if not isinstance(assets, list):
            continue

        matched: List[AssetCandidate] = []
        ok = True
        if m_win:
            a_win = match_github_asset(m_win.group(4), old_tag, new_tag, assets)
            win_url = str(a_win.get("browser_download_url") or "") if a_win is not None else ""
            m_new_win = GH_PINNED_RX.match(win_url) if win_url else None
            if (
                a_win is None
                or m_new_win is None
                or not is_safe_yaml_scalar(win_url)
                or m_new_win.group(1).lower() != owner.lower()
                or m_new_win.group(2).lower() != repo.lower()
                or m_new_win.group(3) != new_tag
            ):
                ok = False
            else:
                matched.append(
                    AssetCandidate(
                        platform="windows",
                        old_url=item.url,
                        new_url=win_url,
                        old_sha=item.sha256,
                        expected_sha=extract_github_sha(a_win),
                        new_size=a_win.get("size") if isinstance(a_win.get("size"), int) else None,
                        url_line=item.url_line if item.url_line is not None else -1,
                        sha_line=item.sha256_line if item.sha256_line is not None else -1,
                    )
                )
        if ok and m_lin:
            a_lin = match_github_asset(m_lin.group(4), old_tag, new_tag, assets)
            lin_url = str(a_lin.get("browser_download_url") or "") if a_lin is not None else ""
            m_new_lin = GH_PINNED_RX.match(lin_url) if lin_url else None
            if (
                a_lin is None
                or m_new_lin is None
                or not is_safe_yaml_scalar(lin_url)
                or m_new_lin.group(1).lower() != owner.lower()
                or m_new_lin.group(2).lower() != repo.lower()
                or m_new_lin.group(3) != new_tag
            ):
                ok = False
            else:
                matched.append(
                    AssetCandidate(
                        platform="linux",
                        old_url=item.url_linux,
                        new_url=lin_url,
                        old_sha=item.sha256_linux,
                        expected_sha=extract_github_sha(a_lin),
                        new_size=a_lin.get("size") if isinstance(a_lin.get("size"), int) else None,
                        url_line=item.url_linux_line if item.url_linux_line is not None else -1,
                        sha_line=item.sha256_linux_line if item.sha256_linux_line is not None else -1,
                    )
                )

        if ok and matched:
            # Avoid downgrading if a release with an older version was published later.
            if version_key(new_tag) <= version_key(old_tag):
                return None
            return ProposedUpdate(
                item=item,
                provider=f"github:{owner}/{repo}",
                old_version=old_tag,
                new_version=new_tag,
                assets=matched,
            )

    return None


def check_openttd_item(item: ManifestItem, client: UpstreamClient, errors: List[str]) -> Optional[ProposedUpdate]:
    m_win = OPENTTD_RX.match(item.url) if item.url else None
    m_lin = OPENTTD_RX.match(item.url_linux) if item.url_linux else None
    if not m_win:
        return None
    old_ver = m_win.group(1)
    body, err = client.fetch_text("https://cdn.openttd.org/openttd-releases/latest.yaml")
    if body is None:
        errors.append(f"{item.rel_path} (openttd): {err}")
        return None
    m_latest = re.search(r"version:\s*([0-9]+(?:\.[0-9]+)+)", body)
    if not m_latest:
        return None
    new_ver = m_latest.group(1)
    if version_key(new_ver) <= version_key(old_ver):
        return None

    manifest_url = f"https://cdn.openttd.org/openttd-releases/{new_ver}/manifest.yaml"
    m_body, m_err = client.fetch_text(manifest_url)
    shas: Dict[str, str] = {}
    if m_body:
        cur_id = ""
        for ln in m_body.splitlines():
            mi = re.match(r"^\s*-\s*id:\s*(\S+)", ln)
            if mi:
                cur_id = mi.group(1)
            ms = re.match(r"^\s*sha256sum:\s*([0-9a-fA-F]{64})", ln)
            if ms and cur_id:
                shas[cur_id] = ms.group(1).lower()
    elif m_err:
        errors.append(f"{item.rel_path} (openttd manifest): {m_err}")
        return None

    assets: List[AssetCandidate] = []
    win_name = f"openttd-{new_ver}-{m_win.group(3)}"
    assets.append(
        AssetCandidate(
            platform="windows",
            old_url=item.url,
            new_url=f"https://cdn.openttd.org/openttd-releases/{new_ver}/{win_name}",
            old_sha=item.sha256,
            expected_sha=shas.get(win_name, ""),
            url_line=item.url_line if item.url_line is not None else -1,
            sha_line=item.sha256_line if item.sha256_line is not None else -1,
        )
    )
    if m_lin:
        lin_name = f"openttd-{new_ver}-{m_lin.group(3)}"
        assets.append(
            AssetCandidate(
                platform="linux",
                old_url=item.url_linux,
                new_url=f"https://cdn.openttd.org/openttd-releases/{new_ver}/{lin_name}",
                old_sha=item.sha256_linux,
                expected_sha=shas.get(lin_name, ""),
                url_line=item.url_linux_line if item.url_linux_line is not None else -1,
                sha_line=item.sha256_linux_line if item.sha256_linux_line is not None else -1,
            )
        )
    return ProposedUpdate(
        item=item,
        provider="cdn:cdn.openttd.org",
        old_version=old_ver,
        new_version=new_ver,
        assets=assets,
    )


def check_ddnet_item(item: ManifestItem, client: UpstreamClient, errors: List[str]) -> Optional[ProposedUpdate]:
    m_win = DDNET_RX.match(item.url) if item.url else None
    m_lin = DDNET_RX.match(item.url_linux) if item.url_linux else None
    if not m_win:
        return None
    old_ver = m_win.group(1)
    body, err = client.fetch_text("https://ddnet.org/downloads/")
    if body is None:
        errors.append(f"{item.rel_path} (ddnet): {err}")
        return None
    win_suffix = m_win.group(2)
    vers = sorted(
        set(re.findall(r"DDNet-([0-9]+(?:\.[0-9]+)+)-" + re.escape(win_suffix), body)),
        key=version_key,
    )
    if not vers:
        return None
    new_ver = vers[-1]
    if version_key(new_ver) <= version_key(old_ver):
        return None
    if m_lin and f"DDNet-{new_ver}-{m_lin.group(2)}" not in body:
        return None

    assets = [
        AssetCandidate(
            platform="windows",
            old_url=item.url,
            new_url=f"https://ddnet.org/downloads/DDNet-{new_ver}-{win_suffix}",
            old_sha=item.sha256,
            url_line=item.url_line if item.url_line is not None else -1,
            sha_line=item.sha256_line if item.sha256_line is not None else -1,
        )
    ]
    if m_lin:
        assets.append(
            AssetCandidate(
                platform="linux",
                old_url=item.url_linux,
                new_url=f"https://ddnet.org/downloads/DDNet-{new_ver}-{m_lin.group(2)}",
                old_sha=item.sha256_linux,
                url_line=item.url_linux_line if item.url_linux_line is not None else -1,
                sha_line=item.sha256_linux_line if item.sha256_linux_line is not None else -1,
            )
        )
    return ProposedUpdate(
        item=item,
        provider="cdn:ddnet.org",
        old_version=old_ver,
        new_version=new_ver,
        assets=assets,
    )


def check_yamagi_q2_item(item: ManifestItem, client: UpstreamClient, errors: List[str]) -> Optional[ProposedUpdate]:
    m_win = YAMAGI_Q2_RX.match(item.url) if item.url else None
    if not m_win:
        return None
    old_ver = m_win.group(1)
    body, err = client.fetch_text("https://deponie.yamagi.org/quake2/windows/")
    if body is None:
        errors.append(f"{item.rel_path} (yamagi): {err}")
        return None
    vers = sorted(
        set(re.findall(r'href="quake2-([0-9]+\.[0-9]+[a-z]?)\.zip"', body)),
        key=version_key,
    )
    if not vers:
        return None
    new_ver = vers[-1]
    if version_key(new_ver) <= version_key(old_ver):
        return None
    return ProposedUpdate(
        item=item,
        provider="cdn:deponie.yamagi.org",
        old_version=old_ver,
        new_version=new_ver,
        assets=[
            AssetCandidate(
                platform="windows",
                old_url=item.url,
                new_url=f"https://deponie.yamagi.org/quake2/windows/quake2-{new_ver}.zip",
                old_sha=item.sha256,
                url_line=item.url_line if item.url_line is not None else -1,
                sha_line=item.sha256_line if item.sha256_line is not None else -1,
            )
        ],
    )


def has_version_coupled_paths(upd: ProposedUpdate) -> str:
    old_v = upd.old_version.lstrip("vV")
    checks = [
        ("only", upd.item.only_raw),
        ("into", upd.item.into_raw),
        ("exe", upd.item.client_exe),
        ("exe-linux", upd.item.client_exe_linux),
    ]
    for field_name, val in checks:
        if val and (upd.old_version in val or (old_v and old_v in val)):
            return f"version-coupled {field_name} path contains {old_v}"
    return ""


def download_and_verify_asset(asset: AssetCandidate, timeout: float = 300.0) -> Tuple[bool, str]:
    if not is_allowed_candidate_url(asset.new_url):
        return False, "candidate URL failed strict allowlist validation"
    ext = archive_ext(asset.new_url)
    if not ext:
        return False, "unsupported archive extension"

    opener = build_https_opener(ALLOWED_DOWNLOAD_HOSTS)
    with tempfile.TemporaryDirectory(prefix="rehlsw_pin_") as td:
        fpath = os.path.join(td, "asset" + ext)
        h = hashlib.sha256()
        total = 0
        try:
            validate_fetch_url(asset.new_url, ALLOWED_DOWNLOAD_HOSTS)
            req = urllib.request.Request(asset.new_url, headers={"User-Agent": USER_AGENT})
            with opener.open(req, timeout=timeout) as resp, open(fpath, "wb") as out:
                cl = resp.headers.get("Content-Length")
                if cl and cl.isdigit() and int(cl) > MAX_ASSET_BYTES:
                    return False, f"asset Content-Length exceeded {MAX_ASSET_BYTES} bytes"
                while True:
                    chunk = resp.read(1024 * 1024)
                    if not chunk:
                        break
                    total += len(chunk)
                    if total > MAX_ASSET_BYTES:
                        return False, f"asset exceeded {MAX_ASSET_BYTES} byte limit"
                    out.write(chunk)
                    h.update(chunk)
        except Exception as exc:
            return False, f"download failed: {exc}"

        digest = h.hexdigest().lower()
        if asset.expected_sha and digest != asset.expected_sha.lower():
            return False, f"SHA-256 mismatch (computed {digest}, upstream {asset.expected_sha})"

        try:
            if ext == ".zip":
                with zipfile.ZipFile(fpath) as zf:
                    if not zf.infolist():
                        return False, "empty zip archive"
            elif ext in (".tar", ".tar.gz", ".tgz", ".tar.bz2", ".tar.xz"):
                with tarfile.open(fpath, "r:*") as tf:
                    if not tf.getmembers():
                        return False, "empty tar archive"
            elif ext == ".appimage":
                with open(fpath, "rb") as af:
                    if af.read(4) != b"\x7fELF":
                        return False, "AppImage is not an ELF binary"
        except Exception as exc:
            return False, f"archive validation failed: {exc}"

        asset.new_sha = digest
        asset.new_size = total
        return True, ""


def replace_version_in_text(text: str, old_ver: str, new_ver: str) -> str:
    old_plain = old_ver.lstrip("vV")
    new_plain = new_ver.lstrip("vV")
    if old_ver in text:
        return text.replace(old_ver, new_ver)
    if old_plain and old_plain in text:
        return text.replace(old_plain, new_plain)
    return text


def validate_proposed_update(upd: ProposedUpdate) -> str:
    if not TAG_RX.match(upd.new_version) or not is_safe_yaml_scalar(upd.new_version):
        return f"invalid candidate version: {sanitize_md_cell(upd.new_version)}"
    for asset in upd.assets:
        if not is_allowed_candidate_url(asset.new_url):
            return f"invalid candidate URL for {asset.platform}"
        if asset.new_sha and not re.match(r"^[0-9a-f]{64}$", asset.new_sha):
            return f"invalid computed SHA-256 for {asset.platform}"
    return ""


def apply_updates_to_file(abs_path: str, updates: List[ProposedUpdate]) -> None:
    with open(abs_path, "r", encoding="utf-8", newline="") as fh:
        lines = fh.readlines()

    for upd in updates:
        if upd.manual_reason:
            continue
        bad = validate_proposed_update(upd)
        if bad:
            raise ValueError(f"Refusing unsafe manifest update in {abs_path}: {bad}")
        item = upd.item
        win_size_mb: Optional[int] = None
        for asset in upd.assets:
            if asset.url_line >= 0:
                lines[asset.url_line] = lines[asset.url_line].replace(asset.old_url, asset.new_url, 1)
            if asset.sha_line >= 0 and asset.old_sha and asset.new_sha:
                lines[asset.sha_line] = lines[asset.sha_line].replace(asset.old_sha, asset.new_sha, 1)
            if asset.platform == "windows" and asset.new_size:
                win_size_mb = max(1, round(asset.new_size / (1024 * 1024)))

        if item.item_name_line is not None:
            ln = replace_version_in_text(lines[item.item_name_line], upd.old_version, upd.new_version)
            if win_size_mb is not None:
                ln = re.sub(r"\(\d+\s+MB\)", f"({win_size_mb} MB)", ln)
            lines[item.item_name_line] = ln

        if item.client_info_line is not None:
            lines[item.client_info_line] = replace_version_in_text(
                lines[item.client_info_line], upd.old_version, upd.new_version
            )

        if item.client_name_line is not None:
            old_plain = upd.old_version.lstrip("vV")
            if upd.old_version in item.client_name or (old_plain and old_plain in item.client_name):
                lines[item.client_name_line] = replace_version_in_text(
                    lines[item.client_name_line], upd.old_version, upd.new_version
                )

        upd.applied = True

    with open(abs_path, "w", encoding="utf-8", newline="") as fh:
        fh.writelines(lines)


def format_markdown(
    updates: List[ProposedUpdate],
    manual: List[ProposedUpdate],
    errors: List[str],
    scanned_files: int,
    scanned_items: int,
    dry_run: bool,
) -> str:
    lines: List[str] = []
    lines.append("# Client Pin Update Summary")
    lines.append("")
    mode = "dry-run" if dry_run else "apply"
    lines.append(
        f"Scanned {scanned_files} manifests ({scanned_items} pinned download items, mode: {mode}). "
        f"Updates ready: {len(updates)}. Manual review needed: {len(manual)}. Errors: {len(errors)}."
    )
    lines.append("")

    if updates:
        lines.append("## Updated Clients")
        lines.append("")
        lines.append("| Manifest | Client | Old | New | Platform | Bytes | SHA-256 |")
        lines.append("| --- | --- | --- | --- | --- | ---: | --- |")
        for upd in updates:
            cname = sanitize_md_cell(upd.item.client_name or upd.item.item_name)
            rel_path = sanitize_md_cell(upd.item.rel_path)
            old_v = sanitize_md_cell(upd.old_version)
            new_v = sanitize_md_cell(upd.new_version)
            for a in upd.assets:
                sha = sanitize_md_cell(a.new_sha or a.expected_sha or "pending")
                plat = sanitize_md_cell(a.platform)
                sz = str(a.new_size) if a.new_size is not None else "-"
                lines.append(
                    f"| `{rel_path}` | {cname} | `{old_v}` | "
                    f"`{new_v}` | {plat} | {sz} | `{sha}` |"
                )
        lines.append("")

    if manual:
        lines.append("## Manual Review Needed")
        lines.append("")
        lines.append("| Manifest | Client | Old | New | Reason |")
        lines.append("| --- | --- | --- | --- | --- |")
        for upd in manual:
            cname = sanitize_md_cell(upd.item.client_name or upd.item.item_name)
            rel_path = sanitize_md_cell(upd.item.rel_path)
            old_v = sanitize_md_cell(upd.old_version)
            new_v = sanitize_md_cell(upd.new_version)
            reason = sanitize_md_cell(upd.manual_reason)
            lines.append(
                f"| `{rel_path}` | {cname} | `{old_v}` | "
                f"`{new_v}` | {reason} |"
            )
        lines.append("")

    if errors:
        lines.append("## Lookup Errors")
        lines.append("")
        for err in errors:
            lines.append(f"- {sanitize_md_cell(err)}")
        lines.append("")

    if not updates and not manual and not errors:
        lines.append("All pinned client manifests are up to date.")
        lines.append("")

    return "\n".join(lines)


def parse_args(argv: Optional[Sequence[str]] = None) -> argparse.Namespace:
    p = argparse.ArgumentParser(
        description="Check and update pinned client manifests in data/gamedownloader/*.yml."
    )
    p.add_argument(
        "--root",
        default=os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..")),
        help="Repository root directory.",
    )
    p.add_argument(
        "--dry-run",
        action="store_true",
        help="Check upstream releases without modifying any manifest files.",
    )
    p.add_argument(
        "--check",
        action="store_true",
        help="Check mode: do not modify files, exit with code 2 when updates are found.",
    )
    p.add_argument(
        "--no-download",
        action="store_true",
        help="Skip downloading candidate assets in --dry-run or --check mode.",
    )
    p.add_argument(
        "--only",
        default="",
        help="Optional manifest filename filter (for example openttd.yml).",
    )
    p.add_argument(
        "--markdown",
        default="",
        help="Optional file path to write the Markdown summary.",
    )
    p.add_argument(
        "--timeout",
        type=float,
        default=25.0,
        help="Metadata HTTP timeout in seconds.",
    )
    return p.parse_args(argv)


def main(argv: Optional[Sequence[str]] = None) -> int:
    args = parse_args(argv)
    dry_run = args.dry_run or args.check
    if args.no_download and not dry_run:
        print("Error: --no-download is only allowed with --dry-run or --check.", file=sys.stderr)
        return 1

    token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN") or ""
    client = UpstreamClient(token=token, timeout=args.timeout)

    pattern = os.path.join(args.root, "data", "gamedownloader", "*.yml")
    manifest_paths = sorted(glob.glob(pattern))
    if args.only:
        manifest_paths = [p for p in manifest_paths if os.path.basename(p).lower() == args.only.lower()]

    all_items: List[ManifestItem] = []
    for abs_path in manifest_paths:
        rel_path = os.path.relpath(abs_path, args.root).replace("\\", "/")
        all_items.extend(parse_manifest_items(rel_path, abs_path))

    errors: List[str] = []
    ready: List[ProposedUpdate] = []
    manual: List[ProposedUpdate] = []

    for item in all_items:
        upd = (
            check_github_item(item, client, errors)
            or check_openttd_item(item, client, errors)
            or check_ddnet_item(item, client, errors)
            or check_yamagi_q2_item(item, client, errors)
        )
        if upd is None:
            continue

        invalid = validate_proposed_update(upd)
        if invalid:
            upd.manual_reason = invalid
            manual.append(upd)
            continue

        coupled = has_version_coupled_paths(upd)
        if coupled:
            upd.manual_reason = coupled
            manual.append(upd)
            continue

        if not args.no_download:
            dl_ok = True
            for asset in upd.assets:
                ok, err = download_and_verify_asset(asset)
                if not ok:
                    dl_ok = False
                    upd.manual_reason = f"{asset.platform}: {err}"
                    break
            if not dl_ok:
                manual.append(upd)
                continue

        ready.append(upd)

    if not dry_run and ready:
        by_file: Dict[str, List[ProposedUpdate]] = {}
        for upd in ready:
            by_file.setdefault(upd.item.abs_path, []).append(upd)
        for abs_path, file_updates in by_file.items():
            apply_updates_to_file(abs_path, file_updates)

    report = format_markdown(
        updates=ready,
        manual=manual,
        errors=errors,
        scanned_files=len(manifest_paths),
        scanned_items=len(all_items),
        dry_run=dry_run,
    )
    sys.stdout.write(report)

    if args.markdown:
        with open(args.markdown, "w", encoding="utf-8", newline="\n") as fh:
            fh.write(report)

    if args.check and (ready or manual):
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
