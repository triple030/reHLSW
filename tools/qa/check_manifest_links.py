"""Live HTTP link checker for reHLSW manifests, redistributables, and game files.

Scans data/gamedownloader/*.yml, data/redist/redist.yml, and data/games/*.yml
using Python standard library only. Checks every URL with HTTP HEAD and falls
back to Range GET (bytes=0-0) or streaming GET when servers reject HEAD.
Resolves GitHub release wildcard URLs via the GitHub Releases API, detects
dead links and HTTPS-to-HTTP downgrades, and flags unpinned rolling links.

Usage:
    python tools/qa/check_manifest_links.py [options]
"""

from __future__ import annotations

import argparse
import concurrent.futures
import glob
import json
import os
import re
import socket
import ssl
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import asdict, dataclass, field
from typing import Dict, List, Optional, Sequence, Tuple


URL_RX = re.compile(r"https?://[^\s\"'\)\]>]+")
GH_LATEST_RX = re.compile(
    r"^https://github\.com/([A-Za-z0-9._\-]{1,60})/([A-Za-z0-9._\-]{1,100})"
    r"/releases/latest/download/([A-Za-z0-9._\-+*]{1,160})$"
)
GH_TAG_RX = re.compile(
    r"^https://github\.com/([A-Za-z0-9._\-]{1,60})/([A-Za-z0-9._\-]{1,100})"
    r"/releases/download/([A-Za-z0-9._\-+%]{1,80})/([A-Za-z0-9._\-+*]{1,160})$"
)
ROLLING_TAG_RX = re.compile(
    r"^(continuous|nightly|latest|devbuild|dev|snapshot)", re.IGNORECASE
)
CONTENT_RANGE_RX = re.compile(r"^bytes\s+\d+-\d+/(\d+)$", re.IGNORECASE)
USER_AGENT = "reHLSW-link-check/1.0.0 (+https://github.com/triple030/reHLSW)"

# Official game homepages behind bot-filtering CDNs (such as Akamai HTTP/2
# gates) that drop non-browser HTTP/1.1 clients. Applied strictly to info or
# homepage keys ("page", "download"), never to binary download URLs.
BROWSER_GATED_PAGE_HOSTS = frozenset({
    "www.minecraft.net",
})
PAGE_ONLY_KEYS = frozenset({"page", "download"})
SHA_KEY_BY_URL_KEY = {
    "url": "sha256",
    "url-linux": "sha256-linux",
    "fallback-url": "fallback-sha256",
    "fallback-url-linux": "fallback-sha256-linux",
}


def is_browser_only_page(occ: "UrlOccurrence", res: "CheckResult") -> bool:
    if occ.key not in PAGE_ONLY_KEYS:
        return False
    if res.ok or res.downgraded:
        return False
    host = urllib.parse.urlsplit(occ.url).netloc.lower()
    if host not in BROWSER_GATED_PAGE_HOSTS:
        return False
    return res.status is None or res.status in (403, 429)


@dataclass
class UrlOccurrence:
    file: str
    line: int
    section: str
    key: str
    item_name: str
    url: str
    declared_sha256: str = ""
    declared_size: Optional[int] = None


@dataclass
class CheckResult:
    url: str
    resolved_url: str = ""
    status: Optional[int] = None
    method: str = ""
    final_url: str = ""
    content_length: Optional[int] = None
    downgraded: bool = False
    ok: bool = False
    error: str = ""
    warning: str = ""
    github_tag: str = ""
    github_digest: str = ""
    github_asset_name: str = ""
    redirect_chain: List[str] = field(default_factory=list)


def strip_inline_comment(line: str) -> str:
    """Return line text before any YAML comment outside quotes."""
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


