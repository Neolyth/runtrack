#!/usr/bin/env python3
"""Finds text that has no German translation yet.

--core           shared code: every L10n.tr("...") key in Packages/RunTrackCore must be in
                 Resources/de.lproj/Localizable.strings (runs on Linux, in Core tests).
--xliff <dir>    app: the XLIFF files from `xcodebuild -exportLocalizations` (Localization workflow).
"""
import argparse
import json
import pathlib
import re
import sys
import xml.etree.ElementTree as ET

ROOT = pathlib.Path(__file__).resolve().parent.parent
CORE = ROOT / "Packages/RunTrackCore/Sources/RunTrackCore"
STRING = r'"((?:[^"\\]|\\.)*)"'


def strings_file(path):
    text = path.read_text(encoding="utf-8")
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    return dict(re.findall(STRING + r"\s*=\s*" + STRING + r"\s*;", text))


def check_core():
    keys = {}
    for source in sorted(CORE.rglob("*.swift")):
        for key in re.findall(r"L10n\.tr\(\s*" + STRING, source.read_text(encoding="utf-8")):
            keys.setdefault(key, source.relative_to(ROOT))
    german = strings_file(CORE / "Resources/de.lproj/Localizable.strings")
    missing = {k: v for k, v in keys.items() if k not in german}
    unused = sorted(k for k in german if k not in keys)
    for key, source in missing.items():
        print(f"missing German: \"{key}\"  ({source})")
    for key in unused:
        print(f"note: not used any more: \"{key}\"")
    def placeholders(text):
        return sorted(re.findall(r"%(?:\d\$)?(l?[@df])", text))
    for key, value in german.items():
        if key in keys and placeholders(key) != placeholders(value):
            print(f"placeholders differ: \"{key}\" -> \"{value}\"")
            missing[key] = "placeholders"
    print(f"{len(keys)} texts in shared code, {len(missing)} without German.")
    return not missing


def check_xliff(folder):
    ns = {"x": "urn:oasis:names:tc:xliff:document:1.2"}
    missing = 0
    total = 0
    for path in sorted(pathlib.Path(folder).rglob("*.xliff")):
        for file in ET.parse(path).getroot().findall("x:file", ns):
            name = file.get("original")
            for unit in file.iter("{%s}trans-unit" % ns["x"]):
                total += 1
                source = unit.find("x:source", ns)
                target = unit.find("x:target", ns)
                if target is None or not (target.text or "").strip() or target.get("state") in ("new", "needs-translation"):
                    missing += 1
                    print("missing German: " + json.dumps({"file": name, "key": unit.get("id"), "english": source.text if source is not None else None,
                                                             "note": (unit.findtext("x:note", default="", namespaces=ns) or None)}, ensure_ascii=False))
    print(f"{total} texts exported, {missing} without German.")
    return missing == 0


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--core", action="store_true")
    parser.add_argument("--xliff")
    args = parser.parse_args()
    ok = True
    if args.core:
        ok &= check_core()
    if args.xliff:
        ok &= check_xliff(args.xliff)
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
