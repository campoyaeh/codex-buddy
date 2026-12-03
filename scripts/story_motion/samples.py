"""Deterministic 24fps exposure-sheet compositor for authored narrative key poses.
No elastic warp, optical-flow morph, half-transparent character dissolve or procedural limbs.
"""
from pathlib import Path
import json,math,hashlib,subprocess
import cv2 as cv
import numpy as np
from PIL import Image,ImageDraw,ImageFont
ROOT=Path(__file__).resolve().parents[2];ART=ROOT/'artwork/story-keys/samples';FPS=24;TICKS=128

def load(path):return np.array(Image.open(path).convert('RGBA'))
def pm(a):
    p=a.astype(np.float32)/255;p[:,:,:3]*=p[:,:,3:4];return p

def rgba(p):
    p=p.copy();p[:,:,:3]/=np.maximum(p[:,:,3:4],1/255);return np.uint8(np.clip(np.rint(p*255),0,255))

def over(a,b):return b+a*(1-b[:,:,3:4])
def rigid(a,x=0,y=0,angle=0,pivot=None):
    h,w=a.shape[:2];m=cv.getRotationMatrix2D(pivot or (w/2,h/2),angle,1);m[:,2]+=[x,y];return cv.warpAffine(a,m,(w,h),flags=cv.INTER_LINEAR,borderMode=cv.BORDER_CONSTANT)
def smooth(t):return (t:=float(np.clip(t,0,1)))**2*(3-2*t)
def ease(a,b,t):return a+(b-a)*smooth(t)
def lerp(a,b,t):return np.asarray(a)+(np.asarray(b)-np.asarray(a))*float(t)

def clean(a):
    a=a.copy();a[a[:,:,3]<18]=0
    n,lab,st,_=cv.connectedComponentsWithStats(np.uint8(a[:,:,3]>0),8)
    if n>1:
        main=1+np.argmax(st[1:,cv.CC_STAT_AREA]);keep=st[main,cv.CC_STAT_AREA]
        for i in range(1,n):
            if st[i,cv.CC_STAT_AREA]<max(8,keep*.0003):a[lab==i]=0
    return a

def grid_cells(path,cols,rows):
    a=load(path);h,w=a.shape[:2]
    return [clean(a[round(r*h/rows):round((r+1)*h/rows),round(c*w/cols):round((c+1)*w/cols)]) for r in range(rows) for c in range(cols)]

def normalise(cell,head_height,foot_x,floor,size,target_head):
    # One scale for the entire authored painting; no anisotropic body/face scaling.
    h,w=size[1],size[0];scale=target_head/head_height
    ys,xs=np.where(cell[:,:,3]>32);bottom=ys.max()
    m=np.float32([[scale,0,w/2-foot_x*scale],[0,scale,floor-bottom*scale]])
    im=cv.warpAffine(pm(cell),m,(w,h),flags=cv.INTER_LINEAR)
    return im,m

