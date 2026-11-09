"""The cave and sub-zone maps WDM's client patch adds (WorldMapArea.dbc and AreaTable.dbc from its patch-enUS-N or
patch-enUS-M), into dbc/wdm for the build's caves table. Without WDM installed nothing is written and the build
leaves caves out.

    py -I -X utf8 tools/extract_wdm.py
"""
import os, shutil, subprocess, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import paths

ARCH = ["enUS/patch-enUS-N.MPQ", "enUS/patch-enUS-M.MPQ", "patch-M.mpq"]
OUT = os.path.join(paths.ROOT, "dbc", "wdm")


def main():
    paths.need("MPQCLI", "WOW_DIR")
    os.makedirs(OUT, exist_ok=True)
    for name in ("WorldMapArea.dbc", "AreaTable.dbc"):
        found = None
        for a in ARCH:
            archive = os.path.join(paths.WOW_DATA, a)
            with tempfile.TemporaryDirectory() as t:
                if not found and os.path.isfile(archive):
                    subprocess.run([paths.MPQCLI, "extract", archive, "-f", "DBFilesClient\\" + name, "-o", t],
                                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                    p = os.path.join(t, name)
                    if os.path.isfile(p):
                        shutil.copy(p, os.path.join(OUT, name))
                        found = a
        print(name, "<-", found or "NOT FOUND")


main()
