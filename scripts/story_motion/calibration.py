"""Measured head normalization of new drawings; originals are never resized."""
from pathlib import Path
from functools import lru_cache
import hashlib
import json
import math
import cv2 as cv
import numpy as np
from .samples import load, pm, rgba

ROOT=Path(__file__).resolve().parents[2]
ANNOTATIONS=ROOT/'artwork/story-keys/head-annotations.json'
CALIBRATIONS={}

def span(points):
    return float(np.linalg.norm(np.subtract(points[1],points[0])))

@lru_cache(maxsize=1)
def annotations():
    data=json.loads(ANNOTATIONS.read_text())
    for group in ('originals','supplemental'):
        for item in data[group].values():
            assert hashlib.sha256((ROOT/item['source']).read_bytes()).hexdigest()==item['sha256'],item['source']+' stale landmarks'
    return data

def reference(role,clip,anatomical=False):
    data=annotations();key=f'{role}-{clip}';orig=data['originals'][key]
    heads=orig.get('anatomicalHeads',orig['heads']) if anatomical else orig['heads']
    heights=[span(p) for p in heads];refs=data['references'][key]
    envelope=list(heights)
    if role=='foreman':
        secondary=data['originals']['foreman-'+('roll' if clip=='paper' else 'jump')]
        envelope += [span(p) for p in secondary['heads']]
    return float(np.median([heights[i] for i in refs])),min(envelope),max(envelope),refs

def polygon_mask(shape,points,origin):
    mask=np.zeros(shape,np.uint8)
    vertices=np.rint(np.array(points)-origin).astype(np.int32)
    cv.fillPoly(mask,[vertices],1)
    return mask.astype(bool)

def strip_source_props(cell,record,origin):
    """All repair regions are in the authored PNG, before any transform."""
    cell=cell.copy()
    for patch in record.get('sourceRepairs',[]):
        mask=polygon_mask(cell.shape[:2],patch['polygon'],origin)
        rgb=cell[:,:,:3].astype(int)
        if patch['kind']=='neutralShadow':
            mask &= (cell[:,:,3]<190)&(np.ptp(rgb,axis=2)<24)
        elif patch['kind']=='paperWithPawProtection':
            warm=(rgb[:,:,0]>145)&(rgb[:,:,1]>130)&(rgb[:,:,0]>rgb[:,:,2]+18)&(rgb[:,:,1]>rgb[:,:,2]+5)
            warm &= polygon_mask(cell.shape[:2],patch['pawPolygon'],origin)
            warm=cv.dilate(np.uint8(warm),np.ones((3,3),np.uint8))>0
            neutral=rgb[:,:,0]-rgb[:,:,2]<12
            mask &= (~warm)|neutral
        elif patch['kind']=='podiumWithHandProtection':
            hsv=cv.cvtColor(cell[:,:,:3],cv.COLOR_RGB2HSV)
            skin=(hsv[:,:,0]>=5)&(hsv[:,:,0]<=20)&(hsv[:,:,1]<190)&(cell[:,:,3]>32)
            # The hands end above the podium front; protect actual skin only.
            skin &= polygon_mask(cell.shape[:2],patch['handPolygon'],origin)
            skin=cv.dilate(np.uint8(skin),np.ones((3,3),np.uint8))>0
            mask &= ~skin
        elif patch['kind']=='propWithWarmPawProtection':
            # Warm cream fingers/paw fur, including its outline halo. Blue paper
            # and neutral white cone stripes have a different chromatic order.
            warm=(rgb[:,:,0]>rgb[:,:,2]+6)&(rgb[:,:,0]>145)&(rgb[:,:,1]>110)&(np.ptp(rgb,axis=2)<95)
            warm=cv.dilate(np.uint8(warm),np.ones((3,3),np.uint8))>0
            mask &= ~warm
        for protected in patch.get('protectPolygons',[]):
            mask &= ~polygon_mask(cell.shape[:2],protected,origin)
        cell[mask]=0
    return cell

