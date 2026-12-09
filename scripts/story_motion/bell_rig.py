"""Offline inverse-kinematics rig for the approved 5-second bell performance."""
from pathlib import Path
import math
import cv2
import numpy as np
from PIL import Image
from scipy.interpolate import PchipInterpolator

ROOT = Path(__file__).resolve().parents[2]
W,H=610,615
Y,X=np.mgrid[:H,:W].astype('float32')
samples=ROOT/'artwork/story-keys/samples'
master=np.array(Image.open(samples/'foreman-contact-corrections.png').convert('RGBA')).astype('float32')/255
source=master[:H,:W].copy()
donor=master[630:630+H,:W].copy()
for tex in [source,donor]:tex[:,:,:3]*=tex[:,:,3:4]

def smooth(a,b,x):
    u=np.clip((x-a)/(b-a),0,1);return u*u*(3-2*u)
def remap(tex,x,y):
    return cv2.remap(tex,np.asarray(x,'float32'),np.asarray(y,'float32'),cv2.INTER_LINEAR,borderMode=cv2.BORDER_CONSTANT)
def over(front,back):return front + back*(1-front[:,:,3:4])
def mix(a,b,t):return a*(1-t)+b*t

def maskfrom(contour):
    res=np.zeros((H,W),'uint8');cv2.fillPoly(res,[np.int32(np.asarray(contour)*16)],255,lineType=cv2.LINE_AA,shift=4);return res.astype('float32')/255

def curve(start,*curves):
    t=np.linspace(0,1,24)[:,None]; p=np.array(start);pts=[p]
    for a,b,c in curves:
        end=np.array(c);pts.extend((1-t)**3*p+3*(1-t)**2*t*np.array(a)+3*(1-t)*t**2*np.array(b)+t**3*end);p=end
    return pts

