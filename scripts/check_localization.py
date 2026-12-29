#!/usr/bin/env python3
"""Static localization, placeholder, and Info.plist consistency checker for Ferry."""
from __future__ import annotations

import json
import plistlib
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SWIFT_SOURCES = ROOT / "Sources"
SWIFT_STRINGS_DIR = ROOT / "Sources/FerryCore/Resources"
INFOPLIST_STRINGS_DIR = ROOT / "Resources/Localizations"
INFO_PLIST = ROOT / "Resources/Info.plist"
GO_ROOT = ROOT / "engine"
GO_LOCALES_DIR = GO_ROOT / "internal/i18n/locales"

SWIFT_PLACEHOLDER_RE = re.compile(r"%(?:\d+\$)?[@dDuUxXoOfeEgGcCsSpaAF]|%%")
GO_PLACEHOLDER_RE = re.compile(r"%(?:\[\d+\])?[+#\- 0]*(?:\*|\d+)?(?:\.(?:\*|\d+))?[vTtbcdoOqxXUeEfFgGspw]|%%")


def unescape_strings_literal(raw: str) -> str:
    out: list[str] = []
    i = 0
    while i < len(raw):
        ch = raw[i]
        if ch == "\\" and i + 1 < len(raw):
            nxt = raw[i + 1]
            mapping = {"n": "\n", "r": "\r", "t": "\t", '"': '"', "\\": "\\"}
            out.append(mapping.get(nxt, nxt))
            i += 2
        else:
            out.append(ch)
            i += 1
    return "".join(out)


def parse_strings_file(path: Path) -> dict[str, str]:
    text = path.read_text(encoding="utf-8")
    # Strip /* ... */ comments outside string literals
    entries: dict[str, str] = {}
    i = 0
    n = len(text)

    def skip_ws_and_comments() -> None:
        nonlocal i
        while i < n:
            if text[i].isspace():
                i += 1
            elif text.startswith("/*", i):
                end = text.find("*/", i + 2)
                if end == -1:
                    raise ValueError(f"{path}: unterminated block comment")
                i = end + 2
            elif text.startswith("//", i):
                end = text.find("\n", i + 2)
                i = n if end == -1 else end + 1
            else:
                break

    def read_quoted() -> str:
        nonlocal i
        if i >= n or text[i] != '"':
            raise ValueError(f"{path}: expected '\"' at offset {i}")
        i += 1
        start = i
        buf: list[str] = []
        while i < n:
            ch = text[i]
            if ch == "\\" and i + 1 < n:
                buf.append(text[i : i + 2])
                i += 2
            elif ch == '"':
                i += 1
                return unescape_strings_literal("".join(buf))
            else:
                buf.append(ch)
                i += 1
        raise ValueError(f"{path}: unterminated string literal starting at {start}")

    while True:
        skip_ws_and_comments()
        if i >= n:
            break
        key = read_quoted()
        skip_ws_and_comments()
        if i >= n or text[i] != "=":
            raise ValueError(f"{path}: expected '=' after key {key!r}")
        i += 1
        skip_ws_and_comments()
        val = read_quoted()
        skip_ws_and_comments()
        if i >= n or text[i] != ";":
            raise ValueError(f"{path}: expected ';' after value for {key!r}")
        i += 1
        if key in entries:
            raise ValueError(f"{path}: duplicate key {key!r}")
        entries[key] = val
    return entries


def extract_swift_l10n_keys(source_root: Path) -> set[str]:
    """Extract L10n.text("...") literal keys, normalizing \\(...) interpolations to %@."""
    keys: set[str] = set()
    marker = "L10n.text("
    for path in sorted(source_root.rglob("*.swift")):
        text = path.read_text(encoding="utf-8")
        pos = 0
        while True:
            idx = text.find(marker, pos)
            if idx == -1:
                break
            i = idx + len(marker)
            while i < len(text) and text[i].isspace():
                i += 1
            if i < len(text) and text[i] == '"' and not text.startswith('"""', i):
                i += 1
                buf: list[str] = []
                while i < len(text):
                    ch = text[i]
                    if ch == "\\" and i + 1 < len(text):
                        nxt = text[i + 1]
                        if nxt == "(":
                            # Skip balanced Swift interpolation expression
                            depth = 1
                            i += 2
                            in_str = False
                            while i < len(text) and depth > 0:
                                c = text[i]
                                if in_str:
                                    if c == "\\" and i + 1 < len(text):
                                        i += 2
                                        continue
                                    if c == '"':
                                        in_str = False
                                else:
                                    if c == '"':
                                        in_str = True
                                    elif c == "(":
                                        depth += 1
                                    elif c == ")":
                                        depth -= 1
                                i += 1
                            buf.append("%@")
                            continue
                        mapping = {"n": "\n", "r": "\r", "t": "\t", '"': '"', "\\": "\\"}
                        buf.append(mapping.get(nxt, nxt))
                        i += 2
                    elif ch == '"':
                        i += 1
                        break
                    else:
                        buf.append(ch)
                        i += 1
                # Only treat as a direct literal key if closed directly by ')'
                j = i
                while j < len(text) and text[j].isspace():
                    j += 1
                if j < len(text) and text[j] == ")":
                    keys.add("".join(buf))
                pos = i
            else:
                pos = i
    return keys


