"""Standalone release manifest signer for reHLSW (zero third-party dependencies).

Usage:
  python -I tools/app/sign_release.py manifest VERSION BASEURL OUTDIR win-x64=FILE [linux-x64=FILE] [linux-arm64=FILE] [notes=FILE] [keyId=ID] [rotateKey=SPKI_B64]

Reads the P-256 private key PEM from environment variable REHLSW_UPDATE_KEY (fallback LB_UPDATE_KEY) only.
When REHLSW_CHECK_RELEASE_KEY=1 (fallback LB_CHECK_RELEASE_KEY=1), verifies the key matches releasePublicKey or
releaseBackupPublicKey in packages/rehlsw_platform/lib/src/updates/update_list.dart.
"""

from __future__ import annotations

import base64
import datetime
import hashlib
import hmac
import json
import os
import re
import sys
import urllib.parse

# NIST P-256 (secp256r1) parameters.
P = 0xFFFFFFFF00000001000000000000000000000000FFFFFFFFFFFFFFFFFFFFFFFF
A = P - 3
B = 0x5AC635D8AA3A93E7B3EBBD55769886BC651D06B0CC53B0F63BCE3C3E27D2604B
N = 0xFFFFFFFF00000000FFFFFFFFFFFFFFFFBCE6FAADA7179E84F3B9CAC2FC632551
GX = 0x6B17D1F2E12C4247F8BCE6E563A440F277037D812DEB33A0F4A13945D898C296
GY = 0x4FE342E2FE1A7F9B8EE7EB4A7C0F9E162BCE33576B315ECECBB6406837BF51F5

P256_OID = bytes([0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07])

SPKI_HEAD = bytes([
    0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01,
    0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00,
])

MAX_PAYLOAD = 48 * 1024
RIDS = ("win-x64", "linux-x64", "linux-arm64")
VERSION_RX = re.compile(r"^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,5}$")


def _point_add(p1, p2):
    if p1 is None:
        return p2
    if p2 is None:
        return p1
    x1, y1 = p1
    x2, y2 = p2
    if x1 == x2:
        if (y1 + y2) % P == 0:
            return None
        lam = ((3 * x1 * x1 + A) * pow(2 * y1, -1, P)) % P
    else:
        lam = ((y2 - y1) * pow(x2 - x1, -1, P)) % P
    x3 = (lam * lam - x1 - x2) % P
    y3 = (lam * (x1 - x3) - y1) % P
    return (x3, y3)


def _point_mul(k: int, point):
    res = None
    addend = point
    while k > 0:
        if k & 1:
            res = _point_add(res, addend)
        addend = _point_add(addend, addend)
        k >>= 1
    return res


def parse_p256_private_pem(pem: str) -> int:
    m = re.search(
        r"-----BEGIN (EC |)PRIVATE KEY-----([A-Za-z0-9+/=\s]+)-----END \1PRIVATE KEY-----",
        pem,
    )
    if not m:
        raise ValueError("REHLSW_UPDATE_KEY is not a P-256 private key")
    is_sec1 = m.group(1) == "EC "
    der = base64.b64decode(re.sub(r"\s+", "", m.group(2)))
    needle = bytes([0x02, 0x01, 0x01, 0x04, 0x20])
    idx = der.find(needle)
    if idx < 0 or idx + 37 > len(der):
        raise ValueError("REHLSW_UPDATE_KEY is not a P-256 private key")
    if is_sec1:
        # Require explicit P-256 curve OID on all SEC1 keys with parameters/trailing fields;
        # allow minimal 39-byte parameterless SEC1 fixtures.
        if not (idx == 2 and len(der) == 39 and der[0] == 0x30):
            if P256_OID not in der[idx + 37 :]:
                raise ValueError("REHLSW_UPDATE_KEY does not specify P-256 curve OID")
    else:
        if P256_OID not in der[:idx]:
            raise ValueError("REHLSW_UPDATE_KEY does not specify P-256 curve OID")
    d = int.from_bytes(der[idx + 5 : idx + 37], "big")
    if d <= 0 or d >= N:
        raise ValueError("REHLSW_UPDATE_KEY scalar out of range")
    return d


def public_spki_b64(d: int) -> str:
    q = _point_mul(d, (GX, GY))
    assert q is not None
    qx, qy = q
    spki = SPKI_HEAD + b"\x04" + qx.to_bytes(32, "big") + qy.to_bytes(32, "big")
    return base64.b64encode(spki).decode("ascii")


def parse_public_spki_b64(spki_b64: str):
    der = base64.b64decode(spki_b64, validate=True)
    if len(der) != 91 or der[:26] != SPKI_HEAD or der[26] != 0x04:
        raise ValueError("invalid P-256 SPKI public key")
    x = int.from_bytes(der[27:59], "big")
    y = int.from_bytes(der[59:91], "big")
    if (y * y - (x * x * x + A * x + B)) % P != 0:
        raise ValueError("public key point not on P-256")
    return (x, y)