def extract_urls_from_file(rel_path: str, abs_path: str, section: str) -> List[UrlOccurrence]:
    """Extract all non-comment HTTP(S) URLs and their YAML key/item context."""
    occurrences: List[UrlOccurrence] = []
    with open(abs_path, "r", encoding="utf-8", errors="replace") as fh:
        lines = fh.readlines()

    current_item = ""
    current_client = ""
    # Track pending item-level hashes/sizes by scanning nearby indented block.
    for idx, raw_line in enumerate(lines):
        lineno = idx + 1
        code_line = strip_inline_comment(raw_line).rstrip("\r\n")
        stripped = code_line.strip()
        if not stripped:
            continue

        # Track client/item/entry name for readable reporting.
        m_name = re.match(r"^(?:-\s+)?name:\s*(.+)$", stripped)
        if m_name:
            val = m_name.group(1).strip().strip("\"'")
            if code_line.startswith("  - name:") or code_line.startswith("name:"):
                current_client = val
                current_item = val
            else:
                current_item = val
        elif section == "redist" and re.match(r"^[a-z0-9_]+:\s*$", code_line):
            current_item = code_line.rstrip(":").strip()
        elif section == "games" and re.match(r"^title:\s*(.+)$", stripped):
            current_item = re.match(r"^title:\s*(.+)$", stripped).group(1).strip().strip("\"'")

        if "http://" not in code_line and "https://" not in code_line:
            continue

        # Identify YAML key on this line.
        key = ""
        m_key = re.match(r"^(?:-\s+)?([A-Za-z0-9_\-]+):\s*", stripped)
        if m_key:
            key = m_key.group(1)
        elif stripped.startswith("- "):
            key = "list-item"
        else:
            key = "value"

        # Inspect sibling lines in same item block for sha256 / size.
        declared_sha = ""
        declared_size: Optional[int] = None
        if key in SHA_KEY_BY_URL_KEY:
            sha_key = SHA_KEY_BY_URL_KEY[key]
            base_indent = len(code_line) - len(code_line.lstrip(" "))
            if stripped.startswith("- "):
                base_indent += 2
            # Scan backwards within the current item only.
            block_start = idx
            if not stripped.startswith("- "):
                for j in range(idx - 1, max(-1, idx - 16), -1):
                    sib = strip_inline_comment(lines[j]).rstrip("\r\n")
                    s_strip = sib.strip()
                    if not s_strip:
                        continue
                    s_indent = len(sib) - len(sib.lstrip(" "))
                    if s_strip.startswith("- "):
                        if s_indent < base_indent:
                            block_start = j
                        break
                    if s_indent < base_indent:
                        break
                    block_start = j
            for j in range(block_start, min(len(lines), idx + 16)):
                sib = strip_inline_comment(lines[j]).rstrip("\r\n")
                s_strip = sib.strip()
                if not s_strip:
                    continue
                if j > idx and s_strip.startswith("- "):
                    break
                s_indent = len(sib) - len(sib.lstrip(" "))
                if j > idx and s_indent < base_indent:
                    break
                m_sha = re.match(rf"^(?:-\s+)?{re.escape(sha_key)}:\s*(\S+)", s_strip)
                if m_sha:
                    declared_sha = m_sha.group(1).strip("\"'").lower()
                if key == "url":
                    m_sz = re.match(r"^(?:-\s+)?size:\s*(\d+)", s_strip)
                    if m_sz:
                        declared_size = int(m_sz.group(1))

        # Split masters lists on ';' before matching URLs so ';dp:...' is excluded.
        for match in URL_RX.finditer(code_line):
            raw_url = match.group(0)
            if ";" in raw_url:
                raw_url = raw_url.split(";", 1)[0]
            url = raw_url.rstrip(".,")
            context_name = current_item or current_client or os.path.basename(rel_path)
            occurrences.append(
                UrlOccurrence(
                    file=rel_path.replace("\\", "/"),
                    line=lineno,
                    section=section,
                    key=key,
                    item_name=context_name,
                    url=url,
                    declared_sha256=declared_sha,
                    declared_size=declared_size,
                )
            )
    return occurrences


