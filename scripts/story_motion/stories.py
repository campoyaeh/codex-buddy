"""Authored exposure sheets and rigid prop paths, without optical flow or mesh warps.

The independent drawings carry anatomy and expression. Only actual airborne travel,
small rigid head follow-through and independently illustrated props move between
exposures. Grounded actors do not slide horizontally during holds.
"""
from pathlib import Path
import math
import cv2 as cv
import numpy as np
from PIL import Image, ImageDraw
from .samples import load, pm, rgba, over, rigid, smooth, effect, clean, grid_cells

ROOT = Path(__file__).resolve().parents[2]
KEYS = ROOT/'artwork/motion-keys'
SUPPLEMENT = ROOT/'artwork/story-keys'

CATALOG = {
    'foreman': ['bell','paper','patrol'], 'inspector':['glasses','review'],
    'fisher':['hug','nudge'], 'electric':['sprint','listen'],
    'fortune':['beckon','coin'], 'cosmic':['float','inspect'],
    'avatar_foldcat':['yarn','stretch'], 'avatar_thumbsup':['stamp','trophy'],
    'avatar_sunny':['podium','pompom'], 'avatar_aloha':['chair','flamingo'],
    'avatar_bear':['net','returnkey'], 'avatar_polo':['slalom','paddle'],
    'avatar_knitboy':['parcels','scarf']}

from .calibration import supplemental

def components(a,threshold=24):
    n, lab, st, centre = cv.connectedComponentsWithStats(np.uint8(a[:,:,3]>threshold),8)
    return lab, st, centre

def main_bounds(a):
    lab, st, _ = components(a)
    i=1+np.argmax(st[1:,cv.CC_STAT_AREA]); x,y,w,h,_=st[i]
    return x,y,w,h

def keep_actor(a):
    """Drop disconnected static speed marks; preserve all substantial painting."""
    a=clean(a); lab,st,_=components(a); main=1+np.argmax(st[1:,cv.CC_STAT_AREA])
    # Tiny detached stars/sweat and brush debris are not permanent body parts.
    for i in range(1,len(st)):
        if i!=main and st[i,cv.CC_STAT_AREA]<max(24,st[main,cv.CC_STAT_AREA]*.018):a[lab==i]=0
    # Transparent RGB must not bleed back into the antialiased silhouette.
    a[a[:,:,3]==0]=0
    return a

def strip(role,clip):
    a=load(KEYS/f'{role}-{clip}.png'); w=250 if role.startswith('avatar_') and role!='avatar_foldcat' else 160
    result=[keep_actor(a[:,i:i+w].copy()) for i in range(0,a.shape[1],w)]
    if w==250:
        for p in result:
            lab,st,_=components(p);main=1+np.argmax(st[1:,cv.CC_STAT_AREA])
            for j in range(1,len(st)):
                if j!=main and st[j,cv.CC_STAT_TOP]<110:p[lab==j]=0
    return result


def remove_color(a,kind,region=None):
    a=a.copy(); hsv=cv.cvtColor(a[:,:,:3],cv.COLOR_RGB2HSV)
    if kind=='blue': mask=(hsv[:,:,0]>80)&(hsv[:,:,0]<120)&(hsv[:,:,1]>35)
    elif kind=='red': mask=((hsv[:,:,0]<12)|(hsv[:,:,0]>165))&(hsv[:,:,1]>80)
    else: mask=(hsv[:,:,0]>10)&(hsv[:,:,0]<40)&(hsv[:,:,1]>55)
    if region:
        x0,y0,x1,y1=region;roi=np.zeros(mask.shape,bool);roi[y0:y1,x0:x1]=True;mask&=roi
    mask=cv.dilate(np.uint8(mask),np.ones((3,3),np.uint8))>0
    a[mask]=0;return a

def split_floor(a,box):
    """Separate a small floor prop; colour/opaque body outside the box is untouched."""
    x0,y0,x1,y1=box;a=a.copy(); prop=np.zeros_like(a);prop[y0:y1,x0:x1]=a[y0:y1,x0:x1];a[y0:y1,x0:x1]=0
    return a,prop

def cut_prop(a,box):
    x0,y0,x1,y1=box;return a[y0:y1,x0:x1].copy()

