import sys, os; sys.path.insert(0, ".")
exec(open("masks.py").read().split(chr(10) + "if __name__")[0])
OUT = sys.argv[1]; conts = [int(c) for c in sys.argv[2:]]
os.makedirs(f"{OUT}/Masks", exist_ok=True)
done = []
for cont in conts:
    for z in sorted(zones(cont)):
        if not ovs.get(art[z]) or not rect(z, cont): continue
        need = [f for o in ovs[art[z]] for _,_,f in otiles[int(o["ID"])]]
        if not all(os.path.exists(f"{TEX}/{f}.png") for f in need):
            print("skip (textures missing)", z); continue
        m = zone_mask(z, runtime=True)
        Image.merge("RGBA", (m, m, m, m)).save(f"{OUT}/Masks/{z}.tga")
        done.append((z, names[z]["Name_lang"]))
done.sort()
with open(f"{OUT}/Masks.lua", "w", encoding="utf-8", newline="\n") as f:
    f.write("-- Zones with a pre-baked outline mask in Masks\<mapID>.tga (generated)\nlocal _, ns = ...\nns.Masks = {\n")
    for z, n in done: f.write(f"\t[{z}] = true, -- {n}\n")
    f.write("}\n")
print(len(done), "masks")