def collect_occurrences(
    root: str,
    include_gamedownloader: bool = True,
    include_redist: bool = True,
    include_games: bool = True,
) -> List[UrlOccurrence]:
    out: List[UrlOccurrence] = []
    if include_gamedownloader:
        for abs_path in sorted(glob.glob(os.path.join(root, "data", "gamedownloader", "*.yml"))):
            rel = os.path.relpath(abs_path, root)
            out.extend(extract_urls_from_file(rel, abs_path, "gamedownloader"))
    if include_redist:
        redist_path = os.path.join(root, "data", "redist", "redist.yml")
        if os.path.isfile(redist_path):
            rel = os.path.relpath(redist_path, root)
            out.extend(extract_urls_from_file(rel, redist_path, "redist"))
    if include_games:
        for abs_path in sorted(glob.glob(os.path.join(root, "data", "games", "*.yml"))):
            rel = os.path.relpath(abs_path, root)
            out.extend(extract_urls_from_file(rel, abs_path, "games"))
    return out


def asset_name_matches(pattern: str, name: str) -> bool:
    """Match wildcard pattern using rehlsw_core's exact '*' matching semantics."""
    parts = pattern.split("*")
    if len(parts) == 1:
        return pattern == name
    if not name.startswith(parts[0]) or not name.endswith(parts[-1]):
        return False
    if len(name) < len(parts[0]) + len(parts[-1]):
        return False
    pos = len(parts[0])
    end = len(name) - len(parts[-1])
    for part in parts[1:-1]:
        if not part:
            continue
        found = name.find(part, pos)
        if found < 0 or found + len(part) > end:
            return False
        pos = found + len(part)
    return True


class _TrackingRedirectHandler(urllib.request.HTTPRedirectHandler):
    max_redirections = 10

    def __init__(self, hops: List[str], downgrade_flag: List[bool]) -> None:
        super().__init__()
        self._hops = hops
        self._downgrade_flag = downgrade_flag

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        cur_url = req.full_url
        resolved = urllib.parse.urljoin(cur_url, newurl)
        cur_scheme = urllib.parse.urlsplit(cur_url).scheme.lower()
        new_scheme = urllib.parse.urlsplit(resolved).scheme.lower()
        if cur_scheme == "https" and new_scheme == "http":
            self._downgrade_flag[0] = True
        self._hops.append(resolved)
        return super().redirect_request(req, fp, code, msg, headers, resolved)


class HostLimiter:
    """Limits concurrent requests per host and enforces polite spacing."""

    def __init__(self, per_host: int = 2, min_interval: float = 0.15) -> None:
        self._per_host = per_host
        self._min_interval = min_interval
        self._lock = threading.Lock()
        self._sems: Dict[str, threading.Semaphore] = {}
        self._last: Dict[str, float] = {}

    def acquire(self, host: str) -> threading.Semaphore:
        with self._lock:
            sem = self._sems.get(host)
            if sem is None:
                sem = threading.Semaphore(self._per_host)
                self._sems[host] = sem
        sem.acquire()
        with self._lock:
            now = time.monotonic()
            prev = self._last.get(host, 0.0)
            wait = self._min_interval - (now - prev)
            self._last[host] = max(now, prev + self._min_interval)
        if wait > 0:
            time.sleep(wait)
        return sem