def floor_colour_layer(a,kind,box):
    x0,y0,x1,y1=box;part=a[y0:y1,x0:x1].copy();hsv=cv.cvtColor(part[:,:,:3],cv.COLOR_RGB2HSV)
    if kind=='blue':m=(hsv[:,:,0]>80)&(hsv[:,:,0]<125)&(hsv[:,:,1]>25)
    elif kind=='red':m=((hsv[:,:,0]<13)|(hsv[:,:,0]>164))&(hsv[:,:,1]>75)
    else:m=(hsv[:,:,0]>10)&(hsv[:,:,0]<40)&(hsv[:,:,1]>65)
    m &= part[:,:,3]>20
    # Include dark painted outline next to the coloured prop, not white paws.
    m=cv.dilate(np.uint8(m),np.ones((3,3),np.uint8))>0
    layer=np.zeros_like(a);layer[y0:y1,x0:x1]=part;layer[y0:y1,x0:x1][~m]=0
    body=a.copy();fur=(part[:,:,:3].min(axis=2)>130)&(hsv[:,:,1]<80)
    body[y0:y1,x0:x1][m&~fur]=0
    return body,layer

def tight(a):
    ys,xs=np.where(a[:,:,3]>20)
    return a[ys.min():ys.max()+1,xs.min():xs.max()+1].copy()

def without_detached_props(a):
    lab,st,_=components(a);main=1+np.argmax(st[1:,cv.CC_STAT_AREA]);b=a.copy();b[lab!=main]=0;return b

def remove_blueprint(a,kind='flat',index=0):
    """Contour-bound paper removal with warm white-paw component protection.

    This receives original 1x drawings only. New poses are authored without
    paper, so their extended paws never enter this remover.
    """
    b=without_detached_props(a)
    polygon=[(92,94),(159,94),(159,127),(92,127)] if kind=='roll' else [(81,125),(153,125),(159,103),(106,101)]
    region=np.zeros(b.shape[:2],np.uint8);cv.fillPoly(region,[np.array(polygon,np.int32)],1)
    color=b[:,:,:3].astype(int)
    fur=(color[:,:,0]>145)&(color[:,:,1]>130)&(color[:,:,0]>color[:,:,2]+7)&(color[:,:,1]>=color[:,:,2])
    # Restrict the connected-fur seed to the actual forepaw contour. Paper's
    # beige border is warm too, so it may never seed its own protection.
    boxes=([(82,95,105,114),(80,94,105,114),(81,95,105,114),(98,91,121,110),(99,95,128,114),(82,94,106,114)] if kind=='flat' else [(68,96,95,116),(73,77,99,99),(99,85,128,105),(108,85,139,104),(111,85,149,106)])
    x0,y0,x1,y1=boxes[index];paw_roi=np.zeros(fur.shape,bool);paw_roi[y0:y1,x0:x1]=True;fur &= paw_roi
    # Only connected warm paw fur reaches from the foreleg into the prop ROI.
    n,labels,stats,_=cv.connectedComponentsWithStats(np.uint8(fur),8)
    protect=np.zeros(fur.shape,np.uint8)
    for j in range(1,n):
        x,y,w,h,area=stats[j]
        if area>=4:protect[labels==j]=1
    protect=cv.dilate(protect,np.ones((3,3),np.uint8))>0
    neutral_paper=(color[:,:,0]-color[:,:,2]<12)
    b[(region>0)&(~protect|neutral_paper)]=0
    return without_detached_props(b)

def place(prop,size,xy,angle=0,scale=1):
    h,w=prop.shape[:2];m=cv.getRotationMatrix2D((w/2,h/2),angle,scale);m[:,2]+=[xy[0]-w/2,xy[1]-h/2]
    return cv.warpAffine(pm(prop),m,size,flags=cv.INTER_LINEAR,borderMode=cv.BORDER_CONSTANT)

def path(t,points):
    if t<=points[0][0]:return np.array(points[0][1:],float)
    for a,b in zip(points,points[1:]):
        if t<=b[0]:return np.array(a[1:])+(np.array(b[1:])-a[1:])*smooth((t-a[0])/(b[0]-a[0]))
    return np.array(points[-1][1:],float)

def timeline(entries, ticks=128):
    assert entries[0][0]==0 and entries[-1][0]<ticks
    return [next(p for end,p in reversed(entries) if t>=end) for t in range(ticks)]

