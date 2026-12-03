"""Read optical scale, silhouette, border and matte defects from rendered RGBA pixels."""
import base64
from functools import lru_cache

import cv2 as cv
import numpy as np


def actor_geometry(pixels):
    """Largest connected painted subject, excluding detached props, notes and shadows."""
    count, labels, stats, centers = cv.connectedComponentsWithStats(
        np.uint8(pixels[:, :, 3] >= 150), connectivity=8)
    if count < 2:
        raise ValueError('missing painted actor')
    k = 1 + np.argmax(stats[1:, cv.CC_STAT_AREA])
    ys,xs = np.where(labels == k)
    x,y,w,h,area = stats[k]
    middle = (ys >= y + h*.32) & (ys <= y + h*.76)
    return float(np.sqrt(area)), float(np.median(xs[middle])), int(ys.max()), (x,y,w,h)


def flattened_gray(pixels):
    alpha = pixels[:, :, 3].astype(np.float32) / 255
    gray = cv.cvtColor(pixels[:, :, :3],cv.COLOR_RGB2GRAY)
    return np.rint(gray*alpha+222*(1-alpha)).astype(np.uint8)


@lru_cache(maxsize=2048)
def reference_patch(encoded):
    data = np.frombuffer(base64.b64decode(encoded), np.uint8)
    patch = cv.imdecode(data, cv.IMREAD_GRAYSCALE)
    if patch is None or min(patch.shape) < 8 or patch.std() < 5:
        raise ValueError('unusable facial feature reference')
    return patch


def return_key_geometry(frame):
    """Read two rigid lengths from the actual artwork without a per-pose template."""
    red,green,blue,alpha=frame.astype(np.int16).transpose(2,0,1)
    rows=np.indices(alpha.shape)[0]
    plinth=(alpha>160)&(blue>=red+12)&(blue>green+3)&(rows>alpha.shape[0]*.55)
    ys,xs=np.where(plinth)
    if not len(xs):
        raise ValueError('painted blue keyboard base missing')
    base_left,base_right=int(xs.min()),int(xs.max())
    hair=(alpha>175)&(frame[:,:,:3].max(2)<98)
    count,labels,stats,_=cv.connectedComponentsWithStats(hair.astype(np.uint8))
    solid=[j for j in range(1,count) if stats[j,cv.CC_STAT_AREA]>55]
    if not solid:
        raise ValueError('painted hair missing')
    crown=min(solid,key=lambda j:stats[j,cv.CC_STAT_TOP])
    top=int(stats[crown,cv.CC_STAT_TOP])
    # Compare the crown above the glasses, even when the lower locks touch a sleeve.
    depth=14
    for _ in range(4):
        _,band_x=np.where(labels[top:top+depth]==crown)
        width=int(np.ptp(band_x))+1
        depth=max(4,round(width*.32))
    return dict(crownWidth=width,crownX=float((band_x.min()+band_x.max())/2),crownTop=top,
                baseWidth=base_right-base_left+1,baseX=(base_left+base_right)/2,baseGround=int(ys.max()))


def validate_return_key_camera(poses):
    geometry=[return_key_geometry(frame) for frame in poses]
    for field in ('crownWidth','baseWidth'):
        lengths=[g[field] for g in geometry]
        assert max(lengths)<=1.08*min(lengths), ('return-key camera jump',field,min(lengths),max(lengths))
    assert np.ptp([g['baseX'] for g in geometry])<=2, 'stationary key shifts horizontally'
    assert np.ptp([g['baseGround'] for g in geometry])<=1, 'stationary key lifts off the floor'
    return geometry