class GitHubReleaseCache:
    """Thread-safe cache of GitHub Releases API JSON payloads."""

    def __init__(self, token: str, timeout: float, limiter: HostLimiter) -> None:
        self._token = token
        self._timeout = timeout
        self._limiter = limiter
        self._lock = threading.Lock()
        self._cache: Dict[str, Tuple[Optional[dict], str]] = {}

    def get_release(self, owner: str, repo: str, tag: str = "") -> Tuple[Optional[dict], str]:
        key = f"{owner}/{repo}@{tag or 'latest'}"
        with self._lock:
            if key in self._cache:
                return self._cache[key]

        if tag:
            enc_tag = urllib.parse.quote(tag, safe="")
            api_url = f"https://api.github.com/repos/{owner}/{repo}/releases/tags/{enc_tag}"
        else:
            api_url = f"https://api.github.com/repos/{owner}/{repo}/releases/latest"

        headers = {
            "User-Agent": USER_AGENT,
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
        }
        if self._token:
            headers["Authorization"] = f"Bearer {self._token}"

        sem = self._limiter.acquire("api.github.com")
        try:
            req = urllib.request.Request(api_url, headers=headers, method="GET")
            with urllib.request.urlopen(req, timeout=self._timeout) as resp:
                data = json.loads(resp.read().decode("utf-8", errors="replace"))
                result = (data, "")
        except urllib.error.HTTPError as exc:
            result = (None, f"GitHub API HTTP {exc.code} for {api_url}")
        except Exception as exc:
            result = (None, f"GitHub API error for {api_url}: {exc}")
        finally:
            sem.release()

        with self._lock:
            self._cache[key] = result
        return result


def _parse_content_length(headers) -> Optional[int]:
    cr = headers.get("Content-Range")
    if cr:
        m = CONTENT_RANGE_RX.match(cr.strip())
        if m:
            return int(m.group(1))
    cl = headers.get("Content-Length")
    if cl and cl.strip().isdigit():
        return int(cl.strip())
    return None


def _single_http_probe(
    url: str,
    method: str,
    timeout: float,
    extra_headers: Optional[Dict[str, str]] = None,
) -> Tuple[Optional[int], str, Optional[int], bool, List[str], str]:
    hops: List[str] = [url]
    downgrade_flag = [False]
    handler = _TrackingRedirectHandler(hops, downgrade_flag)
    opener = urllib.request.build_opener(handler)

    headers = {
        "User-Agent": USER_AGENT,
        "Accept": "*/*",
    }
    if extra_headers:
        headers.update(extra_headers)

    req = urllib.request.Request(url, headers=headers, method=method)
    try:
        with opener.open(req, timeout=timeout) as resp:
            status = getattr(resp, "status", resp.getcode())
            final_url = resp.geturl()
            length = _parse_content_length(resp.headers)
            if method == "GET":
                # Read at most 64 bytes to verify body stream opens, then close.
                try:
                    resp.read(64)
                except Exception:
                    pass
            return status, final_url, length, downgrade_flag[0], hops, ""
    except urllib.error.HTTPError as exc:
        final_url = exc.geturl() if hasattr(exc, "geturl") else hops[-1]
        length = _parse_content_length(exc.headers) if exc.headers else None
        return exc.code, final_url, length, downgrade_flag[0], hops, f"HTTP {exc.code}"
    except ssl.SSLError as exc:
        return None, hops[-1], None, downgrade_flag[0], hops, f"TLS error: {exc}"
    except socket.timeout:
        return None, hops[-1], None, downgrade_flag[0], hops, "Timeout"
    except urllib.error.URLError as exc:
        reason = exc.reason
        if isinstance(reason, socket.timeout):
            return None, hops[-1], None, downgrade_flag[0], hops, "Timeout"
        if isinstance(reason, ssl.SSLError):
            return None, hops[-1], None, downgrade_flag[0], hops, f"TLS error: {reason}"
        return None, hops[-1], None, downgrade_flag[0], hops, f"URL error: {reason}"
    except Exception as exc:
        return None, hops[-1], None, downgrade_flag[0], hops, f"Error: {exc}"


