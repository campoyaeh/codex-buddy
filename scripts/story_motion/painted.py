"""Render five painted action beats, including stepped follow-through and practical props."""
import json
from pathlib import Path

import cv2 as cv
import numpy as np
from PIL import Image

from .beats import BEATS, BEAT_TICKS, STORY_TICKS, check_pose_order
from .samples import effect, over, pm, rgba, rigid
from .measurements import validate_drawing_sizes

ART = Path(__file__).resolve().parents[2] / 'artwork/story-keys/beats'


def render_story(name):
    plan = json.loads((ART / (name + '.json')).read_text())
    width, height = plan['tile']
    with Image.open(ART / (name + '.png')) as image:
        sheet = np.array(image.convert('RGBA'))
    poses = []
    for i, mark in enumerate(plan['landmarks']):
        row, col = divmod(i, plan['cols'])
        poses.append(sheet[row*height:(row+1)*height, col*width:(col+1)*width].copy())
    validate_drawing_sizes(poses,plan['landmarks'])
    assert len(plan['beats']) == len(BEATS)
    frames, events = [], []
    bell = None
    if plan.get('bell'):
        with Image.open(ART / 'foreman-bell-prop.png') as prop:
            bell = pm(np.array(prop.convert('RGBA')))
    for beat, cues in enumerate(plan['beats']):
        assert sum(c['ticks'] for c in cues) == BEAT_TICKS, (name, beat)
        for cue in cues:
            k, duration = cue['pose'], cue['ticks']
            original = pm(poses[k])
            landmark = plan['landmarks'][k]
            for t in range(duration):
                # Quantize secondary acting to two or three exposures per drawing.
                # At planted contacts only the head follows through, around the collar.
                steps = cue.get('angles', [0])
                phase = min(len(steps)-1, t*len(steps)//duration)
                angle = steps[phase]
                body = original
                if angle:
                    cx, cy, radius = landmark['collar']
                    top = np.zeros_like(original)
                    x1, x2 = max(0,cx-radius), min(width,cx+radius+1)
                    top[:cy+1,x1:x2] = original[:cy+1,x1:x2]
                    base = original.copy()
                    base[:max(cy-2,0),x1:x2] = 0
                    body = over(base, rigid(top, angle=angle, pivot=(cx,cy)))
                if bell is not None and not cue.get('bakedBell'):
                    press = cue.get('press', [0])
                    offset = press[min(len(press)-1,t*len(press)//duration)]
                    body = over(rigid(bell, y=offset), body)
                tick = len(events)
                active_effects = []
                for fx in plan.get('effects', []):
                    if fx['start'] <= tick < fx['end']:
                        age = (tick-fx['start'])//3
                        span = (fx['end']-fx['start']+2)//3
                        # A two-to-four-tick impact needs an opaque ink center.
                        # Long accents can still ease in and out over several exposures.
                        amount = 1 if fx['end']-fx['start']<=4 else min(1, (age+1)/2, (span-age)/2)
                        active_effects.append(fx['kind'])
                        body = over(body, effect((width,height),fx['kind'],fx['point'],amount))
                frames.append(rgba(body))
                event = {'tick':tick,'beat':beat,'pose':k, 'periodic':cue.get('periodic', False)}
                if active_effects:event['effects'] = active_effects
                if angle:event['angle'] = angle
                events.append(event)
    assert len(frames) == STORY_TICKS and np.array_equal(frames[0],frames[-1]), name + ' open loop'
    check_pose_order(events)
    human = height == 200
    assert len({event['pose'] for event in events}) >= (32 if human else 25), name+' body drawing count'
    for cues in plan['beats']:
        assert len({cue['pose'] for cue in cues}) >= (6 if human else 5), name+' drawing density per beat'
    return frames, poses, events
