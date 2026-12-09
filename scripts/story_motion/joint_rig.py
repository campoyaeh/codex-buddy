"""Offline articulation of painted character poses and their detached props."""
import json

import cv2 as cv
import numpy as np
from PIL import Image
from scipy.interpolate import PchipInterpolator
from scipy.optimize import linear_sum_assignment

from .beats import FPS, STORY_TICKS
from .measurements import flattened_gray
from .painted import ART
from .samples import effect, pm, rgba
from . import props

DRAW_FPS = 24
DRAWINGS = STORY_TICKS * DRAW_FPS // FPS


def pixels(image, coordinates, border=cv.BORDER_CONSTANT):
    return cv.remap(image, coordinates.astype(np.float32), None, cv.INTER_LINEAR, borderMode=border)


def objects(image):
    # Only detached painted islands can move as rigid plates. A hand holding a
    # prop remains attached to its named joint and is carried by the actor mesh.
    count, labels, stats, centers = cv.connectedComponentsWithStats((image[:, :, 3] > 12).astype('uint8'))
    body = 1 + np.argmax(stats[1:, cv.CC_STAT_AREA])
    props = []
    for i in range(1, count):
        area = stats[i, cv.CC_STAT_AREA]
        if i == body or area < 12 or area >= stats[body, cv.CC_STAT_AREA] * .55:
            continue
        mask = labels == i
        color = np.median(image[:, :, :3][mask], axis=0)
        props.append((centers[i], area, color, cv.dilate(mask.astype('uint8'), np.ones((3, 3), 'uint8')).astype(bool)))
    return props


def match_props(left, right, width):
    if not left or not right:
        return []
    costs = [[np.linalg.norm(a[0] - b[0]) / width * 2.5 + abs(np.log(a[1] / b[1])) +
              np.linalg.norm(a[2] - b[2]) / 95 for b in right] for a in left]
    rows, cols = linear_sum_assignment(costs)
    return [(left[i], right[j]) for i, j in zip(rows, cols) if costs[i][j] < 1.35]


def joint_field(grid, positions, offsets, width):
    # Blend neighboring bone influences. Radius is in canvas units and stays
    # constant across all poses of a character. The last pin is the rigid head.
    weights = np.full(grid.shape[:2], .04, np.float32)
    movement = np.zeros_like(grid)
    for i, (center, delta) in enumerate(zip(positions, offsets)):
        head = i == len(positions) - 1
        radius = width * (.145 if head else .087)
        dist2 = np.sum((grid - center) ** 2, axis=2)
        w = np.exp(-dist2 / (2 * radius ** 2)) * (3 if head else 1)
        weights += w
        movement += w[:, :, None] * delta
    return movement / weights[:, :, None]


def correspondence(target, source, grid, target_pins, source_pins, flow):
    width = target.shape[1]
    guess = grid + joint_field(grid, target_pins, source_pins - target_pins, width)
    aligned = pixels(flattened_gray(source), guess)
    residual = flow.calc(flattened_gray(target), aligned, None)
    # Composition preserves the joint-space alignment under dense refinement.
    return pixels(guess, grid + residual, cv.BORDER_REPLICATE) - grid


def inverse_sample(grid, displacement, fraction):
    coord = grid - fraction * displacement
    for _ in range(3):
        update = grid - fraction * pixels(displacement, coord, cv.BORDER_REPLICATE)
        coord = (coord + update) * .5
    return coord