def _rfc6979_k(d: int, h1: bytes) -> int:
    x = d.to_bytes(32, "big")
    h_int = int.from_bytes(h1, "big") % N
    h_bytes = h_int.to_bytes(32, "big")
    v = b"\x01" * 32
    k = b"\x00" * 32
    k = hmac.new(k, v + b"\x00" + x + h_bytes, hashlib.sha256).digest()
    v = hmac.new(k, v, hashlib.sha256).digest()
    k = hmac.new(k, v + b"\x01" + x + h_bytes, hashlib.sha256).digest()
    v = hmac.new(k, v, hashlib.sha256).digest()
    while True:
        v = hmac.new(k, v, hashlib.sha256).digest()
        cand = int.from_bytes(v, "big")
        if 1 <= cand < N:
            return cand
        k = hmac.new(k, v + b"\x00", hashlib.sha256).digest()
        v = hmac.new(k, v, hashlib.sha256).digest()


def sign_p256_p1363(data: bytes, d: int) -> bytes:
    h1 = hashlib.sha256(data).digest()
    z = int.from_bytes(h1, "big")
    k = _rfc6979_k(d, h1)
    pt = _point_mul(k, (GX, GY))
    assert pt is not None
    r = pt[0] % N
    if r == 0:
        raise RuntimeError("ECDSA r == 0")
    s = (pow(k, -1, N) * (z + r * d)) % N
    if s == 0:
        raise RuntimeError("ECDSA s == 0")
    return r.to_bytes(32, "big") + s.to_bytes(32, "big")


def verify_p256_p1363(data: bytes, sig: bytes, pub_point) -> bool:
    if len(sig) != 64:
        return False
    r = int.from_bytes(sig[:32], "big")
    s = int.from_bytes(sig[32:], "big")
    if not (1 <= r < N and 1 <= s < N):
        return False
    z = int.from_bytes(hashlib.sha256(data).digest(), "big")
    w = pow(s, -1, N)
    u1 = (z * w) % N
    u2 = (r * w) % N
    pt = _point_add(_point_mul(u1, (GX, GY)), _point_mul(u2, pub_point))
    if pt is None:
        return False
    return (pt[0] % N) == r


def _is_format_char(cp: int) -> bool:
    return (
        cp == 0xAD
        or (0x200B <= cp <= 0x200F)
        or (0x202A <= cp <= 0x202E)
        or (0x2060 <= cp <= 0x2064)
        or (0x2066 <= cp <= 0x206F)
        or cp == 0xFEFF
    )


def read_notes(text: str) -> list[dict[str, str]]:
    entries: list[tuple[str, list[str]]] = []
    seen: set[str] = set()
    for raw in text.splitlines():
        line = raw.rstrip()
        if line.startswith("## "):
            ver = line[3:].strip()
            if not VERSION_RX.match(ver):
                raise ValueError(f"not a version: {line}")
            if ver in seen:
                raise ValueError(f"version twice: {ver}")
            seen.add(ver)
            entries.append((ver, []))
        elif line.startswith("#"):
            continue
        elif entries:
            entries[-1][1].append(line)
    out: list[dict[str, str]] = []
    for ver, lines in entries[:20]:
        joined = "\n".join(lines).strip()
        cleaned = "".join(
            ch
            for ch in joined
            if ord(ch) == 10 or not (ord(ch) < 0x20 or (0x7F <= ord(ch) <= 0x9F) or _is_format_char(ord(ch)))
        )
        if len(cleaned) > 1500 or cleaned.count("\n") >= 40:
            raise ValueError(f"notes of {ver} are too long (1500 characters, 40 lines)")
        if cleaned:
            out.append({"version": ver, "text": cleaned})
    return out


def trusted_release_keys_from_repo(repo_root: str) -> set[str]:
    path = os.path.join(repo_root, "packages", "rehlsw_platform", "lib", "src", "updates", "update_list.dart")
    with open(path, "r", encoding="utf-8") as fh:
        src = fh.read()
    keys: set[str] = set()
    for name in ("releasePublicKey", "releaseBackupPublicKey"):
        m = re.search(rf"const\s+String\s+{name}\s*=\s*'([^']*)'\s*;", src)
        if m and m.group(1):
            keys.add(m.group(1))
    return keys


def write_releases(path: str, add: list[str]) -> int:
    have: list[str] = []
    if os.path.isfile(path):
        with open(path, "r", encoding="utf-8") as fh:
            have = [line.strip() for line in fh]
    merged = sorted(
        {v for v in (*have, *add) if VERSION_RX.match(v)},
        key=lambda v: tuple(int(x) for x in v.split(".")),
    )
    with open(path, "w", encoding="utf-8", newline="\n") as fh:
        fh.write("\n".join(merged) + "\n")
    return len(merged)