def symbol(size,kind,xy,alpha=1,angle=0):
    if kind in ('bang','question','sweat','sigh','waves','angry'):return effect(size,kind,xy,alpha)
    s=4;im=Image.new('RGBA',(size[0]*s,size[1]*s));d=ImageDraw.Draw(im);x,y=np.array(xy)*s
    ink=(74,65,54,round(alpha*255));gold=(234,163,37,round(alpha*255));blue=(82,179,190,round(alpha*255))
    if kind=='note':
        d.ellipse((x-4*s,y,x+1*s,y+3*s),fill=ink);d.line([(x+s,y+s),(x+s,y-10*s),(x+6*s,y-8*s)],fill=ink,width=2*s)
    elif kind=='zzz':
        for dx,dy,z in [(0,0,3),(7,-7,4),(16,-16,5)]:d.line([(x+dx*s,y+dy*s),(x+(dx+z)*s,y+dy*s),(x+dx*s,y+(dy+z)*s),(x+(dx+z)*s,y+(dy+z)*s)],fill=blue,width=s)
    elif kind=='spark':
        d.polygon([(x,y-6*s),(x+2*s,y-2*s),(x+6*s,y),(x+2*s,y+2*s),(x,y+6*s),(x-2*s,y+2*s),(x-6*s,y),(x-2*s,y-2*s)],fill=gold)
    elif kind=='puff':
        for dx,dy,r in [(0,0,3),(5,-2,4),(-4,-1,2)]:d.ellipse((x+(dx-r)*s,y+(dy-r)*s,x+(dx+r)*s,y+(dy+r)*s),fill=(226,224,211,round(220*alpha)))
    elif kind=='light':
        d.ellipse((x-3*s,y-3*s,x+3*s,y+3*s),fill=blue);d.ellipse((x-s,y-s,x+s,y+s),fill=(221,255,218,round(alpha*255)))
    return pm(np.array(im.resize(size,Image.Resampling.LANCZOS)))

def head_follow(a,angle):
    """A tiny rigid head nod with a collar overlap; feet and torso never translate."""
    h,w=a.shape[:2];cut=75 if h==200 else 61
    top=a.copy();top[cut:]=0;bottom=a.copy();bottom[:cut-3]=0
    return over(bottom,rigid(top,angle=angle,pivot=(w/2,cut-4)))

HUMAN_TIMES={
 'stamp':[(0,0),(20,4),(24,1),(42,2),(68,3),(96,5),(101,0)],
 'trophy':[(0,0),(23,1),(48,4),(52,2),(73,3),(99,5),(105,0)],
 'podium':[(0,0),(23,1),(42,2),(63,4),(67,3),(101,5),(108,0)],
 'pompom':[(0,0),(19,4),(24,1),(49,2),(75,3),(99,5),(105,0)],
 'chair':[(0,0),(22,1),(45,4),(52,2),(78,5),(83,3),(110,0)],
 'flamingo':[(0,0),(20,4),(25,1),(49,2),(77,3),(99,5),(107,0)],
 'net':[(0,0),(24,1),(32,4),(41,2),(73,3),(101,5),(108,0)],
 'returnkey':[(0,0),(23,1),(37,2),(62,3),(87,4),(94,5),(104,0)],
 'slalom':[(0,0),(20,1),(41,2),(66,4),(72,3),(99,5),(108,0)],
 'paddle':[(0,0),(21,1),(43,2),(70,4),(77,3),(101,5),(109,0)],
 'scarf':[(0,0),(21,1),(44,4),(49,2),(77,3),(101,5),(110,0)]}

