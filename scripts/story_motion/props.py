"""Fixed camera and rigid props with authored contact, release and catch paths."""
import cv2 as cv
import numpy as np
from scipy.interpolate import PchipInterpolator

from .samples import pm, rgba


def place(body, plate, delta, angle=0, pivot=(0, 0)):
    matrix = cv.getRotationMatrix2D(pivot, angle, 1)
    matrix[:, 2] += delta
    prop = cv.warpAffine(plate, matrix, (body.shape[1], body.shape[0]))
    return rgba(prop + pm(body)*(1-prop[:, :, 3:4]))


def patrol(poses, times):
    centers = []
    for pose in poses:
        hue, sat, val = cv.cvtColor(pose[:, :, :3], cv.COLOR_RGB2HSV).transpose(2,0,1)
        stripe = (sat>142) & (val>145) & (hue>5) & (hue<24) & (pose[:, :, 3]>165)
        count, _, stats, points = cv.connectedComponentsWithStats(stripe[110:121].astype('uint8'))
        center = next(points[i,0] for i in range(1, count) if stats[i,4]>=12 and stats[i,2]>=4)
        centers.append(center)
    # Extract the entire original cone including its dark foot and pale band.
    _, labels = cv.connectedComponents((poses[0][:,:,3] > 8).astype('uint8'))
    x0 = int(round(centers[0]))
    mask = labels == labels[115,x0]
    plate = pm(poses[0] * mask[:,:,None])
    xs = PchipInterpolator(times, centers)
    for pose, center in zip(poses, centers):
        x = int(round(center))
        # Some drawings hide the cone tip under a paw. The later tall cone
        # occupies the same point on the ground. Keep fur outside the footprint.
        local = pose[92:122,max(0,x-12):x+13]
        hue, sat, val = cv.cvtColor(local[:,:,:3], cv.COLOR_RGB2HSV).transpose(2,0,1)
        stripe = (hue<25)&(sat>130)&(val>140)&(local[:,:,3]>140)
        yy,xx=np.where(stripe)
        if len(yy):
            top = int(yy.min())
            poly = np.array([[12,top-2],[14,top-2],[21,27],[23,28],[23,30],[1,30],[1,28],[3,27]])
            cone = np.zeros(local.shape[:2],np.uint8)
            cv.fillPoly(cone,[poly],1)
            local[cone.astype(bool)] = 0
    return lambda body, t: place(body, plate, (float(xs(t))-centers[0],0))


def pompoms(poses, times):
    balls, masks = [], []
    for pose in poses:
        red, green, blue, alpha = pose.astype(np.int16).transpose(2,0,1)
        core = (red>120) & (green<.35*red) & (blue<.38*red) & (alpha>125)
        fat = cv.dilate(core.astype(np.uint8),np.ones((5,5),np.uint8))
        count, labels, stats, _ = cv.connectedComponentsWithStats(fat)
        yarn = core & np.isin(labels, [i for i in range(1,count) if stats[i,4]>150])
        y,x = np.where(yarn)
        if len(x)<160:
            balls.append(None); masks.append(None); continue
        cut = np.mean(x)
        for _ in range(4):
            cut = (x[x<=cut].mean()+x[x>cut].mean()) / 2
        pair, mask = [], np.zeros_like(yarn, np.uint8)
        for side in (x<=cut, x>cut):
            pts = np.column_stack([x[side],y[side]]).astype('int32')
            hull = cv.convexHull(pts)
            cv.fillConvexPoly(mask,hull,1)
            pair.append(pts.mean(axis=0))
        masks.append(cv.dilate(mask,np.ones((5,5),np.uint8)).astype(bool)); balls.append(pair)
    ref = 15
    _, labels = cv.connectedComponents((poses[ref][:,:,3]>6).astype('uint8'))
    plates=[]
    for x,y in balls[ref]:
        mask=labels==labels[int(y),int(x)]
        plates.append(pm(poses[ref]*mask[:,:,None]))
    # Continue the throw across the original empty-handed extreme and meet the
    # actual catch coordinates. The cropped frame always contains both balls.
    visible=[i for i,b in enumerate(balls) if b is not None]
    positions=np.asarray([balls[i] for i in visible]); trajectory=PchipInterpolator(times[visible],positions,axis=0)
    for i,mask in enumerate(masks):
        if mask is not None: poses[i][mask]=0
    def compose(body,t):
        centers=trajectory(t)
        spin = 20*np.sin(np.pi*np.clip((t-times[13])/(times[24]-times[13]),0,1))
        for j, plate in enumerate(plates):
            pivot=tuple(balls[ref][j]); body=place(body,plate,centers[j]-pivot,spin*(1 if j else -1),pivot)
        return body
    return compose


def stationary_key(body, a, b, u):
    # The original drawings register the keyboard rim at the same floor pixel.
    # Interpolate in this fixed space while the cap and spring move above it.
    y,x=np.indices(body.shape[:2]); region=np.clip((y-160)/17,0,1)*np.clip((x-53)/6,0,1)*np.clip((153-x)/7,0,1)
    region=region.astype(np.float32)[:,:,None]
    fixed=pm(a)*(1-u)+pm(b)*u
    return rgba(pm(body)*(1-region)+fixed*region)
