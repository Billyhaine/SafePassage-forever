"""Build the fully revealed painted world maps for WoW: Forever from a local game install.

Usage:
  python3 build_painted_maps.py "<World of Warcraft folder>" <build key> <listfile.csv> <out dir>

The build key is the wowf line's "Build Key" in the install's .build.info. The listfile is the
community listfile (https://github.com/wowdev/wow-listfile). Output: one 1002x668 PNG per Forever
("_c60") map, with every exploration overlay applied. The PNGs are working material derived from
Blizzard's art: don't ship them in the addon.
"""
import sys, io, os, collections
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from casc import CASC
from db2 import read_wdc5, s32
from PIL import Image

TABLES = {"overlay": 1134579, "overlaytile": 1957212, "arttile": 1957210}

def main(wow, build_key, listfile, out):
    c = CASC(wow, build_key, ("data", "wowf"))
    paths = {}
    with open(listfile, encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if ";interface/worldmap/" in line.lower():
                fid, p = line.split(";", 1)
                paths[int(fid)] = p.lower()
    root = c.scan_root(set(TABLES.values()))
    tabs = {k: read_wdc5(c.read_ckey(root[v])) for k, v in TABLES.items()}

    art_tiles = collections.defaultdict(list)
    for r in tabs["arttile"]:
        row, col, layer, fid = r["f"][:4]
        if layer == 0:
            art_tiles[r["rel"]].append((row, col, s32(fid)))
    art_folder = {}
    for art, tl in art_tiles.items():
        folders = {paths.get(t[2], "?/?/?").split("/")[2] for t in tl}
        art_folder[art] = sorted(folders)[0]
    arts = {a: f for a, f in art_folder.items() if f.endswith("_c60")}

    overlays = collections.defaultdict(list)
    ov_info = {r["id"]: r["f"] for r in tabs["overlay"]}
    for r in tabs["overlaytile"]:
        info = ov_info.get(r["rel"])
        if info and info[1] in arts:
            row, col, layer, fid = r["f"][:4]
            overlays[info[1]].append((s32(info[4]) + col * 256, s32(info[5]) + row * 256, s32(fid)))

    need = {t[2] for a in arts for t in art_tiles[a]} | {t[2] for a in arts for t in overlays[a]}
    files = c.scan_root(need)
    img = lambda fid: Image.open(io.BytesIO(c.read_ckey(files[fid]))).convert("RGBA")

    os.makedirs(out, exist_ok=True)
    for art, folder in sorted(arts.items(), key=lambda x: x[1]):
        tiles = art_tiles[art]
        rows = max(t[0] for t in tiles) + 1; cols = max(t[1] for t in tiles) + 1
        base = Image.new("RGBA", (cols * 256, rows * 256))
        for row, col, fid in tiles:
            base.paste(img(fid), (col * 256, row * 256))
        for x, y, fid in overlays[art]:
            base.alpha_composite(img(fid), (x, y))
        base.crop((0, 0, min(base.width, 1002), min(base.height, 668))).convert("RGB").save(os.path.join(out, folder + ".png"))
        print(folder, len(overlays[art]), "overlay tiles")

if __name__ == "__main__":
    main(*sys.argv[1:5])
