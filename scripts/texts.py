#!/usr/bin/env python3
"""Tells which texts have no German yet, and which German ones the app no longer uses.

  scripts/texts.py <folder with .stringsdata files>

The compiler writes that folder:
  swift build -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc <folder>
"""
import glob, json, os, plistlib, re, subprocess, sys

root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
german = plistlib.loads(subprocess.run(["plutil", "-convert", "xml1", "-o", "-", f"{root}/Resources/de.lproj/Localizable.strings"], check=True, capture_output=True).stdout)
# Texts of the shared Parts carry both languages, and the test steps are only for us.
skipped = {"DevTools.swift", "ListsTest.swift", "FeaturesTest.swift", "SettingsTest.swift", "MenuBarTest.swift", "FiltersTest.swift"} | {os.path.basename(p) for p in glob.glob(f"{root}/Sources/viebTune/Parts/*.swift")}

used = {}
for path in glob.glob(sys.argv[1] + "/**/*.stringsdata", recursive=True):
    data = json.load(open(path))
    file = os.path.basename(data["source"])
    if file in skipped: continue
    for table in data["tables"].values():
        for entry in table: used.setdefault(entry["key"], set()).add(file)

places = lambda text: sorted(re.sub(r"\d+\$", "", p) for p in re.findall(r"%(?:\d+\$)?(?:@|lld|%)", text))
missing = [key for key in used if key.strip() and key not in german]
for key in sorted(missing): print("no German:", repr(key), "in", ", ".join(sorted(used[key])))
for key, text in german.items():
    if key != "shelf title" and places(key) != places(text): print("other places:", repr(key), "->", repr(text))
    if re.search("[ß–—]", text): print("spelling:", repr(text))
if "-v" in sys.argv: 
    for key in german:
        if key not in used: print("not in the compiler's list:", repr(key))
print(len(used), "texts,", len(missing), "without German")
sys.exit(1 if missing else 0)