def probe_url(
    url: str,
    timeout: float,
    retries: int,
    limiter: HostLimiter,
    gh_cache: GitHubReleaseCache,
    check_github_api: bool = True,
) -> CheckResult:
    res = CheckResult(url=url)
    target_url = url
    warnings: List[str] = []

    m_latest = GH_LATEST_RX.match(url)
    m_tag = GH_TAG_RX.match(url)

    if m_latest:
        owner, repo, pattern = m_latest.group(1), m_latest.group(2), m_latest.group(3)
        warnings.append("unpinned /releases/latest/download/ URL")
        if "*" in pattern or check_github_api:
            data, err = gh_cache.get_release(owner, repo)
            if data is not None:
                res.github_tag = str(data.get("tag_name") or "")
                assets = data.get("assets") or []
                matches = [
                    a for a in assets
                    if isinstance(a, dict)
                    and isinstance(a.get("name"), str)
                    and asset_name_matches(pattern, a["name"])
                ]
                if len(matches) == 1:
                    asset = matches[0]
                    res.github_asset_name = str(asset.get("name") or "")
                    dl = str(asset.get("browser_download_url") or "")
                    dg = str(asset.get("digest") or "")
                    if re.match(r"^sha256:[0-9a-fA-F]{64}$", dg):
                        res.github_digest = dg[7:].lower()
                    if dl:
                        res.resolved_url = dl
                        target_url = dl
                elif "*" in pattern:
                    res.error = (
                        f"Wildcard '{pattern}' matched {len(matches)} assets in "
                        f"{owner}/{repo} latest ({res.github_tag})"
                    )
                    res.warning = "; ".join(warnings)
                    return res
            elif "*" in pattern:
                res.error = err or f"Failed to resolve wildcard URL via GitHub API"
                res.warning = "; ".join(warnings)
                return res
    elif m_tag:
        owner, repo, tag_raw, pattern = (
            m_tag.group(1),
            m_tag.group(2),
            m_tag.group(3),
            m_tag.group(4),
        )
        tag = urllib.parse.unquote(tag_raw)
        if ROLLING_TAG_RX.match(tag):
            warnings.append(f"rolling GitHub release tag '{tag}'")
        if "*" in pattern or check_github_api:
            data, err = gh_cache.get_release(owner, repo, tag)
            if data is not None:
                res.github_tag = str(data.get("tag_name") or tag)
                assets = data.get("assets") or []
                matches = [
                    a for a in assets
                    if isinstance(a, dict)
                    and isinstance(a.get("name"), str)
                    and asset_name_matches(pattern, a["name"])
                ]
                if len(matches) == 1:
                    asset = matches[0]
                    res.github_asset_name = str(asset.get("name") or "")
                    dl = str(asset.get("browser_download_url") or "")
                    dg = str(asset.get("digest") or "")
                    if re.match(r"^sha256:[0-9a-fA-F]{64}$", dg):
                        res.github_digest = dg[7:].lower()
                    if dl and "*" in pattern:
                        res.resolved_url = dl
                        target_url = dl
                elif "*" in pattern:
                    res.error = (
                        f"Wildcard '{pattern}' matched {len(matches)} assets in "
                        f"{owner}/{repo} tag {tag}"
                    )
                    res.warning = "; ".join(warnings)
                    return res
            elif "*" in pattern:
                res.error = err or f"Failed to resolve wildcard URL via GitHub API"
                res.warning = "; ".join(warnings)
                return res

    if urllib.parse.urlsplit(target_url).scheme.lower() == "http":
        warnings.append("plain HTTP URL")

    host = urllib.parse.urlsplit(target_url).netloc.lower()

    for attempt in range(retries + 1):
        sem = limiter.acquire(host)
        try:
            status, final_url, length, downgraded, hops, err = _single_http_probe(
                target_url, "HEAD", timeout
            )
            method = "HEAD"

            need_fallback = (
                status in (400, 403, 404, 405, 501)
                or (status is not None and 200 <= status < 300 and length is None)
                or (status is None and "Remote end closed connection" in err)
            )
            if need_fallback:
                r_status, r_final, r_len, r_down, r_hops, r_err = _single_http_probe(
                    target_url, "GET", timeout, extra_headers={"Range": "bytes=0-0"}
                )
                if r_status in (200, 206):
                    status, final_url, length, downgraded, hops, err = (
                        r_status,
                        r_final,
                        r_len if r_len is not None else length,
                        downgraded or r_down,
                        r_hops,
                        "",
                    )
                    method = "GET-RANGE"
                elif r_status in (400, 404, 405, 416, 501) or (status in (400, 403, 404, 405, 501)):
                    g_status, g_final, g_len, g_down, g_hops, g_err = _single_http_probe(
                        target_url, "GET", timeout
                    )
                    if g_status is not None and (200 <= g_status < 300 or status in (400, 403, 404, 405, 501)):
                        status, final_url, length, downgraded, hops, err = (
                            g_status,
                            g_final,
                            g_len if g_len is not None else length,
                            downgraded or g_down,
                            g_hops,
                            g_err,
                        )
                        method = "GET"
        finally:
            sem.release()

        is_transient = (
            status in (429, 500, 502, 503, 504)
            or (status is None and ("Timeout" in err or "reset" in err.lower()))
        )
        if not is_transient or attempt == retries:
            res.status = status
            res.method = method
            res.final_url = final_url
            res.content_length = length
            res.downgraded = downgraded
            res.redirect_chain = hops
            res.ok = status is not None and 200 <= status < 300
            res.error = "" if res.ok else (err or f"HTTP {status}")
            if downgraded:
                warnings.append("HTTPS-to-HTTP downgrade")
            res.warning = "; ".join(warnings)
            return res

        time.sleep(1.5 * (2 ** attempt))

    return res


