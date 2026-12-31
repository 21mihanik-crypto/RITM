"""Raster exports of the five-stroke brand mark; authoring only, not needed to build."""
from PIL import Image,ImageDraw
from pathlib import Path
from math import exp, hypot
web=Path(__file__).resolve().parents[1]/'web'
s=1024
bg=Image.new('RGB',(s,s))
p=bg.load()
for y in range(s):
 for x in range(s):
  light=max(0,1-hypot((x/s-.22)*.80,(y/s-.15)*.83))
  p[x,y]=(int(28+24*light),int(28+24*light),int(27+18*light))
# Five slanted, rounded strokes match the mark in the sidebar.
mask=Image.new('L',(s,s));draw=ImageDraw.Draw(mask)
for c,h in zip([.263,.379,.50,.621,.737],[.15,.30,.47,.30,.15]):
 cx=int(s*c);cy=s//2
 draw.rounded_rectangle((cx-int(.0305*s),cy-int(h*s/2),cx+int(.0305*s),cy+int(h*s/2)),radius=int(.0305*s),fill=255)
mask=mask.transform((s,s),Image.Transform.AFFINE,(1,.208,-.104*s,0,1,0),resample=Image.Resampling.BICUBIC)
ink=Image.new('RGB',(s,s));dra=ImageDraw.Draw(ink)
for y in range(s):
 t=y/s
 dra.line((0,y,s,y),fill=(int(255-9*t),int(225-34*t),int(183-39*t)))
bg.paste(ink,(0,0),mask)
for size,name in [(180,'apple-touch-icon.png'),(192,'icon-192.png'),(512,'icon-512.png')]:
 bg.resize((size,size),Image.Resampling.LANCZOS).save(web/name,optimize=True)
