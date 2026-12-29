#!/usr/bin/env python3
"""Release validation helpers for Ferry: version parity, path-leak scan, and bundle smoke."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import plistlib
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
INFO_PLIST = ROOT / "Resources/Info.plist"


def read_info_version() -> tuple[str, str]:
    plist = plistlib.loads(INFO_PLIST.read_bytes())
    version = str(plist.get("CFBundleShortVersionString", "")).strip()
    build = str(plist.get("CFBundleVersion", "")).strip()
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        raise SystemExit(f"Invalid CFBundleShortVersionString in Info.plist: {version!r}")
    if not re.fullmatch(r"\d+", build):
        raise SystemExit(f"Invalid CFBundleVersion in Info.plist: {build!r}")
    return version, build


def cmd_versions(args: argparse.Namespace) -> int:
    version, build = read_info_version()
    for required in ("LICENSE", "ThirdPartyNotices/README.txt"):
        if not (ROOT / required).is_file():
            raise SystemExit(f"Missing required license file: {required}")
    if args.tag:
        expected = f"v{version}"
        if args.tag != expected:
            raise SystemExit(f"Release tag {args.tag!r} does not match Info.plist version {expected!r}")
    print(f"PASS versions check: v{version} (build {build})")
    return 0


def cmd_leak_check(args: argparse.Namespace) -> int:
    candidates: set[str] = set()
    for raw in (str(ROOT.resolve()), os.environ.get("HOME", "")):
        cleaned = raw.strip().rstrip("/")
        if cleaned and len(cleaned) >= 4:
            candidates.add(cleaned)
    failures: list[str] = []
    for path_str in args.files:
        path = Path(path_str)
        if not path.is_file():
            raise SystemExit(f"Binary not found for leak check: {path}")
        data = path.read_bytes()
        for needle in sorted(candidates):
            if needle.encode("utf-8") in data:
                failures.append(f"{path.name} contains build-machine path {needle!r}")
    if failures:
        for item in failures:
            print(f"FAIL leak check: {item}", file=sys.stderr)
        return 1
    print(f"PASS leak check: verified {len(args.files)} binary file(s) free of local host paths.")
    return 0


def run_checked(cmd: list[str]) -> str:
    proc = subprocess.run(cmd, text=True, capture_output=True)
    if proc.returncode != 0:
        raise SystemExit(f"Command failed ({proc.returncode}): {' '.join(cmd)}\n{proc.stderr}{proc.stdout}")
    return proc.stdout


def cmd_smoke(args: argparse.Namespace) -> int:
    app = Path(args.app).resolve()
    dist = Path(args.dist).resolve()
    version, _ = read_info_version()

    ferry_bin = app / "Contents/MacOS/Ferry"
    helper_bin = app / "Contents/Helpers/ferry-engine"
    libusb = app / "Contents/Frameworks/libusb-1.0.0.dylib"
    license_file = app / "Contents/Resources/Licenses/LICENSE"

    for required in (ferry_bin, helper_bin, libusb, license_file):
        if not required.is_file():
            raise SystemExit(f"Packaged bundle missing required file: {required}")

    app_plist = plistlib.loads((app / "Contents/Info.plist").read_bytes())
    if app_plist.get("CFBundleShortVersionString") != version:
        raise SystemExit("Packaged Info.plist version mismatch.")

    # Verify bundled libusb loading path
    otool_out = run_checked(["otool", "-L", str(helper_bin)])
    if "@executable_path/../Frameworks/libusb-1.0.0.dylib" not in otool_out:
        raise SystemExit(f"ferry-engine does not reference bundled libusb:\n{otool_out}")

    # Verify strict code signature
    run_checked(["codesign", "--verify", "--deep", "--strict", str(app)])

    # Verify ad-hoc builds never carry restricted com.apple.vm.device-access
    sig_info = subprocess.run(
        ["codesign", "-d", "--entitlements", ":-", str(helper_bin)],
        text=True,
        capture_output=True,
    )
    sig_flags = subprocess.run(
        ["codesign", "-dvv", str(helper_bin)],
        text=True,
        capture_output=True,
    )
    is_adhoc = "Signature=adhoc" in (sig_flags.stderr + sig_flags.stdout)
    if is_adhoc and "com.apple.vm.device-access" in sig_info.stdout:
        raise SystemExit("Ad-hoc ferry-engine must not carry restricted com.apple.vm.device-access entitlement.")

    # Verify SHA256SUMS integrity
    sums_file = dist / "SHA256SUMS"
    if not sums_file.is_file():
        raise SystemExit(f"Missing checksum file: {sums_file}")
    entries = [line.strip() for line in sums_file.read_text(encoding="utf-8").splitlines() if line.strip()]
    if not entries:
        raise SystemExit("SHA256SUMS is empty.")
    for line in entries:
        expected_hash, filename = line.split(None, 1)
        target = dist / filename.lstrip("*")
        if not target.is_file():
            raise SystemExit(f"Checksummed release file missing: {target}")
        actual = hashlib.sha256(target.read_bytes()).hexdigest()
        if actual != expected_hash:
            raise SystemExit(f"SHA-256 mismatch for {filename}: expected {expected_hash}, got {actual}")

    # Run a lightweight --demo connect smoke check on the bundled helper
    proc = subprocess.run(
        [str(helper_bin), "--demo"],
        input=json.dumps({"operation": "connect", "language": "en"}) + "\n",
        text=True,
        capture_output=True,
        timeout=30,
    )
    if proc.returncode != 0:
        raise SystemExit(f"Bundled helper demo smoke failed:\n{proc.stderr}{proc.stdout}")
    events = [json.loads(line) for line in proc.stdout.splitlines() if line.strip()]
    if not events or events[-1].get("type") != "connected":
        raise SystemExit(f"Unexpected bundled helper smoke response: {events}")

    print(f"PASS release smoke check: {app.name} v{version}, libusb rpath, codesign, SHA256SUMS, demo helper.")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Ferry release checks")
    sub = parser.add_subparsers(dest="command", required=True)

    p_ver = sub.add_parser("versions", help="Validate Info.plist version and optional git tag")
    p_ver.add_argument("--tag", default="", help="Git tag such as v0.0.2")
    p_ver.set_defaults(func=cmd_versions)

    p_leak = sub.add_parser("leak-check", help="Ensure binaries do not embed local build paths")
    p_leak.add_argument("files", nargs="+", help="Binary paths to scan")
    p_leak.set_defaults(func=cmd_leak_check)

    p_smoke = sub.add_parser("smoke", help="Validate built .app bundle, checksums, and bundled helper")
    p_smoke.add_argument("--app", default=str(ROOT / "dist/Ferry.app"))
    p_smoke.add_argument("--dist", default=str(ROOT / "dist"))
    p_smoke.set_defaults(func=cmd_smoke)

    args = parser.parse_args()
    return args.func(args)


if __name__ == "__main__":
    raise SystemExit(main())
