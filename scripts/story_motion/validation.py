"""Read back the actual active disk resources after atomic manifest replacement."""
import hashlib
import json
from pathlib import Path
import numpy as np
from PIL import Image
from .measurements import image_defects
from .beats import FPS, STORY_TICKS, check_exposures

def displayed(a):
    alpha=a[:,:,3:4].astype(np.uint16)
    return a[:,:,:3].astype(np.uint16)*alpha

def scheduled_cells(atlas, spec, width, height):
    cells = {}
    for index in set(spec['schedule']):
        row, col = divmod(index, spec['cols'])
        frame = atlas[row*height:(row+1)*height, col*width:(col+1)*width]
        cells[index] = frame
    return cells


def validate_mattes(cells, key):
    edges, haze = [], []
    for index, frame in sorted(cells.items()):
        edge, blocks = image_defects(frame)
        if edge:
            edges.append(index)
        haze.extend({'cell':index,'bounds':bounds} for bounds in blocks)
    assert not edges, (key, 'paint reaches canvas edge', edges)
    assert not haze, (key, 'detached studio matte', haze)
    return {'opaqueEdgeTouches':edges, 'lowAlphaHazeBlocks':haze}


def validate_disk(output,catalog,*,selection=None,expected_ticks=STORY_TICKS):
    output=Path(output);manifest=json.loads((output/'motion-manifest.json').read_text())
    expected={f'motion-{role}-{clip}' for role,clips in catalog.items() for clip in clips}
    assert len(expected)==27,'active manifest must exactly match catalog27'
    if selection is not None:
        selected=set(selection)
        assert selected and selected<=expected,'unknown staged story'
        expected=selected
    assert set(manifest)==expected,'active manifest must exactly match catalog27 or its explicit selection'
    humans={f'motion-{role}-{clip}' for role,clips in catalog.items() if role.startswith('avatar_') and role!='avatar_foldcat' for clip in clips}
    assert len(humans)==12
    humans &= expected
    fps = FPS if expected_ticks == STORY_TICKS else 24
    matte_checks={}
    for key,spec in manifest.items():
        rows=spec['rows'];schedule=spec['schedule'];w,h=(250,200) if key in humans else (160,128)
        assert type(rows) is int and 1<=rows<=8
        assert type(spec['cols']) is int and spec['cols']==16
        assert type(spec['fps']) is int and spec['fps']==fps
        cycles=1 if expected_ticks==STORY_TICKS else 2
        assert type(spec['cyclesPerPair']) is int and spec['cyclesPerPair']==cycles
        assert len(schedule)==expected_ticks and schedule[0]==0 and schedule[-1]==0
        if expected_ticks==STORY_TICKS:check_exposures(schedule)
        assert all(type(v) is int and 0<=v<16*rows for v in schedule)
        assert len(set(schedule))<=16*rows<=128
        with Image.open(output/(key+'.webp')) as image:
            image.load();assert image.size==(16*w,rows*h),key+' atlas dimensions'
            atlas=np.array(image.convert('RGBA'))
            first=atlas[:h]
        if key in humans:
            with Image.open(output/(key+'-intro.webp')) as image:
                image.load();assert image.size==(4000,200),key+' intro dimensions'
                intro=np.array(image.convert('RGBA'))
            assert np.array_equal(intro[:,:,3],first[:,:,3]) and np.array_equal(displayed(intro),displayed(first)),key+' intro differs'
        if expected_ticks==STORY_TICKS:
            cells = scheduled_cells(atlas, spec, w, h)
            # Decode visible pixels so duplicate cells with different indices
            # or different RGB behind alpha zero cannot inflate the count.
            visible = set()
            for cell in cells.values():
                sample = cell.copy()
                sample[sample[:, :, 3] == 0] = 0
                visible.add(hashlib.sha256(sample.tobytes()).digest())
            assert len(visible) >= 100, (key, 'too few distinct visible drawings', len(visible))
            matte_checks[key]=validate_mattes(cells,key)
    summary={'activeAtlases':len(expected),'activeHumanIntros':len(humans),'roles':len({key.rsplit('-',1)[0] for key in expected}),'fps':fps,'scheduleLength':expected_ticks,'cyclesPerPair':cycles,'diskReadback':'PASS'}
    print('DISK_VALIDATION '+json.dumps(summary),flush=True)
    return dict(summary,matteChecks=matte_checks)
