"""Zip the addon for release, with only the files the game needs.

    py -I -X utf8 tools/package.py [--pre] [output folder]

Writes <output>/QuestGPS-<version>.zip (default output: dist/) with a top-level QuestGPS/ folder (extract it into
Interface/AddOns): the .toc, the Lua files the .toc loads and every texture in the addon. --pre names it
QuestGPS-<version>-pre-<commit>.zip, for a test build. The license note is in the repo README. Server modules live
in repos of their own and are packaged from there.
"""
import os, re, subprocess, sys, zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
NAME = "QuestGPS"
ADDON = os.path.join(ROOT, NAME)
args = [a for a in sys.argv[1:] if a != "--pre"]
PRE = "--pre" in sys.argv[1:]
DIST = args[0] if args else os.path.join(ROOT, "dist")

lines = open(os.path.join(ADDON, NAME + ".toc"), encoding="utf-8").read().splitlines()
version = next((m.group(1) for m in (re.match(r"##\s*Version:\s*(\S+)", l) for l in lines) if m), "0")
loaded = [l.strip().replace("\\", "/") for l in lines if l.strip() and not l.startswith("#")]
files = [NAME + ".toc"] + loaded
# every texture in the addon: its own Media, RouteUtils' and the style kit's skins
for folder, _, names in sorted(os.walk(ADDON)):
    rel = os.path.relpath(folder, ADDON).replace("\\", "/")
    files += sorted((rel + "/" if rel != "." else "") + f for f in names if f.lower().endswith((".tga", ".blp")))
problems = [f for f in files if not os.path.isfile(os.path.join(ADDON, f))]
# Textures of its own the code names (MEDIA .. "Ring", or a written-out QuestGPS\\Media\\Dot path) must be in the zip
textures = {f.rsplit("/", 1)[-1].rsplit(".", 1)[0].lower() for f in files if "Media/" in f}
for f in loaded:
    path = os.path.join(ADDON, f)
    if os.path.isfile(path):
        text = open(path, encoding="utf-8").read()
        for tex in re.findall(r'MEDIA\s*\.\.\s*"(\w+)"', text) + re.findall(NAME + r'\\\\Media\\\\(\w+)', text):
            if tex.lower() not in textures:
                problems.append("%s uses missing texture Media/%s" % (f, tex))
stray = []
for folder, _, names in os.walk(ADDON):
    rel = os.path.relpath(folder, ADDON).replace("\\", "/")
    stray += [(rel + "/" if rel != "." else "") + n for n in names if n.endswith(".lua")]
stray = sorted(set(stray) - set(loaded))
if stray:
    print("not in the .toc, left out: %s" % ", ".join(stray))
if problems:
    sys.exit("%s not packaged:\n  %s" % (NAME, "\n  ".join(problems)))
if PRE:
    rev = subprocess.run(["git", "-C", ROOT, "rev-parse", "--short", "HEAD"], capture_output=True, text=True,
                         check=True).stdout.strip()
    version += "-pre-" + rev
os.makedirs(DIST, exist_ok=True)
out = os.path.abspath(os.path.join(DIST, "%s-%s.zip" % (NAME, version)))
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    for f in files:
        z.write(os.path.join(ADDON, f), NAME + "/" + f)
print("%s  (%d files, %.0f KB)" % (out, len(files), os.path.getsize(out) / 1024))