def point(m,p):return m@np.r_[p,1]
def effect(size,kind,xy,amount=1):
    scale=4;im=Image.new('RGBA',(size[0]*scale,size[1]*scale));d=ImageDraw.Draw(im);x,y=[v*scale for v in xy]
    color=(211,143,24,round(255*amount));ink=(102,62,18,round(255*amount))
    if kind=='bang':
        d.rounded_rectangle((x-2*scale,y-13*scale,x+2*scale,y-4*scale),radius=scale,fill=color,outline=ink,width=scale)
        d.ellipse((x-2*scale,y-1*scale,x+2*scale,y+3*scale),fill=color,outline=ink,width=scale)
    elif kind=='question':
        # Rounded hand-drawn question mark, not system typography.
        pts=[]
        for t in np.linspace(0,1,24):
            px=(1-t)**3*(-5)+3*(1-t)**2*t*(-8)+3*(1-t)*t*t*8+t**3*4
            py=(1-t)**3*(-12)+3*(1-t)**2*t*(-22)+3*(1-t)*t*t*(-20)+t**3*(-10)
            pts.append((x+px*scale,y+py*scale))
        pts.extend([(x,y-7*scale),(x,y-4*scale)])
        d.line(pts,fill=ink,width=4*scale,joint='curve');d.line(pts,fill=color,width=2*scale,joint='curve')
        d.ellipse((x-1.7*scale,y-1.7*scale,x+1.7*scale,y+1.7*scale),fill=color,outline=ink,width=scale)
    elif kind=='sweat':
        d.ellipse((x-2*scale,y,x+2*scale,y+5*scale),fill=(86,179,218,round(245*amount)))
        d.polygon([(x-2*scale,y+2*scale),(x,y-3*scale),(x+2*scale,y+2*scale)],fill=(86,179,218,round(245*amount)))
    elif kind=='sigh':
        for dx,dy,r in [(0,0,1.6),(2.2,-1.2,2.2),(4.4,-3,1.6)]:d.ellipse((x+(dx-r)*scale,y+(dy-r)*scale,x+(dx+r)*scale,y+(dy+r)*scale),fill=(246,246,238,round(200*amount)))
    elif kind=='latchFlash':
        # Three tapered gold rays radiate from the latch on the cup's right rim.
        for points in [[(2,-5),(4,-17),(7,-15)],[(6,-2),(17,-11),(18,-7)],[(7,2),(20,1),(19,5)]]:
            polygon=[(x+dx*scale,y+dy*scale) for dx,dy in points]
            d.polygon(polygon,fill=(254,195,50,round(255*amount)),outline=ink,width=scale)
    elif kind=='waves':
        for r in [7,12]:d.arc((x-r*scale,y-r*scale,x+r*scale,y+r*scale),-55,55,fill=color,width=2*scale)
    elif kind=='angry':
        d.line([(x-5*scale,y),(x,y),(x,y-5*scale)],fill=(207,74,48,round(245*amount)),width=2*scale)
        d.line([(x+5*scale,y),(x+2*scale,y),(x+2*scale,y+5*scale)],fill=(207,74,48,round(245*amount)),width=2*scale)
    return pm(np.array(im.resize(size,Image.Resampling.LANCZOS)))

def painted_sample(name):
    from .painted import ART, render_story
    frames,poses,events=render_story(name)
    registration=json.loads((ART/(name+'.json')).read_text())['landmarks']
    return frames,poses,registration,events