def sha_mismatch(occ: UrlOccurrence, r: CheckResult) -> bool:
    """The client file's sha256 differs from the digest GitHub lists for the asset: a failure."""
    return bool(
        occ.declared_sha256
        and len(occ.declared_sha256) == 64
        and r.github_digest
        and occ.declared_sha256 != r.github_digest
    )


def format_markdown(rows: List[Tuple[UrlOccurrence, CheckResult]], strict_downgrade: bool) -> str:
    total = len(rows)
    browser_only = [(occ, r) for occ, r in rows if is_browser_only_page(occ, r)]
    failed = [
        (occ, r)
        for occ, r in rows
        if ((not r.ok) and not is_browser_only_page(occ, r))
        or (strict_downgrade and r.downgraded)
    ]
    downgrades = [(occ, r) for occ, r in rows if r.downgraded]
    unpinned = [(occ, r) for occ, r in rows if "unpinned" in r.warning or "rolling" in r.warning]
    sha_mismatches = [(occ, r) for occ, r in rows if sha_mismatch(occ, r)]

    lines: List[str] = []
    lines.append("# Manifest Link Check Report")
    lines.append("")
    lines.append(
        f"Checked {total} URL occurrences across manifests. "
        f"Failures: {len(failed)}. Browser-only pages: {len(browser_only)}. "
        f"HTTPS-to-HTTP downgrades: {len(downgrades)}. "
        f"Rolling/unpinned GitHub URLs: {len(unpinned)}. "
        f"GitHub SHA-256 mismatches: {len(sha_mismatches)}."
    )
    lines.append("")

    if browser_only:
        lines.append("## Browser-Only Official Homepages (Warning)")
        lines.append("")
        lines.append("| File | Line | Key | Item | URL | Note |")
        lines.append("| --- | --- | --- | --- | --- | --- |")
        for occ, r in browser_only:
            err = r.error.replace("|", "/")
            lines.append(
                f"| `{occ.file}` | {occ.line} | `{occ.key}` | {occ.item_name} | "
                f"{occ.url} | BROWSER_ONLY ({err}) |"
            )
        lines.append("")

    if failed:
        lines.append("## Failures")
        lines.append("")
        lines.append("| File | Line | Key | Item | URL | Status | Method | Downgrade | Error |")
        lines.append("| --- | --- | --- | --- | --- | --- | --- | --- | --- |")
        for occ, r in failed:
            st = str(r.status) if r.status is not None else "ERR"
            dg = "yes" if r.downgraded else "no"
            err = r.error.replace("|", "/")
            lines.append(
                f"| `{occ.file}` | {occ.line} | `{occ.key}` | {occ.item_name} | "
                f"{occ.url} | {st} | {r.method} | {dg} | {err} |"
            )
        lines.append("")

    if sha_mismatches:
        lines.append("## GitHub SHA-256 Digest Mismatches")
        lines.append("")
        lines.append("| File | Line | Key | Item | Declared SHA-256 | GitHub Digest |")
        lines.append("| --- | --- | --- | --- | --- | --- |")
        for occ, r in sha_mismatches:
            lines.append(
                f"| `{occ.file}` | {occ.line} | `{occ.key}` | {occ.item_name} | "
                f"`{occ.declared_sha256}` | `{r.github_digest}` |"
            )
        lines.append("")

    if unpinned:
        lines.append("## Unpinned or Rolling GitHub URLs")
        lines.append("")
        lines.append("| File | Line | Key | Item | URL | Tag | GitHub Digest | Note |")
        lines.append("| --- | --- | --- | --- | --- | --- | --- | --- |")
        for occ, r in unpinned:
            dg = f"`{r.github_digest[:16]}...`" if r.github_digest else "none"
            lines.append(
                f"| `{occ.file}` | {occ.line} | `{occ.key}` | {occ.item_name} | "
                f"{occ.url} | `{r.github_tag or '-'}` | {dg} | {r.warning} |"
            )
        lines.append("")

    return "\n".join(lines) + "\n"


