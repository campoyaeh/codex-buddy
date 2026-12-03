"""Animate one illustrated pose per prop gag on a continuous, looping motion path."""
import cv2 as cv
import numpy as np


def controls(landmarks):
    # Each annotated pose follows both eyes, both hands, both feet, waist and prop.
    points = np.asarray(landmarks, np.float32)
    eye_axis = points[1] - points[0]
    down = np.array([-eye_axis[1], eye_axis[0]], np.float32)
    center = points[:2].mean(axis=0)
    return np.vstack((points, center - 1.2 * down, center + down,
                      center - eye_axis, center + eye_axis)).astype(np.float32)


def inverse_map(grid, target, source):
    """Moving least squares similarity transform, evaluated on a four-pixel mesh."""
    # Weighted local rotations/scales keep a face or a prop rigid near its handles.
    dx = grid[:, :, None, 0] - target[:, 0]
    dy = grid[:, :, None, 1] - target[:, 1]
    weight = 1 / (dx * dx + dy * dy + 9) ** 1.6
    weight /= weight.sum(axis=2, keepdims=True)
    p = weight @ target
    q = weight @ source
    px = target[:, 0] - p[:, :, 0:1]
    py = target[:, 1] - p[:, :, 1:2]
    qx = source[:, 0] - q[:, :, 0:1]
    qy = source[:, 1] - q[:, :, 1:2]
    norm = np.maximum((weight * (px * px + py * py)).sum(axis=2), .001)
    real = (weight * (px * qx + py * qy)).sum(axis=2) / norm
    imag = (weight * (px * qy - py * qx)).sum(axis=2) / norm
    x, y = (grid - p).transpose(2, 0, 1)
    return q + np.dstack((real*x - imag*y, imag*x + real*y))


def render_prop_frames(poses, performance, frame_count):
    """Follow authored beats from one exposure, including through the loop seam."""
    pose = poses[performance["pose"]]
    height, width = pose.shape[:2]
    anchors = np.asarray(performance["anchors"], np.float32)
    offsets = np.asarray(performance["offsets"], np.float32)
    times = np.asarray([0, *performance["times"], 1])
    if (anchors.shape != (8, 2) or offsets.shape != (len(times)-2, 7, 2)
            or not np.all(np.diff(times) > 0)):
        raise ValueError("Invalid prop movement controls")
    rest = np.zeros((1, 7, 2), np.float32)
    beats = np.concatenate((rest, offsets, rest))

    # Render past the cell edge first. All frames then share one crop, so a
    # raised hand stays inside the atlas and the camera never follows the feet.
    pad, step = 24, 4
    y, x = np.mgrid[-pad:height+pad, -pad:width+pad].astype(np.float32)
    gy, gx = np.mgrid[-pad:height+pad+step:step, -pad:width+pad+step:step].astype(np.float32)
    mesh = np.dstack((gx, gy))
    sample_mesh = (np.dstack((x, y)) + pad) / step
    neutral = controls(anchors)
    source = pose.astype(np.float32)
    source[:, :, :3] *= source[:, :, 3:4] / 255
    maps = []
    bounds = np.zeros(x.shape, np.uint8)
    for index in range(frame_count):
        phase = index / frame_count
        beat = times.searchsorted(phase, side="right") - 1
        t = (phase - times[beat]) / (times[beat+1] - times[beat])
        t = t*t*(3-2*t)
        delta = (1-t)*beats[beat] + t*beats[beat+1]
        # Both eyes share a translation. Hands and prop can follow through
        # independently while the face keeps its original proportions.
        moved = controls(anchors + delta[[0,0,1,2,3,4,5,6]])
        field = inverse_map(mesh, moved, neutral)
        coords = cv.remap(field, sample_mesh, None, cv.INTER_LINEAR)
        alpha = cv.remap(pose[:, :, 3], coords, None, cv.INTER_LINEAR)
        np.maximum(bounds, alpha, out=bounds)
        maps.append(coords)

    x0, y0, w, h = cv.boundingRect(np.uint8(bounds > 2))
    scale = min(1, (width-4)/w, (height-4)/h)
    # Keep the original stage coordinates whenever they fit the complete motion.
    tx = np.clip(-pad*scale, 2-x0*scale, width-2-(x0+w)*scale)
    ty = np.clip(-pad*scale, 2-y0*scale, height-2-(y0+h)*scale)
    transform = np.float32([[scale,0,tx], [0,scale,ty]])
    # Compose the framing adjustment with each deformation before sampling:
    # each output pixel reads the original painting only once.
    frames = []
    for coords in maps:
        coords = cv.warpAffine(coords, transform, (width,height), borderValue=(-100,-100))
        pixels = cv.remap(source, coords, None, cv.INTER_LINEAR)
        pixels[:, :, :3] *= 255 / np.maximum(pixels[:, :, 3:4], 1)
        frames.append(np.clip(np.rint(pixels),0,255).astype(np.uint8))
    return frames