def extract_go_i18n_keys(go_root: Path) -> set[str]:
    keys: set[str] = set()
    pattern = re.compile(r'i18n\.Text\("((?:[^"\\]|\\.)*)"\)')
    for path in sorted(go_root.rglob("*.go")):
        if "vendor" in path.parts or path.name.endswith("_test.go"):
            continue
        text = path.read_text(encoding="utf-8")
        for match in pattern.finditer(text):
            keys.add(unescape_strings_literal(match.group(1)))
    return keys


def normalized_placeholders(text: str, regex: re.Pattern[str]) -> list[str]:
    found = [m.group(0) for m in regex.finditer(text) if m.group(0) != "%%"]
    # Normalize positional Swift specs like %1$@ -> %@ for multiset comparison
    normalized = [re.sub(r"%\d+\$", "%", token) for token in found]
    return sorted(normalized)


def check_swift_localization(errors: list[str]) -> int:
    zh_path = SWIFT_STRINGS_DIR / "zh-Hans.lproj/Localizable.strings"
    en_path = SWIFT_STRINGS_DIR / "en.lproj/Localizable.strings"
    zh = parse_strings_file(zh_path)
    en = parse_strings_file(en_path)

    zh_keys = set(zh)
    en_keys = set(en)
    for missing in sorted(zh_keys - en_keys):
        errors.append(f"[Swift en.lproj] missing key: {missing!r}")
    for extra in sorted(en_keys - zh_keys):
        errors.append(f"[Swift zh-Hans.lproj] missing key: {extra!r}")

    for key in sorted(zh_keys & en_keys):
        zh_ph = normalized_placeholders(zh[key], SWIFT_PLACEHOLDER_RE)
        en_ph = normalized_placeholders(en[key], SWIFT_PLACEHOLDER_RE)
        if zh_ph != en_ph:
            errors.append(
                f"[Swift placeholders] mismatch for {key!r}: zh={zh_ph} vs en={en_ph}"
            )

    referenced = extract_swift_l10n_keys(SWIFT_SOURCES)
    for key in sorted(referenced - zh_keys):
        errors.append(f"[Swift source] L10n.text key missing from Localizable.strings: {key!r}")
    return len(zh_keys)


def check_go_localization(errors: list[str]) -> int:
    en_path = GO_LOCALES_DIR / "en.json"
    en_data: dict[str, str] = json.loads(en_path.read_text(encoding="utf-8"))
    referenced = extract_go_i18n_keys(GO_ROOT)
    for key in sorted(referenced - set(en_data)):
        errors.append(f"[Go en.json] missing translation for key: {key!r}")
    for key, val in sorted(en_data.items()):
        src_ph = normalized_placeholders(key, GO_PLACEHOLDER_RE)
        dst_ph = normalized_placeholders(val, GO_PLACEHOLDER_RE)
        if src_ph != dst_ph:
            errors.append(
                f"[Go placeholders] mismatch for {key!r}: src={src_ph} vs en={dst_ph}"
            )
    return len(en_data)


def check_info_plist(errors: list[str]) -> None:
    plist = plistlib.loads(INFO_PLIST.read_bytes())
    version = plist.get("CFBundleShortVersionString", "")
    build = plist.get("CFBundleVersion", "")
    if not re.fullmatch(r"\d+\.\d+\.\d+", str(version)):
        errors.append(f"[Info.plist] invalid CFBundleShortVersionString: {version!r}")
    if not re.fullmatch(r"\d+", str(build)):
        errors.append(f"[Info.plist] invalid CFBundleVersion: {build!r}")

    zh_info = parse_strings_file(INFOPLIST_STRINGS_DIR / "zh-Hans.lproj/InfoPlist.strings")
    en_info = parse_strings_file(INFOPLIST_STRINGS_DIR / "en.lproj/InfoPlist.strings")
    if set(zh_info) != set(en_info):
        errors.append(
            f"[InfoPlist.strings] key mismatch: zh-only={sorted(set(zh_info)-set(en_info))} "
            f"en-only={sorted(set(en_info)-set(zh_info))}"
        )


def main() -> int:
    errors: list[str] = []
    swift_count = check_swift_localization(errors)
    go_count = check_go_localization(errors)
    check_info_plist(errors)
    if errors:
        for err in errors:
            print(err, file=sys.stderr)
        print(f"FAIL localization check: {len(errors)} issue(s) found.", file=sys.stderr)
        return 1
    print(
        f"PASS localization check: Swift {swift_count} keys, Go {go_count} keys, "
        f"Info.plist & placeholders verified."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
