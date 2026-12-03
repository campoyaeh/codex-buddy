#!/usr/bin/env python3
"""Build the native partner atlases from single-row RGBA pose strips (NumPy + OpenCV)."""
import argparse
import json
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import cv2 as cv
import numpy as np

from prop_motion import render_prop_frames


FLOW_WIDTH, FLOW_HEIGHT = 160, 128
FRAME_COUNT, COLUMNS = 128, 16



def premultiply(image):
    pixels = image.astype(np.float32)
    pixels[:, :, :3] *= pixels[:, :, 3:4] / 255
    return pixels


def rgba(pixels):
    alpha = pixels[:, :, 3:4]
    color = pixels[:, :, :3] * 255 / np.maximum(alpha, 1)
    return np.clip(np.rint(np.dstack((color, alpha))), 0, 255).astype(np.uint8)


def sample(image, coords):
    return cv.remap(image, coords, None, cv.INTER_LINEAR, borderMode=cv.BORDER_REPLICATE)


def pose_features(pose):
    alpha = pose[:, :, 3] / 255
    mask = (alpha > .5).astype(np.uint8)
    inside = cv.distanceTransform(mask, cv.DIST_L2, 5)
    outside = cv.distanceTransform(1 - mask, cv.DIST_L2, 5)
    # Distance to the silhouette gives even an empty gap a direction toward the limb.
    distance = np.clip(inside - outside, -30, 30) * .07
    color = pose[:, :, :3] / 255 + .4 * (1 - alpha[:, :, None])
    return np.dstack((distance, color, alpha * .65)).astype(np.float32)


def blur(values, sigma):
    return cv.GaussianBlur(values, (0, 0), sigma)


def gradients(features):
    return (cv.Sobel(features, -1, 1, 0, scale=.125),
            cv.Sobel(features, -1, 0, 1, scale=.125))


def midpoint_field(first, second):
    # Solve both directions together. A point at x in the common midpoint maps
    # to x-field in the first drawing and x+field in the second drawing.
    field = None
    for scale, iterations in ((.25, 32), (.5, 26), (1, 18)):
        size = (int(FLOW_WIDTH * scale), int(FLOW_HEIGHT * scale))
        left = cv.resize(first, size, interpolation=cv.INTER_AREA)
        right = cv.resize(second, size, interpolation=cv.INTER_AREA)
        grid = np.dstack(np.meshgrid(np.arange(size[0]), np.arange(size[1]))).astype(np.float32)
        field = np.zeros_like(grid) if field is None else cv.resize(field, size) * 2
        left_x, left_y = gradients(left)
        right_x, right_y = gradients(right)
        for _ in range(iterations):
            before, after = grid - field, grid + field
            error = sample(left, before) - sample(right, after)
            dx = sample(left_x, before) + sample(right_x, after)
            dy = sample(left_y, before) + sample(right_y, after)
            # Local least-squares registration across distance, color and alpha.
            xx = blur((dx * dx).sum(axis=2), 1.05) + .0007
            yy = blur((dy * dy).sum(axis=2), 1.05) + .0007
            xy = blur((dx * dy).sum(axis=2), 1.05)
            bx = blur((dx * error).sum(axis=2), 1.05)
            by = blur((dy * error).sum(axis=2), 1.05)
            determinant = xx * yy - xy * xy
            step = np.dstack(((yy * bx - xy * by) / determinant,
                              (xx * by - xy * bx) / determinant))
            step /= np.maximum(1, np.linalg.norm(step, axis=2, keepdims=True) / .8)
            field = blur(field + .8 * blur(step, 1), .7)

    # Relax sharp bends around unmatched fingers, ears and props. Preserve rigid
    # translations elsewhere, so large movements still travel the full distance.
    for _ in range(32):
        dx, dy = gradients(field)
        strain = np.sqrt((dx * dx + dy * dy).sum(axis=2))
        if strain.max() < .83:
            break
        weight = cv.dilate(np.clip((strain - .68) * 5, 0, 1), np.ones((5, 5), np.uint8))
        field += weight[:, :, None] * (blur(field, 1.5) - field)
    return field


def inbetween(left, right, field, grid, fraction):
    if fraction == 0:
        return rgba(left)
    # Invert the motion of the midpoint to locate one source texture. Using one
    # exposure for the entire frame preserves occlusions and a single silhouette.
    offset = field
    for _ in range(8):
        offset = sample(field, grid - (2 * fraction - 1) * offset)
    if fraction <= .5:
        return rgba(sample(left, grid - 2 * fraction * offset))
    return rgba(sample(right, grid + 2 * (1 - fraction) * offset))


def encode(source, output):
    strip = cv.imread(str(source), cv.IMREAD_UNCHANGED)
    if strip is None or strip.ndim != 3 or strip.shape[2] != 4:
        raise ValueError(f"Expected an RGBA pose strip: {source}")
    height = strip.shape[0]
    width = height * 5 // 4
    if height not in (128, 200) or strip.shape[1] % width:
        raise ValueError(f"Invalid 5:4 motion cells: {source}")
    count = strip.shape[1] // width
    if count < 2:
        raise ValueError(f"Need at least two poses in {source}")
    cells = np.hsplit(strip, count)
    performance_path = source.parent / "prop-performances.json"
    performances = json.loads(performance_path.read_text()) if performance_path.exists() else {}
    if source.stem in performances:
        frames = render_prop_frames(cells, performances[source.stem], FRAME_COUNT)
    else:
        grid = np.dstack(np.meshgrid(np.arange(width), np.arange(height))).astype(np.float32)
        poses = [premultiply(cell) for cell in cells]
        # Estimate motion at a bounded size, then sample the original artwork at
        # its native resolution. Retain face and clothing details between key poses.
        features = [pose_features(cv.resize(pose, (FLOW_WIDTH, FLOW_HEIGHT), interpolation=cv.INTER_AREA))
                    for pose in poses]
        frames = []
        for index, pose in enumerate(poses):
            following = (index + 1) % count
            field = midpoint_field(features[index], features[following])
            if height != FLOW_HEIGHT:
                field = cv.resize(field, (width, height)) * (height / FLOW_HEIGHT)
            first = (index * FRAME_COUNT + count - 1) // count
            end = ((index + 1) * FRAME_COUNT + count - 1) // count
            for frame in range(first, end):
                fraction = frame * count / FRAME_COUNT - index
                frames.append(inbetween(pose, poses[following], field, grid, fraction))

    atlas = np.vstack([np.hstack(frames[i:i + COLUMNS]) for i in range(0, FRAME_COUNT, COLUMNS)])
    dest = output / f"motion-{source.stem}.webp"
    quality = 98 if height == 200 else 92
    if height == 200:
        intro = dest.with_name(dest.stem + "-intro.webp")
        if not cv.imwrite(str(intro), atlas[:height], [cv.IMWRITE_WEBP_QUALITY, quality]):
            raise OSError(intro)
    if not cv.imwrite(str(dest), atlas, [cv.IMWRITE_WEBP_QUALITY, quality]):
        raise OSError(dest)


def main():
    root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("strips", nargs="*", type=Path)
    parser.add_argument("--output", type=Path, default=root / "assets/avatars")
    args = parser.parse_args()
    strips = args.strips or sorted((root / "artwork/motion-keys").glob("*.png"))
    if not strips:
        parser.error("No pose strips found")
    args.output.mkdir(parents=True, exist_ok=True)
    cv.setNumThreads(1)
    with ThreadPoolExecutor(max_workers=3) as pool:
        list(pool.map(lambda path: encode(path, args.output), strips))


if __name__ == "__main__":
    main()