# Preserve the original alpha at the exposed fur, including the toes. The garment seam closes the proximal end.
arm_outline=curve((184,293),((176,275),(190,241),(216,242)),((244,234),(277,258),(301,278)),((326,298),(351,320),(378,330)),((386,334),(395,342),(406,348)),((439,360),(522,402),(535,423)),((546,451),(525,472),(487,471)),((471,465),(453,460),(442,449)),((426,442),(402,430),(379,422)),((351,414),(327,404),(302,393)),((278,382),(247,355),(228,343)),((209,332),(188,318),(184,293)))
armmask=maskfrom(arm_outline)
# The lower arm border is against the chest. Follow the photograph, leaving the foot and the separate bell alone.
arm=source*armmask[:,:,None]
# Foreground plate. Pull the missing coat area from the same painted vest on the socket's opposite side.
# Use the real front edge and the stationary leg's markings from the companion pose where the near paw hangs down.
vest=remap(donor, np.maximum(332+(X-295)*.83,327 + .12*(Y-300)) + np.maximum(280-X,0)*.33, Y+27+(330-X)*.08)
backvest=remap(source, X-92+(Y-335)*.43, Y-38)
fill=mix(backvest,vest,smooth(260,309,X)[:,:,None]);edge=np.interp(Y.ravel(),[250,292,325,358,390,420,462],[401,404,401,393,379,371,374]).reshape(H,W)
# Cloth and fur beneath the pivot are opaque even when the sampling coordinates cross the source silhouette.
cloth=remap(source,145+np.mod(X*.60,31),327+np.mod(Y*.54,22))
fill=over(fill,cloth)
near_socket=(1-smooth(258,299,X))*(1-smooth(297,345,Y))
# The sleeve keeps a rounded patch of upper-arm fur as the elbow turns in front.
socket=remap(source,225+(X-224)*.53,267+(Y-268)*.43)
fill=mix(fill,socket,near_socket[:,:,None]);fill*=np.clip(edge-X+.5,0,1)[:,:,None]
arm_remove=cv2.dilate((armmask*255).astype('uint8'),np.ones((7,7),'uint8')).astype('float32')/255
bell_area=(X>425)&(Y>=471)
body=mix(source,fill,arm_remove[:,:,None]);body[bell_area]=0
# Small patches of shadow behind the sleeve anchor the layered limb into its socket.
bell=source*bell_area[:,:,None]
SH=np.array([224.,276.]);EL=np.array([320.,351.]);WR=np.array([431.,408.]);PAD=np.array([491.,466.])
segments=[EL-SH,WR-EL,PAD-WR];lengths=np.linalg.norm(segments,axis=1)
rest_angles=np.arctan2(np.array(segments)[:,1],np.array(segments)[:,0]); total=lengths[0]+lengths[1]
keys=np.array([
[0,338,535,33,-5,0],[.28,339,535,33,-5,0],[.57,350,485,22,2,2],[.94,419,417,-2,5,4],[1.20,455,431,-5,6,6],[1.51,485,474,0,7,8],[1.74,485,479,1,8,9],[1.98,485,479,1,8,10],[2.14,484,474,0,6,6],[2.43,447,410,-12,2,1],[2.81,424,371,-20,-7,-6],[3.05,417,357,-25,-9,-8],[3.22,429,359,-21,-7,-7],[3.37,453,392,-10,0,-3],[3.50,485,474,0,5,6],[3.59,485,490,2,10,13],[3.68,485,481,1,9,12],[3.85,471,423,-9,2,5],[4.08,444,410,-5,-4,0],[4.37,405,450,10,-6,-2],[4.76,349,521,29,-4,0],[4.95,338,535,33,-5,0],[5,338,535,33,-5,0]])
track=PchipInterpolator(keys[:,0],keys[:,1:],axis=0)
def rot(a):return np.array([[math.cos(a),-math.sin(a)],[math.sin(a),math.cos(a)]])
# A regular mesh maintains point correspondence across the bends. Rasterize inverse texture coordinates per triangle.
mx=np.linspace(162,542,35); my=np.linspace(223,482,26);gx,gy=np.meshgrid(mx,my);verts=np.stack([gx,gy],-1).reshape(-1,2)
tr=[]
for row in range(len(my)-1):
    for col in range(len(mx)-1):
        k=row*len(mx)+col;tiny=arm[int(my[row])-1:int(my[row+1])+2,int(mx[col])-1:int(mx[col+1])+2,3]
        if np.max(tiny)<.006:continue
        tr.extend([(k,k+1,k+len(mx)),(k+1,k+1+len(mx),k+len(mx))])
tr=np.array(tr,dtype=int)
axis=(WR-SH)/np.linalg.norm(WR-SH)
u=(verts-SH)@axis; ue=(EL-SH)@axis; uw=(WR-SH)@axis
welbow=smooth(ue-52,ue+45,u)[:,None];wwrist=smooth(uw-30,uw+35,u)[:,None]
lock=smooth(-14,53,u)[:,None]

def meshwarp(dst):
    maps=np.full((H,W,2),-2,'float32')
    for tri in tr:
        v=dst[tri];s=verts[tri]; lo=np.maximum(0,np.floor(v.min(0)).astype(int)); hi=np.minimum([W,H],np.ceil(v.max(0)).astype(int)+1)
        l,t=lo;r,b=hi
        if r<=l or b<=t:continue
        mat=cv2.getAffineTransform(v.astype('float32'),s.astype('float32'))
        local=maps[t:b,l:r];mask=np.zeros(local.shape[:2],'uint8');cv2.fillConvexPoly(mask,np.int32(np.round((v-lo)*256)),1,shift=8)
        iy,ix=np.nonzero(mask);px=ix+l;py=iy+t
        local[iy,ix,0]=mat[0,0]*px+mat[0,1]*py+mat[0,2];local[iy,ix,1]=mat[1,0]*px+mat[1,1]*py+mat[1,2]
    return cv2.remap(arm,maps,None,cv2.INTER_LINEAR)

