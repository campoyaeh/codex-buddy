#!/usr/bin/env python3
"""Bake the active five-second performances into transparent, lossless WebP atlases."""
import argparse
import hashlib
import json
import subprocess
from contextlib import nullcontext
from pathlib import Path

import cv2 as cv
import numpy as np
from PIL import Image, ImageDraw

from story_motion.beats import FPS, STORY_TICKS, check_exposures
from story_motion.calibration import write_report
from story_motion.joint_rig import exposures
from story_motion.painted import ART
from story_motion.publication import staged_publication
from story_motion.stories import CATALOG
from story_motion.validation import validate_disk

ROOT = Path(__file__).resolve().parents[1]


def composite(frame):
    alpha = frame[:, :, 3:4].astype(np.float32) / 255
    return np.uint8(np.rint(frame[:, :, :3]*alpha + 222*(1-alpha)))


def compile_clip(name, frames, output):
    height, width = frames[0].shape[:2]
    unique, indices, schedule = [], {}, []
    for frame in frames:
        frame[frame[:, :, 3] == 0] = 0
        key = hashlib.sha256(frame.tobytes()).digest()
        if key not in indices:
            indices[key] = len(unique)
            unique.append(frame)
        schedule.append(indices[key])
    max_hold, seam_hold = check_exposures(schedule)
    rows = (len(unique) + 15) // 16
    assert 1 <= rows <= 8 and len(unique) >= 100, (name, len(unique))
    atlas = Image.new('RGBA', (width*16, height*rows))
    for i, frame in enumerate(unique):
        atlas.paste(Image.fromarray(frame), ((i%16)*width, (i//16)*height))
    atlas.save(output/(name+'.webp'), lossless=True, method=4)
    if height == 200:
        atlas.crop((0,0,atlas.width,height)).save(output/(name+'-intro.webp'), lossless=True, method=4)
    spec = dict(cols=16, rows=rows, fps=FPS, schedule=schedule, cyclesPerPair=1)
    check = dict(clip=name, seconds=len(schedule)/FPS, uniqueCells=len(unique), maxHold=max_hold, seamHold=seam_hold)
    return spec, check


def write_evidence(name, frames, evidence, video):
    height, width = frames[0].shape[:2]
    board = Image.new('RGB', (width*8, (height+20)*3), '#dedede')
    draw = ImageDraw.Draw(board)
    draw.text((3,2), name, fill='#292622')
    for i, tick in enumerate(range(0, STORY_TICKS, 10)):
        x, y = i%8*width, i//8*(height+20)
        board.paste(Image.fromarray(composite(frames[tick])), (x,y+20))
    board.save(evidence/(name+'-storyboard.png'))
    if video:
        with subprocess.Popen(['ffmpeg','-y','-loglevel','error','-f','rawvideo','-pix_fmt','rgb24',
                               '-s',f'{width}x{height}','-r',str(FPS),'-i','-','-c:v','libx264',
                               '-pix_fmt','yuv420p',str(evidence/(name+'-preview.mp4'))], stdin=subprocess.PIPE) as encoder:
            for frame in frames:
                encoder.stdin.write(composite(frame).tobytes())
            encoder.stdin.close()
            if encoder.wait():
                raise RuntimeError('Video export failed for '+name)


def compile_stories(output, evidence, selection, video):
    cv.setNumThreads(1)
    output.mkdir(parents=True, exist_ok=True)
    evidence.mkdir(parents=True, exist_ok=True)
    rigs = json.loads((ART.parent/'joint-tracks.json').read_text())
    path = output/'motion-manifest.json'
    manifest = json.loads(path.read_text()) if selection and path.exists() else {}
    checks_path = evidence/'asset-checks.json'
    checks = {c['clip']:c for c in json.loads(checks_path.read_text())} if selection and checks_path.exists() else {}
    for role, clips in CATALOG.items():
        for clip in clips:
            name = f'motion-{role}-{clip}'
            if selection and name not in selection:
                continue
            frames = exposures(name, rigs)
            manifest[name], checks[name] = compile_clip(name, frames, output)
            write_evidence(name, frames, evidence, video)
            print(json.dumps(checks[name]), flush=True)
    tmp = path.with_suffix('.json.tmp')
    tmp.write_text(json.dumps(manifest, indent=2)+'\n')
    tmp.replace(path)
    result = validate_disk(output, CATALOG, selection=set(manifest) if selection else None)
    (evidence/'disk-validation.json').write_text(json.dumps(result, indent=2)+'\n')
    checks_path.write_text(json.dumps(list(checks.values()), indent=2)+'\n')
    if not selection:
        write_report(evidence/'head-calibration.json')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output','--output-dir', type=Path, default=ROOT/'assets/avatars')
    parser.add_argument('--evidence', type=Path, required=True)
    parser.add_argument('--clips', nargs='*')
    parser.add_argument('--video', action='store_true')
    args = parser.parse_args()
    available = {f'motion-{role}-{clip}' for role,clips in CATALOG.items() for clip in clips}
    if args.clips and not set(args.clips) <= available:
        parser.error('unknown story in --clips')
    output = args.output.resolve()
    canonical = output == (ROOT/'assets/avatars').resolve()
    with staged_publication(output) if canonical else nullcontext(output) as candidate:
        compile_stories(candidate, args.evidence, args.clips, args.video)
        if canonical and args.clips:
            validate_disk(candidate, CATALOG)


if __name__ == '__main__':
    main()