def measured_head(pose, marks):
    """Find the reference facial texture in the actual frame at an unknown scale.

    The source reference is from the separate camera-calibration artwork. Search
    position and zoom, including large failures; no saved output height, output
    patch coordinates or registration transform enter this measurement.
    """
    if marks.get('headMeasure')=='returnKeyCrown':
        # One physical conversion for every view of this character. The crown and keyboard
        # base are also compared independently in native pixels by the compiler.
        return return_key_geometry(pose)['crownWidth']*1.26
    ref = marks['opticalReference']
    patch = reference_patch(ref['texture'])
    gray = flattened_gray(pose)
    # Search the full painted canvas, including poses that shifted horizontally.
    # For a given integer patch size identical scales need only one comparison.
    hits = []
    sizes=set()
    for scale in np.arange(.62,1.56,.018):
        w = round(patch.shape[1]*scale); h = round(patch.shape[0]*scale)
        if (w,h) in sizes or h>=gray.shape[0] or w>=gray.shape[1]:continue
        sizes.add((w,h))
        test=cv.resize(patch,(w,h),interpolation=cv.INTER_LINEAR)
        response=cv.matchTemplate(gray,test,cv.TM_CCOEFF_NORMED)
        _,score,_,pos=cv.minMaxLoc(response)
        hits.append((score,(w/patch.shape[1]+h/patch.shape[0])*.5,pos))
    score,scale,_=max(hits,key=lambda hit:hit[0])
    if score<.58:raise ValueError(f'facial feature not located, match={score:.3f}')
    # Interpolate the peak between adjacent pixel sizes, which matters on 160px tiles.
    nearby=[v for v in hits if abs(v[1]-scale)<.045]
    if len(nearby)>=3:
        x=np.array([v[1]-scale for v in nearby]); y=np.array([v[0] for v in nearby])
        a,b,_=np.polyfit(x,y,2)
        if a<-.01:
            offset=-b/(2*a)
            if min(x)<=offset<=max(x):scale+=offset
    return float(scale*ref['calibratedSpan'])


def validate_drawing_sizes(poses, landmarks):
    assert poses and len(poses)==len(landmarks), 'missing anatomical drawing annotations'
    heights=[measured_head(p,m) for p,m in zip(poses,landmarks)]
    assert max(heights)/min(heights)<=1.08, ('visible head scale jump',round(min(heights),2),round(max(heights),2))
    return heights


def check_role_stance(reference, height, support):
    if reference is not None:
        previous, origin = reference
        assert abs(height-previous)<=previous*.03,'resting head height differs across stories'
        assert np.linalg.norm(np.subtract(support,origin))<=1,'resting support moves across stories'
        return reference
    return height,support


def image_defects(frame):
    alpha=frame[:,:,3]
    edges=np.concatenate([alpha[:2].ravel(),alpha[-2:].ravel(),alpha[:,:2].ravel(),alpha[:,-2:].ravel()])
    opaque=bool((edges>=190).any())
    # Feather attached to a painted edge is intentional. Look for disconnected
    # islands before classifying faint haze or an opaque studio backdrop.
    count,lab,stats,_=cv.connectedComponentsWithStats(np.uint8(alpha>=8))
    blocks=[]
    if count>1:
        main=1+np.argmax(stats[1:,4])
        for k in range(1,count):
            x,y,w,h,area=stats[k]
            if k==main or area<120:continue
            mask=lab==k
            if alpha[mask].max()<40:
                blocks.append([int(x),int(y),int(w),int(h)])
                continue
            ink=mask & (alpha>=150)
            if ink.sum()<120:continue
            rgb=frame[:,:,:3][ink].astype(np.float32)
            median=np.median(rgb,axis=0)
            if max(w,h)>=32 and min(median)>155 and np.ptp(median)<14 and np.mean(rgb.std(axis=0))<8:
                blocks.append([int(x),int(y),int(w),int(h)])
    return opaque,blocks


def planted_support(pixels, expected_x):
    """Nearest covered foot pixel in the actor's lowest two rows."""
    _,labels,stats,_=cv.connectedComponentsWithStats(np.uint8(pixels[:,:,3]>=150))
    k=1+np.argmax(stats[1:,4])
    ys,xs=np.where(labels==k)
    ground=int(ys.max());feet=xs[ys>=ground-1]
    x=int(feet[np.abs(feet-expected_x).argmin()])
    return [x,ground]