def render(t):
    tx,ty,pawdeg,headdeg,lean=track(t);target=np.array([tx,ty]);pawr=rot(math.radians(pawdeg));shoulder=SH+np.array([lean*.27,lean*.10]);wrist=target-pawr@(PAD-WR)
    v=wrist-shoulder;dist=np.linalg.norm(v);unit=v/dist;stretch=max(1,dist/(total-.8));a,b=lengths[:2]*stretch
    along=(a*a-b*b+dist*dist)/(2*dist); cross=math.sqrt(max(.01,a*a-along*along));elbow=shoulder+along*unit+cross*np.array([-unit[1],unit[0]])
    def bone(start,end,old,base,angle):
        r=rot(math.atan2((end-start)[1],(end-start)[0])-angle)
        return (verts-old)@r.T*stretch+base
    upper=bone(shoulder,elbow,SH,shoulder,rest_angles[0]);lower=bone(elbow,wrist,EL,elbow,rest_angles[1]); hand=(verts-WR)@pawr.T+wrist
    moved=mix(mix(upper,lower,welbow),hand,wwrist); moved=mix(verts+[lean*.25,lean*.08],moved,lock)
    limb=meshwarp(moved)
    # The head nods around the collar and the body leans into the tap, fading to zero above the planted feet.
    hweight=1-smooth(181,297,Y); headangle=np.radians(headdeg)*hweight
    torso=(1-smooth(239,533,Y));sway=lean*(.26+.74*hweight)*torso
    x=X-296-sway;y=Y-252-lean*.09*torso
    bx=296+np.cos(headangle)*x+np.sin(headangle)*y;by=252-np.sin(headangle)*x+np.cos(headangle)*y
    tail=(1-smooth(60,215,X))*smooth(491,545,Y)*(1-smooth(559,583,Y));by-=tail*(2.8*np.sin(2*np.pi*t/5)+2*np.sin(4*np.pi*t/5))
    cat=remap(body,bx,by)
    # Spring-loaded knob. The skirt only flexes at the second impact and the wooden base stays fixed.
    press=max(0,ty-474) if (1.50<t<2.15 or 3.49<t<3.77) else 0
    weight=1-smooth(483,524,Y);dome=(1-smooth(504,551,Y))*smooth(482,503,Y)
    forward=Y[:,0]+press*(weight[:,0]+.18*dome[:,0]); bell_y=np.interp(Y[:,0],forward,Y[:,0]).astype('float32')
    wobble=0 if t<3.60 else 2.8*np.exp(-9*(t-3.60))*np.sin(2*np.pi*11*(t-3.60))
    prop=remap(bell,X+20-wobble*(1-smooth(518,553,Y)),np.broadcast_to(bell_y[:,None],X.shape))
    comp=over(limb,over(prop,cat));return np.clip(comp,0,1)

def spring_marks(tex,t):
    # Two quiet brass-colored arcs appear as the striker rebounds from the harder tap.
    age=t-3.59
    if age<=0 or age>=.52:return tex
    a=smooth(0,.055,age)*(1-smooth(.15,.52,age)); mask=np.zeros((H,W),'uint8');travel=age*28
    for j in (0,1):
        radius=75+travel+j*13
        angles=np.linspace(-.54,-.19,20); pts=np.column_stack((486+radius*np.cos(angles),527+radius*np.sin(angles)))
        cv2.polylines(mask,[np.int32(pts*16)],False,int(a*(182-j*40)),4,cv2.LINE_AA,shift=4)
    al=mask.astype('float32')[:,:,None]/255; return over(np.concatenate([np.array([.48,.34,.17],'float32')*al,al],axis=2),tex)

def straight(tex):
    return Image.fromarray((255*np.clip(np.concatenate([tex[:,:,:3]/np.maximum(tex[:,:,3:4],.0001),tex[:,:,3:4]],axis=2),0,1)+.5).astype('uint8'))

def bell_frames(count, fps):
    frames = []
    for index in range(count - 1):
        time = index / fps
        painting = straight(spring_marks(render(time), time))
        tile = Image.new('RGBA', (160, 128))
        tile.alpha_composite(painting.resize((95, 96), Image.Resampling.LANCZOS), (39, 31))
        frames.append(np.array(tile))
    return frames + [frames[0].copy()]
