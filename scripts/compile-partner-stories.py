#!/usr/bin/env python3
"""Compile all 27 authored stories; requires Pillow, NumPy and OpenCV offline.

Usage: python scripts/compile-partner-stories.py --evidence PATH [--clips ID ...]
The macOS app needs only the resulting lossless WebP and JSON resources.
"""
from contextlib import nullcontext
import argparse
import hashlib
import json
import math
from pathlib import Path
import subprocess
import cv2 as cv
import numpy as np
from PIL import Image, ImageDraw, ImageFont
from story_motion.publication import staged_publication
from story_motion import samples
from story_motion.calibration import write_report
from story_motion.validation import validate_disk, scheduled_cells, validate_mattes
from story_motion.stories import CATALOG
from story_motion.beats import BEATS, BEAT_TICKS, STORY_TICKS, check_exposures, storyboard_ticks
from story_motion.painted import ART, render_story
from story_motion.measurements import actor_geometry, validate_return_key_camera, validate_drawing_sizes, planted_support, check_role_stance

ROOT=Path(__file__).resolve().parents[1]

def rgb(a):
    alpha=a[:,:,3:4]/255
    return np.uint8(np.rint(a[:,:,:3]*alpha+222*(1-alpha)))

def compile_clip(name,frames,poses,events,out,evidence,video):
    # Remove tiny detached antialias specks, not broad translucent silhouettes.
    # A mistaken character crossfade would remain large and fail native QA.
    cleaned = {}
    for index, a in enumerate(frames):
        digest = hashlib.sha256(a.tobytes()).digest()
        if digest in cleaned:
            frames[index] = cleaned[digest]
            continue
        alpha=a[:,:,3];solid=cv.dilate(np.uint8(alpha>=190),np.ones((5,5),np.uint8))>0
        haze=np.uint8((alpha>=40)&(alpha<190)&~solid)
        count,labels,stats,_=cv.connectedComponentsWithStats(haze,8)
        for j in range(1,count):
            if stats[j,cv.CC_STAT_AREA]<64:a[labels==j]=0
            else:raise ValueError(name+' detached translucent outline')
        cleaned[digest] = a
    ticks = len(frames)
    assert ticks == STORY_TICKS and np.array_equal(frames[0],frames[-1]),name+' seam'
    h,w=frames[0].shape[:2];unique=[];indices={};schedule=[]
    for frame in frames:
        digest=hashlib.sha256(frame.tobytes()).hexdigest()
        if digest not in indices:indices[digest]=len(unique);unique.append(frame)
        schedule.append(indices[digest])
    cols=16;rows=math.ceil(len(unique)/16)
    assert schedule[0]==0 and len(unique)<=cols*rows<=128
    cells=unique+[np.zeros_like(frames[0])]*(rows*cols-len(unique))
    atlas=np.vstack([np.hstack(cells[i:i+16]) for i in range(0,len(cells),16)])
    Image.fromarray(atlas).save(out/(name+'.webp'),lossless=True,method=4)
    if h==200:Image.fromarray(atlas[:h]).save(out/(name+'-intro.webp'),lossless=True,method=4)
    spec=dict(cols=16,rows=rows,fps=24,schedule=schedule,cyclesPerPair=1 if ticks==STORY_TICKS else 2)
    if ticks == STORY_TICKS:
        max_hold, seam_hold = check_exposures(schedule)
    # Decode actual written pixels, not only the unencoded working buffers.
    decoded=np.array(Image.open(out/(name+'.webp')).convert('RGBA'))
    assert np.array_equal(decoded[:h,:w],decoded[(schedule[-1]//16)*h:(schedule[-1]//16+1)*h,(schedule[-1]%16)*w:(schedule[-1]%16+1)*w])
    plan=json.loads((ART/(name+'.json')).read_text())
    cells=scheduled_cells(decoded,spec,w,h)
    matte_report=validate_mattes(cells,name)
    # Every drawing is measured on a real displayed exposure, including composited props.
    by_pose={}
    for tick,event in enumerate(events):
        key=event['pose']
        if key not in by_pose or (event.get('angle',0)==0 and events[by_pose[key]].get('angle',0)!=0):
            by_pose[key]=tick
    active_poses=sorted(by_pose)
    body_frames=[cells[schedule[by_pose[k]]] for k in active_poses]
    heights=validate_drawing_sizes(body_frames,[plan['landmarks'][k] for k in active_poses])
    fixed_camera={}
    if name=='motion-avatar_bear-returnkey':
        # Include secondary exposures as well as each new base drawing.
        measured=validate_return_key_camera(list(cells.values()))
        fixed_camera={field:[min(g[field] for g in measured),max(g[field] for g in measured)]
                      for field in ('crownWidth','baseWidth','baseX','baseGround')}
    areas=[actor_geometry(frame)[0] for frame in body_frames]
    resting=planted_support(cells[schedule[0]],plan['landmarks'][0]['support'][0])
    # The decoder canonicalizes hidden RGB under alpha zero. Compare displayed
    # pixels for intro and require an identical first exposure source.
    if h==200:
        intro=np.array(Image.open(out/(name+'-intro.webp')).convert('RGBA'))
        assert np.array_equal(rgb(intro),rgb(decoded[:h])) and np.array_equal(intro[:,:,3],decoded[:h,:,3])
    evidence.mkdir(parents=True,exist_ok=True)
    labels=['SETUP','ACTION','SURPRISE','RESOLUTION','RESET'];picks=[0,32,59,84,120]
    if name=='motion-foreman-bell':picks=[16,45,82,103,120]
    elif name.endswith('returnkey'):picks=[0,28,68,98,120]
    elif name.endswith('slalom'):picks=[0,27,67,84,120]
    if ticks == STORY_TICKS:
        sections = storyboard_ticks(events,schedule)
        if name == 'motion-foreman-bell':
            # Show the second ring at full expansion in the resolution row.
            impact=next(t for t in range(182,187) if events[t].get('effects') and events[t-2].get('effects'))
            if len({events[t]['pose'] for t in [*sections[3][:2],impact,sections[3][-1]]})==4:
                sections[3][2]=impact
        if name=='motion-avatar_thumbsup-trophy':
            sections[3]=[144,156,164,186]
            assert events[164].get('effects')==['latchFlash']
        picks = [row[2] for row in sections]
        title_height, gap = 32, 10
        board = Image.new('RGB',(4*w+5*gap,5*(title_height+h+gap)+82),'#f3f0eb')
        painter = ImageDraw.Draw(board)
        font = ImageFont.truetype('/System/Library/Fonts/Hiragino Sans GB.ttc',12 if w==160 else 14)
        for beat,row in enumerate(sections):
            y=beat*(title_height+h+gap)
            for col,t in enumerate(row):
                x=gap+col*(w+gap)
                painter.text((x,y+6),f'{BEATS[beat]}  {t/24:.2f}s  t{t:03d} K{events[t]["pose"]}',font=font,fill='#38342d')
                board.paste(Image.fromarray(rgb(frames[t])),(x,y+title_height))
        y=5*(title_height+h+gap)
        painter.text((gap,y+20),'首尾衔接',font=font,fill='#38342d')
        for col,t in enumerate([ticks-3,ticks-2,ticks-1,0,1,2]):
            board.paste(Image.fromarray(rgb(frames[t])).resize((72,58)),(88+col*80,y))
        board.save(evidence/(name+'-storyboard.png'))
    contact=Image.new('RGB',(7*w,h+52),(222,222,222));d=ImageDraw.Draw(contact)
    for j,t in enumerate(picks+[ticks-1,0]):
        contact.paste(Image.fromarray(rgb(frames[t])),(j*w,52))
        d.text((j*w+4,4),labels[j] if j<5 else ('SEAM END' if j==5 else 'SEAM START'),fill='black')
        d.text((j*w+4,19),f't{t:03d} / K{events[t]["pose"]}',fill='black')
    d.text((4,36),name,fill='black');contact.save(evidence/(name+'-story-contact.png'))
    seam=Image.fromarray(np.hstack([rgb(frames[t]) for t in [-3,-2,-1,0,1,2]]))
    seam.resize((w*12,h*2),Image.Resampling.NEAREST).save(evidence/(name+'-seam.png'))
    key=Image.new('RGB',(w*4,math.ceil(len(poses)/4)*(h+22)),(222,222,222));kd=ImageDraw.Draw(key)
    for i,a in enumerate(poses):
        a=samples.rgba(a) if a.dtype!=np.uint8 else a
        x=i%4*w;y=i//4*(h+22);key.paste(Image.fromarray(rgb(a)),(x,y+22));kd.text((x+4,y+4),f'K{i}',fill='black')
    key.save(evidence/(name+'-keys.png'))
    transitions=[i for i in range(1,ticks) if events[i]['pose']!=events[i-1]['pose']]
    cuts=transitions.copy()
    if name=='motion-foreman-bell':
        cuts=sorted(set([*cuts,183]))
    if name=='motion-avatar_thumbsup-trophy':cuts=sorted(set([*cuts,164]))
    sw,sh=w//2,h//2
    handoff=Image.new('RGB',(sw*5,len(cuts)*(sh+20)),(222,222,222));hd=ImageDraw.Draw(handoff)
    for row,cut in enumerate(cuts):
        for col in range(5):
            t=max(0,min(ticks-1,cut-2+col));x=col*sw;y=row*(sh+20);handoff.paste(Image.fromarray(rgb(frames[t])).resize((sw,sh)),(x,y+20));hd.text((x+4,y+3),f't{t:03d} K{events[t]["pose"]}',fill='black')
    handoff.save(evidence/(name+'-handoff.png'))
    (evidence/(name+'-events.json')).write_text(json.dumps(events,indent=2))
    if video:
        path=evidence/(name+'-preview.mp4')
        proc=subprocess.Popen(['ffmpeg','-y','-loglevel','error','-f','rawvideo','-vcodec','rawvideo','-pix_fmt','rgb24','-s',f'{w}x{h}','-r','24','-i','-','-vf','scale=iw*4:ih*4:flags=neighbor','-c:v','libx264','-crf','18','-pix_fmt','yuv420p','-movflags','+faststart',str(path)],stdin=subprocess.PIPE)
        for _ in range(2):
            for a in frames:proc.stdin.write(rgb(a).tobytes())
        proc.stdin.close();assert proc.wait()==0
    diffs=[float(np.abs(rgb(frames[t]).astype(float)-rgb(frames[(t+1)%ticks]).astype(float)).mean()) for t in range(ticks)]
    result=dict(clip=name,uniqueCells=len(unique),seam=diffs[-1],meanChange=sum(diffs)/ticks,maxChange=max(diffs),expressiveDrawings=len(set(e['pose'] for e in events)),transitions=transitions)
    result.update(headRangePx=[round(min(heights),2),round(max(heights),2)],
                  headMaxToMin=round(max(heights)/min(heights),4),
                  actorEquivalentRangePx=[round(min(areas),2),round(max(areas),2)],
                  restHeadPx=heights[0],restSupport=resting,**matte_report,
                  measuredBodyPoses=len(body_frames),activeEffectTicks=[e['tick'] for e in events if e.get('effects')])
    if fixed_camera:result['fixedCameraPx']=fixed_camera
    if ticks==STORY_TICKS:
        result.update(seconds=ticks/24,beatSeconds=[BEAT_TICKS/24]*5,maxHold=max_hold,seamHold=seam_hold)
    print(json.dumps(result),flush=True)
    return spec,result,contact

def main():
    p=argparse.ArgumentParser();p.add_argument('--output','--output-dir',type=Path,default=ROOT/'assets/avatars');p.add_argument('--evidence',type=Path,required=True);p.add_argument('--clips',nargs='*');p.add_argument('--video',action='store_true');args=p.parse_args()
    args.output=args.output.resolve()
    canonical=args.output==(ROOT/'assets/avatars').resolve()
    if args.clips:
        available={f'motion-{role}-{clip}' for role,clips in CATALOG.items() for clip in clips}
        if not set(args.clips)<=available:p.error('unknown story in --clips')
    transaction=staged_publication(args.output) if canonical else nullcontext(args.output)
    with transaction as output:
        args.output=output
        compile_stories(args)
        if canonical:validate_disk(output,CATALOG)

def compile_stories(args):
    args.output.mkdir(parents=True,exist_ok=True);cv.setNumThreads(1)
    manifest_path=args.output/'motion-manifest.json'
    manifest=json.loads(manifest_path.read_text()) if args.clips and manifest_path.exists() else {}
    checks_path=args.evidence/'asset-checks.json'
    checks_by_id={r['clip']:r for r in json.loads(checks_path.read_text())} if args.clips and checks_path.exists() else {}
    overviews={True:[],False:[]}
    for role,clips in CATALOG.items():
        stance=None
        for clip in clips:
            name=f'motion-{role}-{clip}'
            if args.clips and name not in args.clips:continue
            frames,poses,events=render_story(name)
            spec,check,contact=compile_clip(name,frames,poses,events,args.output,args.evidence,args.video)
            stance=check_role_stance(stance,check['restHeadPx'],check['restSupport'])
            manifest[name]=spec;checks_by_id[name]=check
    if len(manifest)==27 and (not args.clips or all((args.evidence/(key+'-story-contact.png')).exists() for key in manifest)):
        for role,clips in CATALOG.items():
            for clip in clips:
                human_flag=role.startswith('avatar_') and role!='avatar_foldcat'
                overviews[human_flag].append(Image.open(args.evidence/f'motion-{role}-{clip}-story-contact.png').convert('RGB'))
        assert len(overviews[True])==12 and len(overviews[False])==15
        for human_flag,rows in overviews.items():
            out=Image.new('RGB',(rows[0].width,sum(r.height for r in rows)),(222,222,222));y=0
            for row in rows:out.paste(row,(0,y));y+=row.height
            out.save(args.evidence/('all-human-stories-overview.png' if human_flag else 'all-cat-stories-overview.png'))
    if not args.clips:assert len(manifest)==27
    temporary=manifest_path.with_suffix('.json.tmp');temporary.write_text(json.dumps(manifest,indent=2)+'\n');temporary.replace(manifest_path)
    if not args.clips:
        result=validate_disk(args.output,CATALOG)
        (args.evidence/'disk-validation.json').write_text(json.dumps(result,indent=2)+'\n')
    write_report(args.evidence/'head-calibration.json')
    checks_path.write_text(json.dumps(list(checks_by_id.values()),indent=2)+'\n')
if __name__=='__main__':main()