def human(role,clip):
    orig=strip(role,clip);s=supplemental(role);offset=0 if clip==CATALOG[role][0] else 2
    if role=='avatar_knitboy':offset=0
    poses=orig+list(s[offset:offset+2]);ticks=timeline(HUMAN_TIMES[clip]);size=(250,200)
    frames=[];events=[]
    # Independent painted sports ball and bug, sampled from their original art.
    prop=None
    if clip=='slalom':
        prop=cut_prop(orig[0],(140,119,184,181))
        for i,box in enumerate([(140,119,184,181),(143,120,185,181),(112,126,155,183)]):poses[i],_=split_floor(poses[i],box)
    if clip=='scarf':
        prop=tight(cut_prop(orig[3],(36,155,76,193)))
        for i,box in [(2,(49,159,94,199)),(3,(35,152,78,199))]:poses[i],_=split_floor(poses[i],box)
    if clip=='returnkey':
        key=cut_prop(orig[0],(99,106,218,199))
        for i in (4,5):poses[i]=rgba(over(place(key,size,(158.5,152.5)),pm(poses[i])))
    if clip=='slalom':
        left=cut_prop(orig[3],(49,132,96,198));right=cut_prop(orig[3],(163,124,207,187))
        for i in (4,5):
            floor=over(place(left,size,(72.5,165)),place(right,size,(185,155.5)))
            if i==5:
                # Reset to the original start-course layout; the crouched
                # support shoe must not land on the old left cone position.
                far=cut_prop(orig[0],(180,111,213,158))
                floor=over(place(prop,size,(128,166)),place(prop,size,(162,150)))
                floor=over(floor,place(far,size,(196.5,134.5)))
            poses[i]=rgba(over(floor,pm(poses[i])))
    if clip=='podium':
        podium=cut_prop(orig[0],(130,156,218,199));podium[:,:,3][podium[:,:,0]<80]=0
        # A single fixed podium coordinate across all drawings. Relocate each
        # actor with it once during preparation, never slide planted feet.
        for i,dx in enumerate([-23,-17,-17,25,0,0]):
            a=poses[i].copy();hsv=cv.cvtColor(a[:,:,:3],cv.COLOR_RGB2HSV)
            yy,xx=np.mgrid[:200,:250]
            pigment=((hsv[:,:,0]<5)|(hsv[:,:,0]>170)|((hsv[:,:,0]>15)&(hsv[:,:,0]<35)))
            m=(yy>151)&(xx>85)&(hsv[:,:,1]>135)&pigment
            a[m]=0
            # Remove detached pedestal outlines and tiny old motion marks.
            a=without_detached_props(a)
            poses[i]=rgba(rigid(pm(a),dx,0))
    if clip=='paddle':
        prop=cut_prop(orig[0],(166,119,183,136))
        for i,box in [(0,(165,118,184,136)),(1,(157,0,177,20)),(3,(136,103,160,126))]:poses[i],_=split_floor(poses[i],box)
    if clip=='net':
        prop=cut_prop(orig[0],(165,167,219,194))
        for i in (0,1):poses[i],_=split_floor(poses[i],(161,162,225,198))
        # Bug climbs onto his forehead in the original reaction drawings. It is
        # retained there, rather than inventing a second simultaneous bug.
    for t,k in enumerate(ticks):
        body=pm(poses[k]);dx=dy=angle=0.
        # Body travel is restricted to real jumps and airborne phases.
        if clip=='podium' and k in (1,2):dy=-6*math.sin(math.pi*(t-23)/40)
        if clip=='pompom' and k==1:dy=-7*math.sin(math.pi*(t-24)/25)
        if clip=='returnkey' and k in (1,3,4):
            dy= -4*math.sin(math.pi*(t-(23 if k==1 else 62))/(14 if k==1 else 32))
        if clip=='slalom' and k==2:dy=-4*math.sin(math.pi*(t-41)/25)
        if dy:body=rigid(body,dy and dx,dy)
        # Local head reactions communicate effort while both planted feet hold.
        canvas=over(place(podium,size,(150,178)),body) if clip=='podium' else body
        if clip=='slalom' and (t<66 or t>=108):
            xy=np.array([162,150]) if t>=108 else path(t,[(0,162,150),(40,162,150),(48,148,137),(56,135,80),(65,127,43)])
            canvas=over(canvas,place(prop,size,xy,0 if t<41 or t>=108 else -18*math.sin(math.pi*(t-41)/25)))
        if clip=='scarf' and 49<=t<101:
            xy=path(t,[(49,72,178),(64,60,180),(80,64,180),(100,73,180)])
            canvas=over(canvas,place(prop,size,xy,20*math.sin((t-49)/7)))
        if clip=='paddle':
            xy=path(t,[(0,174,127),(20,174,127),(32,169,15),(42,172,62),(48,196,95),(55,208,111),(65,159,113),(76,148,114),(100,148,114),(110,174,127),(127,174,127)])
            canvas=over(canvas,place(prop,size,xy,0))
        if clip=='net':
            if t<41 or t>=101:
                xy=path(t,[(0,192,181),(23,192,181),(31,208,171),(40,145,44),(101,243,180),(108,192,181),(127,192,181)])
                canvas=over(canvas,place(prop,size,xy,8*math.sin(t/3) if 24<=t<108 else 0,.65 if 31<=t<41 else 1))
        # Individually timed punctuation follows the action, never a permanent
        # mark welded to an illustration.
        surprise={'stamp':42,'trophy':49,'podium':43,'pompom':50,'chair':53,'flamingo':50,'net':42,'returnkey':63,'slalom':67,'paddle':48,'scarf':50}[clip]
        if surprise<=t<surprise+9:canvas=over(canvas,symbol(size,'bang',(180,31)))
        if clip in ('stamp','chair','flamingo','scarf') and surprise+2<=t<surprise+15:
            canvas=over(canvas,symbol(size,'sweat',(161,62),(surprise+15-t)/13))
        if clip in ('trophy','pompom','paddle') and 78<=t<94:
            canvas=over(canvas,symbol(size,'spark',(185+4*math.sin(t/3),52-2*math.cos(t/3)),math.sin(math.pi*(t-78)/16)))
        if clip in ('podium','returnkey') and 64<=t<72:canvas=over(canvas,symbol(size,'puff',(91,182),(72-t)/8))
        frames.append(rgba(canvas));events.append({'tick':t,'pose':k,'body_dx':dx,'body_dy':dy,'beat':min(4,t//26)})
    return frames,poses,events

CAT_TIMES=[(0,0),(12,1),(17,2),(22,3),(28,4),(51,8),(73,9),(93,5),(99,6),(105,7),(115,0)]

def cat(role,clip):
    orig=strip(role,clip);extras=supplemental(role)
    if role=='inspector':offset=0 if clip=='glasses' else 3
    elif role=='cosmic':offset=0 if clip=='float' else 3
    else:offset=0 if clip==CATALOG[role][0] else 2
    poses=orig+list(extras[offset:offset+(3 if role in ('inspector','cosmic') else 2)])
    times=CAT_TIMES
    if clip=='glasses':times=[(0,0),(10,8),(25,1),(29,2),(34,3),(40,4),(45,3),(50,4),(57,9),(75,10),(96,5),(102,6),(108,7),(115,0)]
    if clip=='review':times=[(0,0),(12,1),(17,2),(22,3),(28,4),(51,8),(73,9),(93,5),(97,10),(101,6),(107,7),(115,0)]
    if clip=='beckon':times=[(0,0),(12,1),(17,2),(22,3),(29,4),(35,3),(41,4),(51,8),(73,9),(93,5),(99,6),(105,7),(115,0)]
    if role=='cosmic' and clip=='float':times=[(0,0),(12,1),(17,2),(24,3),(34,4),(51,8),(63,9),(78,4),(87,5),(94,6),(101,10),(110,7),(115,0)]
    ticks=timeline(times);size=(160,128);prop=None
    if clip in ('nudge','coin','yarn','inspect'):
        source=orig[4];box={'nudge':(99,101,158,128),'coin':(105,107,158,128),'yarn':(105,103,158,128),'inspect':(108,104,140,128)}[clip]
        kind={'nudge':'blue','coin':'gold','yarn':'red'}.get(clip)
        if kind:prop=tight(floor_colour_layer(source,kind,box)[1])
        else:
            lab,stats,centres=components(source);idx=next(i for i in range(1,len(stats)) if centres[i,0]>107 and centres[i,1]>105 and stats[i,4]>100)
            rock=source.copy();rock[lab!=idx]=0;prop=tight(rock)
        for i in range(len(poses)):
            if clip=='yarn' and i==8:continue # Nose-ball is the authored contact pose.
            if kind:poses[i],_=floor_colour_layer(poses[i],kind,box)
            else:
                a=without_detached_props(poses[i]);x0,y0,x1,y1=box
                if i>=len(orig):
                    # Supplementary actors were already extracted independently
                    # of the rock. Their extended white paws are body geometry.
                    poses[i]=a;continue
                part=a[y0:y1,x0:x1];hsv=cv.cvtColor(part[:,:,:3],cv.COLOR_RGB2HSV)
                # Moonrock is neutral grey; keep the white support paw above it.
                yy,xx=np.mgrid[y0:y1,x0:x1]
                color=part[:,:,:3].astype(int)
                paw=(color.min(axis=2)>165)&(color[:,:,0]>=color[:,:,2])
                rockmask=(xx>103)&(yy>104)&(hsv[:,:,1]<80)&~paw
                part[rockmask]=0;poses[i]=a
    if role=='fisher' and clip=='hug':
        # Remove the separate airborne fish from the catch drawing. The tiny
        # pendant remains attached to his collar throughout.
        poses[8]=floor_colour_layer(poses[8],'blue',(0,0,160,58))[0]
        prop=tight(floor_colour_layer(orig[3],'blue',(65,40,125,82))[1])
    if role=='inspector' and clip=='review':
        book=cut_prop(orig[3],(67,106,158,126))
        for i in range(8,len(poses)):
            poses[i]=rgba(over(place(book,size,(112.5,116)),pm(poses[i])))
    frames=[];events=[]
    for t,k in enumerate(ticks):
        body=pm(poses[k]);dy=0.
        if role=='electric' and clip=='sprint' and k in (3,4):dy=-3*math.sin(math.pi*(t-22)/29)
        if role=='cosmic' and clip=='float' and 24<=t<94:dy=-3*math.sin(math.pi*(t-24)/70)
        if dy:body=rigid(body,0,dy)
        canvas=body
        if clip in ('nudge','coin','yarn','inspect'):
            if clip=='inspect':xy=path(t,[(0,123,116),(45,123,116),(56,123,101),(65,123,116),(127,123,116)])
            else:
                land={'nudge':(117,116),'coin':(118,119),'yarn':(119,117)}[clip]
                xy=path(t,[(0,180,land[1]),(11,180,land[1]),(22,*land),(45,*land),(56,139,90),(69,*land),(92,*land),(108,181,land[1]),(127,181,land[1])])
                if clip=='coin':xy=path(t,[(0,181,119),(12,181,119),(23,118,119),(48,118,115),(54,145,119),(63,117,119),(92,117,119),(108,181,119),(127,181,119)])
                if clip=='yarn':xy=path(t,[(0,181,117),(12,181,117),(23,119,117),(46,119,117),(51,109,63),(70,109,63),(78,119,117),(94,133,117),(109,181,117),(127,181,117)])
            if (clip=='inspect' or 12<=t<109) and not (clip=='yarn' and k==8):canvas=over(canvas,place(prop,size,xy,18*math.sin(t/6) if clip!='inspect' else 0))
        if role=='fisher' and clip=='hug' and 51<=t<73:
            xy=path(t,[(51,98,55),(60,109,28),(72,96,75)])
            canvas=over(canvas,place(prop,size,xy,30*math.sin(math.pi*(t-51)/22),.65))
        if role=='electric' and clip=='sprint' and 9<=t<51:
            xy=path(t,[(9,126,77),(30,147,58),(50,154,80)])
            canvas=over(canvas,symbol(size,'light',xy))
        if clip=='beckon' and 45<=t<104:
            # A separately painted ingot, never a rubbery shape on the head.
            ingot=ingot_image();xy=path(t,[(45,105,-12),(53,105,39),(59,113,29),(73,132,110),(93,132,110),(103,174,110)])
            canvas=over(canvas,place(ingot,size,xy,12*math.sin(t/4)))
        if clip=='glasses' and 12<=t<24:canvas=over(canvas,symbol(size,'zzz',(116,43)))
        elif role=='avatar_foldcat' and clip=='stretch' and 54<=t<70:canvas=over(canvas,symbol(size,'zzz',(112,69)))
        elif 52<=t<61:canvas=over(canvas,symbol(size,'bang',(136,39)))
        if role=='electric' and clip=='listen' and 18<=t<48:canvas=over(canvas,symbol(size,'note',(135+2*math.sin(t/5),52-(t%10)*.7)))
        if role=='electric' and clip=='sprint' and 52<=t<61:canvas=over(canvas,symbol(size,'puff',(111,119),(61-t)/9))
        if role=='cosmic' and clip=='float' and 78<=t<89:canvas=over(canvas,symbol(size,'puff',(31,96),(89-t)/11))
        if role=='cosmic' and clip=='inspect' and 52<=t<65:canvas=over(canvas,symbol(size,'spark',(147,103),(65-t)/13))
        if role=='fortune' and clip=='beckon' and 74<=t<88:canvas=over(canvas,symbol(size,'spark',(135,57),math.sin(math.pi*(t-74)/14)))
        frames.append(rgba(canvas));events.append({'tick':t,'pose':k,'body_dx':0,'body_dy':dy,'beat':min(4,t//26)})
    return frames,poses,events

def ingot_image():
    # Tiny original vector-like prop, independently drawn rather than body art.
    im=Image.new('RGBA',(72,48));d=ImageDraw.Draw(im)
    d.polygon([(5,12),(20,20),(36,10),(52,20),(67,12),(58,37),(14,37)],fill='#e6ac3a',outline='#936b26',width=3)
    d.ellipse((19,10,53,29),fill='#ffda78',outline='#a77a2d',width=3)
    return np.array(im.resize((18,12),Image.Resampling.LANCZOS))

def foreman(clip):
    s=supplemental('foreman');size=(160,128)
    if clip=='paper':
        paper=strip('foreman','paper');roll=strip('foreman','roll')
        poses=paper+roll[:5]+list(s[:3])
        times=[(0,0),(12,6),(17,7),(22,8),(27,9),(32,10),(39,2),(44,3),(49,4),(57,11),(76,12),(94,5),(102,13),(112,0)]
        rolled=tight(floor_colour_layer(roll[0],'blue',(94,96,156,128))[1]);flat=cut_prop(paper[0],(89,110,155,128))
        rgb=flat[:,:,:3].astype(int);fur=(rgb.min(axis=2)>150)&(rgb[:,:,0]-rgb[:,:,2]>5)
        fur[:,20:]=False;flat[fur]=0
        poses=[remove_blueprint(a,'flat' if i<6 else 'roll',i if i<6 else i-6) if i<11 else a for i,a in enumerate(poses)]
        # Preserve the tiny paper under paw; independently move the detached
        # curled sheet for the snap gag without warping the character.
    else:
        patrol=strip('foreman','patrol');jump=strip('foreman','jump')
        poses=patrol+jump[1:]+list(s[3:])
        times=[(0,0),(8,1),(13,2),(18,3),(23,4),(28,5),(34,6),(39,7),(44,8),(49,9),(54,10),(60,11),(80,12),(94,13),(104,1),(109,0)]
    ticks=timeline(times);frames=[];events=[]
    for t,k in enumerate(ticks):
        canvas=pm(poses[k])
        if clip=='paper':
            is_flat=36<=t<57 or 76<=t<102
            prop=flat if is_flat else rolled
            y=118-11*math.sin(math.pi*(t-57)/19) if 57<=t<76 else 118
            angle=12*math.sin(math.pi*(t-57)/19) if 57<=t<76 else 0
            canvas=over(place(prop,size,(124,y),angle),canvas)
        if clip=='patrol':
            # Small real cone enters and exits within this story. There is no
            # second stage-level patrol travel on top of these exposures.
            if 17<=t<97:
                x=path(t,[(17,178),(30,128),(78,128),(96,178)])[0]
                cone=Image.new('RGBA',(80,96));d=ImageDraw.Draw(cone);d.polygon([(40,5),(15,81),(65,81)],fill='#ea8e3c',outline='#724f32',width=3);d.polygon([(30,34),(50,34),(55,48),(25,48)],fill='#f1eee0');d.rounded_rectangle((6,79,74,90),5,fill='#6b5640')
                canvas=over(place(np.array(cone.resize((16,19),Image.Resampling.LANCZOS)),size,(x,115)),canvas)
        if (clip=='paper' and 58<=t<67) or (clip=='patrol' and 61<=t<70):canvas=over(canvas,symbol(size,'bang',(135,32)))
        if clip=='paper' and 74<=t<83:canvas=over(canvas,symbol(size,'waves',(143,108),(83-t)/9))
        frames.append(rgba(canvas));events.append({'tick':t,'pose':k,'body_dx':0,'body_dy':0,'beat':min(4,t//26)})
    return frames,poses,events
