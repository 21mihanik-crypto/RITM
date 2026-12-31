#!/usr/bin/env python3
"""Authoring tool only; checked-in icon assets require no PIL at build time."""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter
import json
root=Path(__file__).resolve().parents[2]
src=root/'web'/'icon-512.png'
img=Image.open(src).convert("RGB")
for plat in ['iOS','macOS']:
 base=root/'native'/'Resources'/f'Assets-{plat}.xcassets';icons=base/'AppIcon.appiconset';icons.mkdir(parents=True,exist_ok=True)
 (base/'Contents.json').write_text(json.dumps({'info':{'author':'xcode','version':1}},indent=2)+'\n')
 images=[]
 # macOS uses a bounded icon silhouette with transparent corners and a soft shadow.
 art=img
 if plat=='macOS':
  art=Image.new('RGBA',(1024,1024),(0,0,0,0));mask=Image.new('L',(1024,1024));ImageDraw.Draw(mask).rounded_rectangle((100,86,924,910),radius=175,fill=255)
  shadow=Image.new('L',(1024,1024));ImageDraw.Draw(shadow).rounded_rectangle((104,116,920,938),radius=171,fill=105);shadow=shadow.filter(ImageFilter.GaussianBlur(22));art.putalpha(shadow)
  panel=Image.new('RGBA',(1024,1024),(0,0,0,0));panel.paste(img.resize((824,824),Image.Resampling.LANCZOS),(100,86));panel.putalpha(mask);art=Image.alpha_composite(art,panel)
 specs=[('1024x1024','1x',1024)] if plat=='iOS' else [(f'{d}x{d}',f'{s}x',d*s) for d in (16,32,128,256,512) for s in (1,2)]
 for spec,scale,pixels in specs:
  filename=f'Icon-{spec}@{scale}.png'
  art.resize((pixels,pixels),Image.Resampling.LANCZOS).save(icons/filename,optimize=True)
  item={'filename':filename,'size':spec,'idiom':'universal' if plat=='iOS' else 'mac'}
  if plat=="iOS":item['platform']='ios'
  else:item['scale']=scale
  images.append(item)
 (icons/'Contents.json').write_text(json.dumps({'images':images,'info':{'author':'xcode','version':1}},indent=2)+'\n')