def knitboy(ticks=TICKS):
    if ticks==240:return painted_sample('motion-avatar_knitboy-parcels')
    if ticks!=TICKS:raise ValueError('unsupported parcel exposure sheet')
    cells=grid_cells(ART/'knitboy-keyposes-continuity.png',4,2)
    heads=[125,125,122,129,142,121];feet=[214,204,205,177,203,213]
    blue_raw=[[278,76],[259,74],[275,85],[335,102],[329,145],[257,80]]
    poses=[];tops=[];cal=[]
    for i in range(6):
        im,m=normalise(cells[i],heads[i],feet[i],191,(250,200),50);poses.append(im);tops.append(point(m,blue_raw[i]));cal.append({'pose':i,'head_px':50,'floor':191,'scale':float(m[0,0])})
    # Artist-authored breakdowns bridge stepping, lunging and rising. Separate
    # connected figures are extracted by alpha, not assumed grid boundaries.
    breakdown=clean(load(ART/'knitboy-breakdowns.png'))
    count,labels,stats,centres=cv.connectedComponentsWithStats(np.uint8(breakdown[:,:,3]>32),8)
    ids=sorted([i for i in range(1,count) if stats[i,cv.CC_STAT_AREA]>5000],key=lambda i:centres[i,0])
    for j,idx in enumerate(ids):
        x,y,bw,bh,_=stats[idx];cell=breakdown[y:y+bh,x:x+bw].copy();cell[labels[y:y+bh,x:x+bw]!=idx]=0
        head=[196,213,210,212][j];foot=[222,700,1294,1803][j]-x
        im,m=normalise(cell,head,foot,191,(250,200),50)
        top=point(m,np.array([[347,143],[935,188],[1437,170],[1945,130]][j])-[x,y])
        item={'pose':6+j,'head_px':50,'floor':191,'scale':float(m[0,0])}
        if j==3:poses[5]=im;tops[5]=top;cal[5]=dict(item,pose=5)
        else:poses.append(im);tops.append(top);cal.append(item)
    gift=cells[6];ys,xs=np.where(gift[:,:,3]>32);gift=gift[ys.min():ys.max()+1,xs.min():xs.max()+1];gift=cv.resize(gift,(29,25),interpolation=cv.INTER_AREA);gift=pm(gift)
    # A gift's bottom center is the attachment point, separate from the body art.
    def gift_at(x,y,angle):
        a=np.zeros((200,250,4),np.float32);g=gift;gh,gw=g.shape[:2];m=cv.getRotationMatrix2D((gw/2,gh/2),angle,1)
        m[:,2]+=[x-gw/2,y-gh];return cv.warpAffine(g,m,(250,200),flags=cv.INTER_LINEAR)
    frames=[];events=[];last_pose=None
    for f in range(TICKS):
        if f<22:k=0
        elif f<26:k=6
        elif f<48:k=1
        elif f<58:k=2
        elif f<62:k=7
        elif f<79:k=3
        elif f<91:k=4
        elif f<95:k=8
        elif f<114:k=5
        else:k=0
        # Continuous story-space translation on a fixed camera. Pose changes are
        # authored exposures, never a pixel morph between two bodies.
        dx=0.;dy=0.;angle=0.
        if k==0:dy=-.6*math.sin(math.pi*f/24)**2 if f<24 else 0
        if k==1:dx=2*math.sin(math.pi*(f-24)/24);dy=-1.2*math.sin(math.pi*(f-24)/24)
        if k==2:dx=-2*smooth((f-48)/12);angle=-1.5*math.sin(math.pi*(f-48)/12)
        if k==3:dx=3*smooth((f-60)/19);dy=-1.5*math.sin(math.pi*(f-60)/19)
        if k==4:dx=0;dy=2.5*max(0,math.sin(math.pi*(f-79)/5))*math.exp(-(f-79)/6)
        if k==5:dy=1.1*math.sin(math.pi*(f-92)/21)
        # Two-frame directional anticipation and cushion around authored cuts.
        for cut in [22,26,58,62]:
            if cut-2<=f<cut:dx+=.6*(f-(cut-2))/2
            if cut<=f<cut+2:dx-=.6*(1-(f-cut)/2)
        body=rigid(poses[k],dx,dy,angle,pivot=(125,191));top=tops[k]+[dx,dy]
        if f<48:
            u=max(0,(f-26)/22);desired=top+np.array([12*smooth(u),0])
            if f==0:attached=desired.copy()
            attached=lerp(attached,desired,.6);gp=attached.copy();ga=-12*smooth(u)
            if f==47:launch=gp.copy()
        elif f<79:
            u=(f-48)/31;start=launch;end=tops[4];gp=lerp(start,end,u);gp[1]-=30*4*u*(1-u);ga=-12-105*math.sin(math.pi*u)
        elif f<91:
            u=(f-79)/12;gp=top.copy();gp[1]-=8*abs(math.sin(2*math.pi*u))*math.exp(-2*u);ga=8*math.sin(4*math.pi*u)*math.exp(-2*u)
        else:gp=top.copy();ga=0
        canvas=over(body,gift_at(float(gp[0]),float(gp[1]),ga))
        if 48<=f<56:canvas=over(canvas,effect((250,200),'bang',(90,38)))
        if 61<=f<76:canvas=over(canvas,effect((250,200),'sweat',(150+dx,82+dy),1-(f-61)/20))
        if 96<=f<108:canvas=over(canvas,effect((250,200),'sigh',(135+dx+(f-96)*.08,74+dy-(f-96)*1.0),1-(f-96)/12))
        frames.append(rgba(canvas));events.append({'tick':f,'pose':k,'gift_bottom':list(map(float,gp))})
    return frames,poses,cal,events

