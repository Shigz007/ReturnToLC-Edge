#!/usr/bin/env python3
"""Extract or repack RTLCStrings.h (XZ/LZMA2 5-language localization table).

Usage:
    python3 scripts/strings.py extract   # RTLCStrings.h -> scripts/strings.json
    python3 scripts/strings.py pack      # scripts/strings.json -> RTLCStrings.h
"""
import json
import lzma
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
HEADER = ROOT / "RTLCStrings.h"
JSON_FILE = ROOT / "scripts" / "strings.json"
LANGS = ["en", "zh-Hans", "zh-Hant", "ja", "ko"]


def extract() -> None:
    src = HEADER.read_text(encoding="utf-8")
    enum_pairs = re.findall(r"\b(RTLC_S_[A-Z0-9_]+)\s*=\s*(\d+)", src)
    names = [name for name, _ in sorted(enum_pairs, key=lambda x: int(x[1])) if name != "RTLC_S_COUNT"]

    m = re.search(r"RTLCStringsXZ\[(\d+)\]\s*=\s*\{([^}]+)\}", src, re.S)
    if not m:
        sys.exit("RTLCStringsXZ array not found in RTLCStrings.h")
    raw = bytes(int(x, 16) for x in re.findall(r"0x[0-9a-fA-F]{2}", m.group(2)))
    if len(raw) != int(m.group(1)):
        sys.exit(f"Byte count mismatch: {len(raw)} != {m.group(1)}")

    parts = lzma.decompress(raw).split(b"\0")
    if parts[-1] != b"":
        sys.exit("Decompressed blob missing trailing NUL")
    strings = [p.decode("utf-8") for p in parts[:-1]]
    n = len(names)
    if len(strings) != len(LANGS) * n:
        sys.exit(f"Expected {len(LANGS) * n} strings, got {len(strings)}")

    entries = []
    for idx, name in enumerate(names):
        item = {"id": name}
        for li, lang in enumerate(LANGS):
            item[lang] = strings[li * n + idx]
        entries.append(item)

    JSON_FILE.write_text(json.dumps(entries, ensure_ascii=False, indent=2) + "\n", encoding="utf-8", newline="\n")
    print(f"Extracted {n} entries x {len(LANGS)} languages -> {JSON_FILE}")


def pack() -> None:
    entries = json.loads(JSON_FILE.read_text(encoding="utf-8"))
    if not entries:
        sys.exit("scripts/strings.json is empty")

    blob = b"\0".join(
        entry[lang].encode("utf-8") for lang in LANGS for entry in entries
    ) + b"\0"

    flt = [{"id": lzma.FILTER_LZMA2, "dict_size": 32768, "lc": 2, "lp": 0, "pb": 0, "nice_len": 273, "mf": lzma.MF_BT4}]
    compressed = lzma.compress(blob, format=lzma.FORMAT_XZ, check=lzma.CHECK_CRC64, filters=flt)
    if lzma.decompress(compressed) != blob:
        sys.exit("Round-trip verification failed")

    lines = [
        "#pragma once",
        '#import "RTLCLanguage.h"',
        "",
        f"// Compact XZ/LZMA2-compressed UTF-8 localization table ({len(LANGS)} languages x {len(entries)} strings,",
        "// ordered by RTLCLanguage enum: en, zh-Hans, zh-Hant, ja, ko).",
        "// Decompressed lazily via Foundation's native NSDataCompressionAlgorithmLZMA.",
        "typedef NS_ENUM(NSUInteger, RTLCStringID) {",
    ]
    for i, entry in enumerate(entries):
        preview = entry["en"].replace("\n", "\\n")
        if len(preview) > 56:
            preview = preview[:53] + "..."
        lines.append(f"    {entry['id']} = {i}, // {preview}")
    lines += [
        f"    RTLC_S_COUNT = {len(entries)}",
        "};",
        "",
        f"static const unsigned char RTLCStringsXZ[{len(compressed)}] = {{",
    ]
    for off in range(0, len(compressed), 16):
        chunk = compressed[off : off + 16]
        comma = "," if off + 16 < len(compressed) else ""
        lines.append("    " + ",".join(f"0x{b:02x}" for b in chunk) + comma)
    lines += [
        "};",
        "",
        "static NSString *RTLCStringForLanguage(NSUInteger index, RTLCLanguage lang) {",
        "    static NSData *table;",
        "    if (!table) {",
        "        NSData *raw = [NSData dataWithBytes:RTLCStringsXZ length:sizeof(RTLCStringsXZ)];",
        "        table = [raw decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmLZMA error:NULL];",
        "    }",
        '    if (!table || index >= RTLC_S_COUNT) return @"";',
        "    NSUInteger l = (lang >= RTLCLanguageEnglish && lang <= RTLCLanguageKorean) ? (NSUInteger)lang : 0;",
        "    NSUInteger skip = l * RTLC_S_COUNT + index;",
        "    const char *p = (const char *)table.bytes;",
        "    const char *end = p + table.length;",
        "    while (skip && p < end) {",
        "        if (!*p++) --skip;",
        "    }",
        '    return p < end ? @(p) : @"";',
        "}",
        "",
    ]

    HEADER.write_text("\n".join(lines), encoding="utf-8", newline="\n")
    print(f"Packed {len(entries)} entries ({len(blob)} raw B -> {len(compressed)} XZ B) -> {HEADER}")


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) == 2 else ""
    if cmd == "extract":
        extract()
    elif cmd == "pack":
        pack()
    else:
        sys.exit(__doc__.strip())