def format_text(rows: List[Tuple[UrlOccurrence, CheckResult]], strict_downgrade: bool) -> str:
    out: List[str] = []
    failed = 0
    browser_only = 0
    downgrades = 0
    warnings = 0
    for occ, r in rows:
        b_only = is_browser_only_page(occ, r)
        mismatch = sha_mismatch(occ, r)
        is_fail = ((not r.ok) and not b_only) or (strict_downgrade and r.downgraded) or mismatch
        if is_fail:
            failed += 1
        if b_only:
            browser_only += 1
            warnings += 1
        if r.downgraded:
            downgrades += 1
        if r.warning:
            warnings += 1
        if is_fail:
            st = str(r.status) if r.status is not None else "ERR"
            out.append(
                f"FAIL [{st} {r.method}] {occ.file}:{occ.line} ({occ.key}) {occ.url}"
                f" -> {r.final_url or '-'} | {r.error}"
                + (" [HTTPS->HTTP DOWNGRADE]" if r.downgraded else "")
                + (
                    f" [SHA-256 MISMATCH declared={occ.declared_sha256} github={r.github_digest}]"
                    if mismatch
                    else ""
                )
            )
        elif b_only:
            out.append(
                f"BROWSER_ONLY [{r.method}] {occ.file}:{occ.line} ({occ.key}) {occ.url}"
                f" | known bot-filtered homepage ({r.error})"
            )
        elif r.warning:
            out.append(
                f"WARN [{r.status} {r.method}] {occ.file}:{occ.line} ({occ.key}) {occ.url}"
                f" | {r.warning}"
                + (f" (tag={r.github_tag})" if r.github_tag else "")
            )
    out.append(
        f"SUMMARY: total={len(rows)} ok={len(rows) - failed - browser_only} "
        f"browser_only={browser_only} failed={failed} "
        f"downgrades={downgrades} warnings={warnings}"
    )
    return "\n".join(out) + "\n"