def foreman(ticks=TICKS):
    if ticks==240:return painted_sample('motion-foreman-bell')
    if ticks!=TICKS:raise ValueError('unsupported bell exposure sheet')
    cells=grid_cells(ART/'foreman-keyposes-cutout.png',3,2)
    heads=[180,180,180,180,188,182];feet=[344,349,345,342,345,346]
    poses=[];cal=[]
    for i in range(6):
        im,m=normalise(cells[i],heads[i],feet[i],122,(160,128),45);im=rigid(im,10,0)
        # Red edge details are removed locally; original actor geometry is intact.
        a=rgba(im);red=np.uint8((a[:,:,0]>155)&((a[:,:,0].astype(float)-a[:,:,1])>65)&((a[:,:,0].astype(float)-a[:,:,2])>65))*255
        red[35:]=0;red[:,:90]=0;red[:,130:]=0
        a[:,:,:3]=cv.inpaint(a[:,:,:3],red,1,cv.INPAINT_TELEA);poses.append(pm(a));cal.append({'pose':i,'head_px':45,'floor':122,'scale':float(m[0,0])})
    corrections=grid_cells(ART/'foreman-contact-corrections.png',2,2)
    # Source-ground anchors register the FAR support paw to x90 in every pose.
    for j,idx in enumerate([0,1,3]):
        cell=corrections[idx];h,w=cell.shape[:2];fx=[380,373,364][j];fy=[584,584,596][j]
        # Remove only the bell silhouette. White fur connected to the approaching
        # paw is kept above it; the rectangular scene is never erased.
        obj=np.zeros((h,w),np.uint8)
        poly=np.array([[489,473],[520,473],[519,492],[546,502],[560,530],[568,548],[580,553],[584,578],[570,586],[448,586],[438,580],[439,557],[449,547],[454,522],[470,500],[491,491]],np.int32)
        if idx==1:poly+=np.array([5,0])
        if idx==3:
            poly+=np.array([9,23]);poly[4:9,0]+=3
        cv.fillPoly(obj,[poly],255)
        white=np.uint8((cell[:,:,:3].min(axis=2)>160)&(np.ptp(cell[:,:,:3],axis=2)<100)&(cell[:,:,3]>32))*255
        white[:420]=0;white[:,:400]=0
        n,lab,stats,_=cv.connectedComponentsWithStats(white,8);paw=np.zeros_like(white)
        for k in range(1,n):
            if stats[k,cv.CC_STAT_AREA]>250 and stats[k,cv.CC_STAT_TOP]<510:paw[lab==k]=255
        paw=cv.dilate(paw,np.ones((5,5),np.uint8));obj[paw>0]=0
        cell=cell.copy();cell[:,:,3][obj>0]=0
        m=np.float32([[.21,0,90-fx*.21],[0,.21,122-fy*.21]])
        im=cv.warpAffine(pm(cell),m,(160,128),flags=cv.INTER_LINEAR)
        poses.append(im);cal.append({'pose':6+j,'head_px':45,'floor':122,'scale':.21,'support_x':90})
    # Satisfied nod keeps BOTH forepaws down; it never swaps the supporting leg.
    nod=clean(load(ART/'foreman-satisfied-nod.png'));h,w=nod.shape[:2]
    im=cv.resize(pm(nod),(160,128),interpolation=cv.INTER_AREA)
    # Remove the separate bell (outside the actor silhouette) and register paws.

    n,lab,stats,centres=cv.connectedComponentsWithStats(np.uint8(im[:,:,3]>.05),8)
    for q in range(1,n):
        if centres[q,0]>105 and centres[q,1]>97:im[cv.dilate(np.uint8(lab==q),np.ones((3,3),np.uint8))>0]=0
    im=rigid(im,-4,0)
    poses[4]=im;cal[4]={'pose':4,'head_px':45,'floor':122,'scale':160/w,'ending':'satisfied nod; both forepaws grounded'}
    low=clean(load(ART/'foreman-return-low.png'));low=cv.resize(pm(low),(160,128),interpolation=cv.INTER_AREA)
    n,lab,stats,centres=cv.connectedComponentsWithStats(np.uint8(low[:,:,3]>.05),8)
    for q in range(1,n):
        if centres[q,0]>105 and centres[q,1]>97:low[cv.dilate(np.uint8(lab==q),np.ones((3,3),np.uint8))>0]=0
    poses.append(low);cal.append({'pose':9,'head_px':45,'floor':122,'scale':160/1402,'support_x':90,'action':'low near-forepaw return'})
    original=load(ROOT/'artwork/motion-keys/foreman-bell.png')[:,:160]
    bell=pm(original[98:126,108:140].copy())
    def bell_at(press,shake):
        m=cv.getRotationMatrix2D((16,24),shake,1);m[:,2]+=[106,98+press];return cv.warpAffine(bell,m,(160,128),flags=cv.INTER_LINEAR)
    # Dedicated reach/press drawings bridge the whole action; no two-state flash.
    frames=[];events=[]
    for f in range(TICKS):
        press=0;shake=0;body_down=0;hat=0
        if f<9:k=0
        elif f<12:k=9
        elif f<14:k=1
        elif f<16:k=6
        elif f<20:k=8;press=1.5*math.sin(math.pi*(f-16)/4);body_down=press*.6
        elif f<23:k=6
        elif f<26:k=9
        elif f<30:k=0
        elif f<60:k=7
        elif f<66:k=2
        elif f<91:
            hit=min([68,75,82],key=lambda x:abs(x-f));d=f-hit
            if d==-2:k=2
            elif d==-1:k=6
            elif 0<=d<=1:k=8
            elif d==2:k=6
            else:k=2
            if 0<=d<3:
                weight=math.sin(math.pi*(d+.5)/3);press=(3.5 if hit==82 else 2)*weight;body_down=2*weight
                shake=1.5*math.sin(math.pi*d);hat=3*weight if hit==82 else 0
        elif f<94:k=6
        elif f<97:k=9
        elif f<114:k=4
        else:k=0
        body=poses[k]
        if k==7:
            # A genuine waiting drawing plus two subtle head-direction beats.
            body=rigid(body,0,-.35*math.sin(math.pi*(f-30)/30)**2,0)
        if body_down:body=rigid(body,0,body_down)
        if hat:
            # Rigid head/helmet follow-through over a closed collar underlap.
            top=body.copy();top[59:]=0;bottom=body.copy();bottom[:57]=0
            body=over(bottom,rigid(top,0,0,hat,pivot=(99,55)))
        canvas=over(bell_at(press,shake),body)
        if 40<=f<53:canvas=over(canvas,effect((160,128),'question',(132,35)))
        if 60<=f<68:canvas=over(canvas,effect((160,128),'angry',(124,31)))
        if 17<=f<26:canvas=over(canvas,effect((160,128),'waves',(136,103),1-(f-17)/9))
        for hit in [68,75,82]:
            if hit<=f<hit+7:canvas=over(canvas,effect((160,128),'waves',(138+(f-hit)*.3,99),1-(f-hit)/7))
        frames.append(rgba(canvas));events.append({'tick':f,'pose':k,'bell_down':float(press),'body_down':float(body_down),'helmet_degrees':float(hat)})
    return frames,poses,cal,events