def source_cells(role):
    data=annotations()['supplemental'][role];sheet=load(ROOT/data['source'])
    n=len(data['poses']);cols=3 if n==6 else 2;rows=math.ceil(n/cols)
    _,lab,stats,centres=cv.connectedComponentsWithStats(np.uint8(sheet[:,:,3]>80),8)
    ids=sorted(range(1,len(stats)),key=lambda j:stats[j,4],reverse=True)[:n]
    ids.sort(key=lambda j:centres[j,1]);ids=[j for r in range(rows) for j in sorted(ids[r*cols:(r+1)*cols],key=lambda j:centres[j,0])]
    assert len(ids)==n
    result=[]
    for j,record in zip(ids,data['poses']):
        x,y,w,h,_=stats[j];x0=max(0,x-3);y0=max(0,y-3);x1=min(sheet.shape[1],x+w+3);y1=min(sheet.shape[0],y+h+3)
        cell=sheet[y0:y1,x0:x1].copy();mask=cv.dilate(np.uint8(lab==j),np.ones((5,5),np.uint8))[y0:y1,x0:x1]
        cell[mask==0]=0;origin=np.array([x0,y0],float)
        cell=strip_source_props(cell,record,origin)
        result.append((cell,origin,record))
    return result

def fit_drawing(role,cell,origin,record):
    size=(250,200) if role.startswith('avatar_') and role!='avatar_foldcat' else (160,128)
    head=np.array(record['head'])-origin;anchor=np.array(record['anchor'])-origin;dest=np.array(record['destination'],float)
    anatomical='Slipped' in record.get('landmarkNote','')
    href,hmin,hmax,refs=reference(role,record['clip'],anatomical)
    hraw=span(head);nominal=href/hraw
    ys,xs=np.where(cell[:,:,3]>32);assert len(xs)>0
    points=np.column_stack((xs,ys)).astype(float)
    bounds=np.array([points.min(axis=0),points.max(axis=0)])
    def transformed(s):return (bounds-anchor)*s+dest
    def fits(s):
        b=transformed(s);return bool(np.all(b[0]>=0) and np.all(b[1]<=np.array(size)-1))
    scale=nominal;exception=None
    if not fits(scale):
        # An explicit framing exception constrained by measured original heads.
        # Canvas limits only bound this exception; they never define nominal s.
        low=min(hmin-1.5,.92*href);high=max(hmax+1.5,1.08*href)
        limits=[]
        for axis,extent in enumerate(size):
            for edge in bounds[:,axis]:
                delta=edge-anchor[axis]
                if delta>0:limits.append((extent-1-dest[axis])/delta)
                elif delta<0:limits.append(-dest[axis]/delta)
        cap=min(limits)*.998
        scale=min(nominal,cap)
        assert low<=scale*hraw<=high and fits(scale),(role,record['index'],'REDRAW REQUIRED',href,hraw,scale*hraw,low,high,transformed(scale).tolist())
        exception={'reason':record['framingException'],'band':[low,high]}
    matrix=np.array([[scale,0,dest[0]-anchor[0]*scale],[0,scale,dest[1]-anchor[1]*scale]],float)
    singular=np.linalg.svd(matrix[:,:2],compute_uv=False);assert abs(singular[0]-singular[1])<1e-6
    final_head=head*scale+matrix[:,2];final=span(final_head)
    if exception is None:assert abs(final-href)<=max(2,.05*href)
    assert fits(scale)
    report={'role':role,'index':record['index'],'clip':record['clip'],'source':annotations()['supplemental'][role]['source'],'sourceSHA256':annotations()['supplemental'][role]['sha256'],'headSource':record['head'],'referenceFrames':refs,'H_ref':href,'H_orig_min':hmin,'H_orig_max':hmax,'H_raw':hraw,'H_final':final,'headFinal':final_head.tolist(),'scale':scale,'M':matrix.tolist(),'singularValues':singular.tolist(),'anchorKind':record['anchorKind'],'anchorSource':record['anchor'],'anchorFinal':(anchor*scale+matrix[:,2]).tolist(),'destination':record['destination'],'bodyBoundsSource':bounds.tolist(),'bodyBoundsFinal':transformed(scale).tolist(),'sourceAlphaPixels':len(xs),'framingException':exception,'originalScale':1.0,'sourceRepairs':record.get('sourceRepairs',[])}
    CALIBRATIONS[f'{role}:{record["index"]}']=report
    return rgba(cv.warpAffine(pm(cell),matrix.astype(np.float32),size,flags=cv.INTER_AREA))

@lru_cache(maxsize=16)
def supplemental(role):
    return tuple(fit_drawing(role,*item) for item in source_cells(role))

def write_report(path):
    # Force all 56 authoring records to be checked even on an incremental build.
    for role in annotations()['supplemental']:supplemental(role)
    result={'schema':1,'count':len(CALIBRATIONS),'originals':annotations()['originals'],'references':annotations()['references'],'poses':list(CALIBRATIONS.values())}
    assert result['count']==56
    Path(path).write_text(json.dumps(result,ensure_ascii=False,indent=2)+'\n')
    return result
