import sys,glob
from PIL import Image
d=sys.argv[1];fs=sorted(glob.glob(d+'/*.png'));ims=[Image.open(f) for f in fs]
fr=sorted(set(f.split('/')[-1].split('_')[0] for f in fs));cols=len(fs)//len(fr);w,h=ims[0].size
g=Image.new('RGB',(w*cols,h*len(fr)))
for i,im in enumerate(ims): g.paste(im,((i%cols)*w,(i//cols)*h))
g.save(sys.argv[2])