def main(argv: list[str]) -> int:
    if len(argv) < 5 or argv[0] != "manifest":
        sys.stderr.write(
            "usage: sign_release.py manifest VERSION BASEURL OUTDIR win-x64=FILE [linux-x64=FILE] [linux-arm64=FILE] [notes=FILE] [keyId=ID] [rotateKey=KEY]\n"
        )
        return 1
    version = argv[1]
    base_url = argv[2].rstrip("/")
    out_dir = argv[3]
    if not VERSION_RX.match(version):
        sys.stderr.write("version must be N.N.N\n")
        return 1
    if not base_url.startswith("https://") or any(ord(c) <= 0x20 or ord(c) == 0x7F for c in base_url):
        sys.stderr.write("base URL must use https:// without whitespace or control characters\n")
        return 1
    parsed_base = urllib.parse.urlsplit(base_url)
    if (
        parsed_base.scheme != "https"
        or not parsed_base.hostname
        or parsed_base.username is not None
        or parsed_base.password is not None
        or parsed_base.query
        or parsed_base.fragment
    ):
        sys.stderr.write("base URL must use https:// with a host and no userinfo\n")
        return 1

    files_map: dict[str, dict[str, object]] = {}
    notes: list[dict[str, str]] = []
    key_id = ""
    rotate_key = ""

    for arg in argv[4:]:
        if "=" not in arg:
            sys.stderr.write(f"expected key=value argument: {arg}\n")
            return 1
        k, v = arg.split("=", 1)
        if k == "notes":
            with open(v, "r", encoding="utf-8") as fh:
                notes = read_notes(fh.read())
        elif k == "keyId":
            key_id = v.strip()
        elif k == "rotateKey":
            rotate_key = v.strip()
            parse_public_spki_b64(rotate_key)
        else:
            if k not in RIDS:
                sys.stderr.write(f"unsupported rid: {k}\n")
                return 1
            if not os.path.isfile(v):
                sys.stderr.write(f"no such file: {v}\n")
                return 1
            with open(v, "rb") as fh:
                data = fh.read()
            files_map[k] = {
                "url": f"{base_url}/{urllib.parse.quote(os.path.basename(v), safe='')}",
                "size": len(data),
                "sha256": hashlib.sha256(data).hexdigest(),
            }

    if not files_map:
        sys.stderr.write("no program file given\n")
        return 1

    pem = os.environ.get("REHLSW_UPDATE_KEY") or os.environ.get("LB_UPDATE_KEY") or ""
    if not pem:
        sys.stderr.write("REHLSW_UPDATE_KEY (PEM of the private key) is not set\n")
        return 1

    d = parse_p256_private_pem(pem)
    pub_b64 = public_spki_b64(d)
    check_key = os.environ.get("REHLSW_CHECK_RELEASE_KEY") or os.environ.get("LB_CHECK_RELEASE_KEY") or ""
    if check_key == "1":
        repo_root = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
        trusted = trusted_release_keys_from_repo(repo_root)
        if pub_b64 not in trusted:
            sys.stderr.write("REHLSW_UPDATE_KEY public key does not match any key in releaseTrustedKeys\n")
            return 1

    now = datetime.datetime.now(datetime.timezone.utc)
    today = now.strftime("%Y-%m-%d")
    until = (now + datetime.timedelta(days=180)).strftime("%Y-%m-%dT%H:%M:%SZ")
    payload_obj: dict[str, object] = {
        "schema": 1,
        "version": version,
        "published": today,
        "until": until,
        "files": {k: files_map[k] for k in sorted(files_map.keys())},
        "notes": notes,
    }
    if rotate_key:
        payload_obj["rotateKey"] = rotate_key

    payload_bytes = json.dumps(payload_obj, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    if len(payload_bytes) > MAX_PAYLOAD:
        sys.stderr.write("payload exceeds 48 KiB limit: shorten notes\n")
        return 1

    sig_bytes = sign_p256_p1363(payload_bytes, d)
    pub_point = parse_public_spki_b64(pub_b64)
    if not verify_p256_p1363(payload_bytes, sig_bytes, pub_point):
        sys.stderr.write("self-verification failed\n")
        return 1

    envelope: dict[str, str] = {
        "payload": base64.b64encode(payload_bytes).decode("ascii"),
        "sig": base64.b64encode(sig_bytes).decode("ascii"),
    }
    if key_id:
        envelope["keyId"] = key_id

    text = json.dumps(envelope, separators=(",", ":"))
    os.makedirs(out_dir, exist_ok=True)
    out_json = os.path.join(out_dir, "update.json")
    with open(out_json, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(text)

    rel_count = write_releases(os.path.join(out_dir, "releases.txt"), [version, *[n["version"] for n in notes]])
    print(f"written {out_json} for {version}: {', '.join(sorted(files_map.keys()))}")
    print(f"written {os.path.join(out_dir, 'releases.txt')}: {rel_count} versions")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except Exception as exc:
        sys.stderr.write(f"{exc}\n")
        sys.exit(1)