def parse_args(argv: Optional[Sequence[str]] = None) -> argparse.Namespace:
    p = argparse.ArgumentParser(
        description="Check all URLs in reHLSW gamedownloader, redist, and game manifests."
    )
    p.add_argument(
        "--root",
        default=os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..")),
        help="Repository root directory (default: auto-detected).",
    )
    p.add_argument("--timeout", type=float, default=20.0, help="Per-request timeout in seconds.")
    p.add_argument("--retries", type=int, default=2, help="Retry count for transient errors.")
    p.add_argument("--concurrency", type=int, default=12, help="Max concurrent worker threads.")
    p.add_argument("--json", dest="json_out", default="", help="Write full JSON report to path (or '-' for stdout).")
    p.add_argument("--markdown", dest="md_out", default="", help="Write Markdown summary to path (or '-' for stdout).")
    p.add_argument(
        "--strict-downgrade",
        action="store_true",
        default=True,
        help="Fail on any HTTPS-to-HTTP redirect downgrade (enabled by default).",
    )
    p.add_argument(
        "--allow-downgrade",
        action="store_true",
        default=False,
        help="Do not fail exit code on HTTPS-to-HTTP downgrades.",
    )
    p.add_argument("--no-gamedownloader", action="store_true", help="Skip data/gamedownloader/*.yml.")
    p.add_argument("--no-redist", action="store_true", help="Skip data/redist/redist.yml.")
    p.add_argument("--no-games", action="store_true", help="Skip data/games/*.yml.")
    p.add_argument(
        "--no-github-api",
        action="store_true",
        help="Skip GitHub Releases API lookup for non-wildcard GitHub release URLs.",
    )
    return p.parse_args(argv)


def main(argv: Optional[Sequence[str]] = None) -> int:
    args = parse_args(argv)
    strict_downgrade = args.strict_downgrade and not args.allow_downgrade
    token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN") or ""

    occurrences = collect_occurrences(
        args.root,
        include_gamedownloader=not args.no_gamedownloader,
        include_redist=not args.no_redist,
        include_games=not args.no_games,
    )
    unique_urls = sorted({occ.url for occ in occurrences})

    limiter = HostLimiter(per_host=2, min_interval=0.15)
    gh_cache = GitHubReleaseCache(token=token, timeout=args.timeout, limiter=limiter)
    results_by_url: Dict[str, CheckResult] = {}

    page_only_urls = {
        u
        for u in unique_urls
        if urllib.parse.urlsplit(u).netloc.lower() in BROWSER_GATED_PAGE_HOSTS
        and all(occ.key in PAGE_ONLY_KEYS for occ in occurrences if occ.url == u)
    }

    with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, args.concurrency)) as pool:
        futs = {
            pool.submit(
                probe_url,
                u,
                min(args.timeout, 8.0) if u in page_only_urls else args.timeout,
                0 if u in page_only_urls else args.retries,
                limiter,
                gh_cache,
                not args.no_github_api,
            ): u
            for u in unique_urls
        }
        for fut in concurrent.futures.as_completed(futs):
            u = futs[fut]
            try:
                results_by_url[u] = fut.result()
            except Exception as exc:
                results_by_url[u] = CheckResult(url=u, ok=False, error=f"Worker error: {exc}")

    rows = [(occ, results_by_url[occ.url]) for occ in occurrences]

    if args.json_out:
        payload = {
            "total": len(rows),
            "unique_urls": len(unique_urls),
            "entries": [
                {
                    "occurrence": asdict(occ),
                    "result": asdict(res),
                }
                for occ, res in rows
            ],
        }
        js = json.dumps(payload, indent=2) + "\n"
        if args.json_out == "-":
            sys.stdout.write(js)
        else:
            with open(args.json_out, "w", encoding="utf-8") as fh:
                fh.write(js)

    if args.md_out:
        md = format_markdown(rows, strict_downgrade=strict_downgrade)
        if args.md_out == "-":
            sys.stdout.write(md)
        else:
            with open(args.md_out, "w", encoding="utf-8") as fh:
                fh.write(md)

    if args.json_out != "-" and args.md_out != "-":
        sys.stdout.write(format_text(rows, strict_downgrade=strict_downgrade))

    has_failure = any(
        ((not r.ok) and not is_browser_only_page(occ, r))
        or (strict_downgrade and r.downgraded)
        or sha_mismatch(occ, r)
        for occ, r in rows
    )
    return 1 if has_failure else 0


if __name__ == "__main__":
    raise SystemExit(main())
