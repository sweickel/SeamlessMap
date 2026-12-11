# Builds Dungeons.lua (built-in dungeon entrances) from a Lua table of
# ["Name"] = { mapID = n, x = n, y = n, detail = "..." } entries.
# usage: python gen_dungeons.py <entrances.lua> <out Dungeons.lua>
import re, sys

src = open(sys.argv[1], encoding="utf-8").read()
src = src[src.index("local entrances"):src.index("for dungeonName")]
STR = r'"(?:[^"\\]|\\.)*"'
out = []
for m in re.finditer(r'\[(' + STR + r')\]\s*=\s*\{(.*?)\n    \},', src, re.S):
    name, body = m.group(1), m.group(2)

    def g(k):
        r = re.search(r'\b' + k + r'\s*=\s*(' + STR + r'|[-\d.]+)', body)
        return r.group(1) if r else None

    out.append((name, g("mapID"), g("x"), g("y"), g("detail"), g("detailAlliance"), g("detailHorde")))

with open(sys.argv[2], "w", encoding="utf-8", newline="\n") as f:
    f.write("-- Built-in dungeon entrances (zone map id + zone-relative position), used when\n")
    f.write("-- no dungeon journal addon is installed.\nlocal _, ns = ...\nns.Dungeons = {\n")
    for n, mid, x, y, d, da, dh in sorted(out):
        line = f"\t{{ name = {n}, mapID = {mid}, x = {x}, y = {y}"
        if d: line += f", detail = {d}"
        if da: line += f", detailAlliance = {da}"
        if dh: line += f", detailHorde = {dh}"
        f.write(line + " },\n")
    f.write("}\n")
print(len(out), "entrances")
