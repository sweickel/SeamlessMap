import sys; sys.path.insert(0,"."); sys.path.insert(0,"./pycv")
exec(open("render.py").read().split(chr(10) + "if __name__")[0])
import json
from PIL import Image
Image.MAX_IMAGE_PIXELS=None
cont=int(sys.argv[1])
m=json.load(open(f"bake_{cont}.json")); im=Image.open(f"bake_{cont}.png")
for z in [int(a) for a in sys.argv[2:]]:
    u0,u1,v0,v1=rect(z,cont); S=8
    x=int((u0*1002-m['x0'])*S); y=int((v0*668-m['y0'])*S); w=int((u1-u0)*1002*S); h=int((v1-v0)*668*S)
    c=im.crop((x-250,y-150,x+w+250,y+h+150)); c.resize((c.width*1000//max(c.size),c.height*1000//max(c.size)),Image.LANCZOS).convert("RGB").save(f"sea_{z}.jpg",quality=88)
    im.crop((x-150,y+h//3,x+650,y+h//3+600)).convert("RGB").save(f"sea_{z}_d.jpg",quality=92)
im.resize((im.width//5,im.height//5),Image.LANCZOS).convert("RGB").save(f"sea_all_{cont}.jpg",quality=85)