def transition(left, right, times, pins_at, grid, flow, fixed_key):
    first, last = times
    pins_a, pins_b = pins_at(first), pins_at(last)
    original_left, original_right = left, right
    attachments = [] if fixed_key else match_props(objects(left), objects(right), left.shape[1])
    left, right = left.copy(), right.copy()
    plates = []
    for a, b in attachments:
        # Keep the entire feather around a detached object with its own plate.
        plates.append((a[0], b[0], pm(left * a[3][:, :, None]), pm(right * b[3][:, :, None])))
        left[a[3]] = 0
        right[b[3]] = 0
    forward = correspondence(left, right, grid, pins_a, pins_b, flow)
    backward = correspondence(right, left, grid, pins_b, pins_a, flow)
    actor_a, actor_b = pm(left), pm(right)
    for index in range(int(np.ceil(first)), int(np.ceil(last))):
        u = (index - first) / (last - first)
        joints = pins_at(index)
        # Both textures follow the same curved joint paths. Use correspondence
        # only for the residual change in shape between the painted extremes.
        bend = joint_field(grid, joints, joints - ((1-u)*pins_a + u*pins_b), left.shape[1])
        target = grid - bend
        a = pixels(actor_a, inverse_sample(target, forward, u))
        b = pixels(actor_b, inverse_sample(target, backward, 1-u))
        blend = u*u*(3-2*u)
        actor = a*(1-blend) + b*blend
        for origin, end, plate_a, plate_b in plates:
            delta = (end-origin).astype(np.float32)
            center = origin + u*delta
            offset = pixels(bend, np.float32(center).reshape(1, 1, 2))[0, 0]
            prop = pixels(plate_a, grid-u*delta-offset)*(1-blend) + pixels(plate_b, grid+(1-u)*delta-offset)*blend
            actor = prop + actor*(1-prop[:, :, 3:4])
        result = rgba(actor)
        # Preserve solid outlines across disocclusions. Both texture samples
        # above are premultiplied, so empty RGB never contaminates a fur edge.
        alpha = result[:, :, 3].astype(np.float32) / 255
        strength = 4*u*(1-u)
        result[:, :, 3] = np.rint(255*np.clip((alpha-.5)*(1+.9*strength)+.5, 0, 1))
        if fixed_key:
            result = props.stationary_key(result, original_left, original_right, u)
        # Render a single crisp contour at occlusions. Use the distance to
        # solid ink so the feather remains attached to its visible silhouette.
        alpha = result[:,:,3]
        distance = cv.distanceTransform((alpha < 190).astype(np.uint8), cv.DIST_L2, 3)
        result[:,:,3] = np.rint(alpha * np.clip(2.2-distance, 0, 1))
        yield result


def render_motion(name, rig):
    plan = json.loads((ART/(name+'.json')).read_text())
    with Image.open(ART/(name+'.png')) as source:
        sheet = np.array(source.convert('RGBA'))
    width, height = plan['tile']
    cues = [c['pose'] for beat in plan['beats'] for c in beat]
    anchors = [round(k*(len(cues)-1)/8) for k in range(8)]
    assert [cues[i] for i in anchors] == rig['poses'] and cues[-1] == cues[0], name
    keys = rig['frames'] + [DRAWINGS-1]
    times = np.interp(np.arange(len(cues)), anchors+[len(cues)-1], keys)
    pin_keys = np.array(list(rig['pins'].values()), dtype=np.float32).transpose(1, 0, 2) * (width/100)
    joint_track = PchipInterpolator(keys, np.concatenate([pin_keys, pin_keys[:1]]), axis=0)
    heads = np.array([plan['landmarks'][k]['collar'] for k in cues], dtype=np.float32)
    heads[:, 1] -= heads[:, 2] * .72
    head_track = PchipInterpolator(times, heads[:, :2], axis=0)

    def pins_at(t):
        return np.vstack([joint_track(t), head_track(t)]).astype(np.float32)

    def pose(k):
        r, c = divmod(k, plan['cols'])
        return sheet[r*height:(r+1)*height, c*width:(c+1)*width]

    y, x = np.indices((height,width), dtype=np.float32)
    grid = np.stack([x,y], axis=-1)
    estimator = cv.DISOpticalFlow_create(cv.DISOPTICAL_FLOW_PRESET_MEDIUM)
    estimator.setFinestScale(0)
    poses = [pose(k).copy() for k in cues]
    separate_prop = {'motion-avatar_sunny-pompom':props.pompoms, 'motion-foreman-patrol':props.patrol}.get(name)
    compose = separate_prop(poses,times) if separate_prop else None
    frames = []
    for index, (left, right) in enumerate(zip(poses, poses[1:])):
        samples = transition(left, right, times[index:index+2], pins_at, grid, estimator,
                             name == 'motion-avatar_bear-returnkey')
        for frame in samples:
            if compose:
                frame = compose(frame, len(frames))
            # Leave the same two-pixel gutter as the original transparent tiles.
            frame[:2] = frame[-2:] = frame[:,:2] = frame[:,-2:] = 0
            frames.append(frame)
    frames.append(frames[0].copy())
    assert len(frames) == DRAWINGS
    return frames


def exposures(name, rigs):
    if name == 'motion-foreman-bell':
        from .bell_rig import bell_frames
        samples = bell_frames(DRAWINGS, DRAW_FPS)
    else:
        samples = render_motion(name, rigs[name])
    plan = json.loads((ART/(name+'.json')).read_text())
    result = []
    for tick in range(STORY_TICKS):
        frame = samples[tick * DRAW_FPS // FPS]
        if name != 'motion-foreman-bell':
            for fx in plan.get('effects', []):
                if fx['start'] <= tick < fx['end']:
                    flash = effect(tuple(plan['tile']), fx['kind'], fx['point'])
                    frame = rgba(flash + pm(frame)*(1-flash[:,:,3:4]))
        result.append(frame)
    return result
