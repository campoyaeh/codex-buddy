"""Authoring-tool checks. Run with scripts/story_motion/requirements.txt installed."""
import copy
import importlib.util
import json
from pathlib import Path
import shutil
import sys
import tempfile
import unittest
import numpy as np
from PIL import Image
ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'scripts'))
from story_motion.calibration import annotations,source_cells,fit_drawing,span,supplemental,CALIBRATIONS
from story_motion.stories import CATALOG,strip,remove_blueprint
from story_motion.validation import validate_disk

class AuthoredGeometryTests(unittest.TestCase):
    def test_all_56_drawings_satisfy_anatomy_registration_and_full_source_bounds(self):
        expected=0
        for role,item in annotations()['supplemental'].items():
            for cell,origin,record in source_cells(role):
                with self.subTest(role=role,index=record['index']):
                    fit_drawing(role,cell,origin,record);r=CALIBRATIONS[f'{role}:{record["index"]}'];expected+=1
                    self.assertLess(abs(r['singularValues'][0]-r['singularValues'][1]),1e-6)
                    self.assertAlmostEqual(span(r['headFinal']),r['H_final'],places=6)
                    self.assertTrue(np.allclose(r['anchorFinal'],record['destination'],atol=1e-7))
                    h,w=cell.shape[:2];ys,xs=np.where(cell[:,:,3]>32)
                    transformed=np.column_stack([xs,ys,np.ones(len(xs))])@np.array(r['M']).T
                    size=(250,200) if role.startswith('avatar_') and role!='avatar_foldcat' else (160,128)
                    self.assertGreaterEqual(transformed.min(),0)
                    self.assertTrue(np.all(transformed.max(axis=0)<=np.array(size)-1))
                    if r['framingException']:
                        low,high=r['framingException']['band'];self.assertTrue(low<=r['H_final']<=high)
                    else:self.assertLessEqual(abs(r['H_final']-r['H_ref']),max(2,.05*r['H_ref']))
        self.assertEqual(expected,56)

    def test_unframeable_anchor_is_rejected_instead_of_silently_shrinking_head(self):
        cell,origin,record=source_cells('inspector')[0];record=copy.deepcopy(record);record['destination']=[0,0]
        with self.assertRaisesRegex(AssertionError,'REDRAW REQUIRED'):fit_drawing('inspector',cell,origin,record)

    def test_original_sources_are_not_rescaled(self):
        for role,item in annotations()['supplemental'].items():supplemental(role)
        self.assertEqual({r['originalScale'] for r in CALIBRATIONS.values()},{1.0})
        for role,clips in CATALOG.items():
            for clip in clips:
                if (role,clip) in [('foreman','bell'),('avatar_knitboy','parcels')]:continue
                a=strip(role,clip);self.assertTrue(all(p.shape[:2]==a[0].shape[:2] for p in a))

    def test_rolled_paper_removed_both_above_and_below_old_cutline(self):
        for i,a in enumerate(strip('foreman','roll')[:5]):
            b=remove_blueprint(a,'roll',i)
            rgb=b[:,:,:3].astype(int);blue=(rgb[:,:,2]>rgb[:,:,0]+4)&(rgb[:,:,1]>rgb[:,:,0]+4)&(b[:,:,3]>32)
            self.assertLess(int(blue[96:128,94:160].sum()),8)
            # At least 95% of the warm forepaw pixels inside the prop overlap survive.
            before=a[92:105,100:149];after=b[92:105,100:149];c=before[:,:,:3].astype(int)
            fur=(c[:,:,0]>170)&(c[:,:,1]>150)&(c[:,:,0]>c[:,:,2]+18)&(before[:,:,3]>190)
            if fur.any():self.assertGreaterEqual(np.mean(after[:,:,3][fur]>32),.95)

    def test_no_baked_floor_cones_remain_in_authored_reset_source(self):
        cell,origin,r=source_cells('avatar_polo')[1]
        color=cell[:,:,:3].astype(int)
        orange=(color[:,:,0]>180)&(color[:,:,1]>65)&(color[:,:,1]<165)&(color[:,:,2]<80)&(cell[:,:,3]>190)
        ys,xs=np.where(orange)
        # Navy/tan actor may have small warm skin pixels; no coherent orange cone.
        self.assertEqual(int(orange[int(cell.shape[0]*.8):].sum()),0)
        self.assertIn('without any floor cones',r['sourceAuthoring'])

class FiveSecondStoryTests(unittest.TestCase):
    def test_all_active_sources_have_distinct_drawings_and_matching_resting_geometry(self):
        from story_motion.painted import ART
        from story_motion.measurements import validate_drawing_sizes, check_role_stance
        from story_motion.beats import BEAT_TICKS,check_pose_order
        for role,clips in CATALOG.items():
            reference=None
            for clip in clips:
                with self.subTest(role=role,clip=clip):
                    name=f'motion-{role}-{clip}'
                    plan=json.loads((ART/(name+'.json')).read_text())
                    w,h=plan['tile']
                    sheet=np.array(Image.open(ART/(name+'.png')).convert('RGBA'))
                    poses=[sheet[(k//8)*h:(k//8+1)*h,(k%8)*w:(k%8+1)*w] for k in range(len(plan['landmarks']))]
                    heights=validate_drawing_sizes(poses,plan['landmarks'])
                    reference=check_role_stance(reference,heights[0],plan['landmarks'][0]['support'])
                    min_total,min_beat=(32,6) if h==200 else (25,5)
                    distinct=set()
                    events=[]
                    for cues in plan['beats']:
                        self.assertEqual(sum(c['ticks'] for c in cues),BEAT_TICKS)
                        actual={poses[c['pose']].tobytes() for c in cues}
                        self.assertGreaterEqual(len(actual),min_beat)
                        distinct.update(actual)
                        events.extend(c for c in cues for _ in range(c['ticks']))
                    self.assertEqual(len(events),240)
                    check_pose_order(events)
                    self.assertGreaterEqual(len(distinct),min_total)

    def test_bell_impact_survives_webp_encoding_only_at_the_second_press(self):
        folder=ROOT/'assets/avatars'
        name='motion-foreman-bell'
        spec=json.loads((folder/'motion-manifest.json').read_text())[name]
        atlas=np.array(Image.open(folder/(name+'.webp')).convert('RGBA'))
        # In the approved rig the quiet brass arc becomes visible just after
        # the second strike at 3.59 s, above and to the right of the dome.
        active = []
        for tick, cell in enumerate(spec['schedule']):
            row, col = divmod(cell, spec['cols'])
            arc = atlas[row*128+106:row*128+114, col*160+123:col*160+130]
            if (arc[:, :, 3] > 30).sum() >= 3:
                active.append(tick)
        self.assertEqual(active, list(range(174, 192)))

    def test_return_key_camera_rejects_the_previous_jump_and_measures_every_active_cell(self):
        from story_motion.measurements import validate_return_key_camera
        from story_motion.validation import scheduled_cells
        name='motion-avatar_bear-returnkey'
        with Image.open(ROOT/'Tests/fixtures/story-camera'/(name+'.png')) as source:
            before=np.array(source.convert('RGBA'))
        with self.assertRaisesRegex(AssertionError,'return-key camera jump'):
            validate_return_key_camera(np.hsplit(before,2))
        art=ROOT/'assets/avatars'
        spec=json.loads((art/'motion-manifest.json').read_text())[name]
        with Image.open(art/(name+'.webp')) as source:
            cells=scheduled_cells(np.array(source.convert('RGBA')),spec,250,200)
        measured=validate_return_key_camera(list(cells.values()))
        self.assertTrue(all(72<=m['baseWidth']<=78 for m in measured))

    def test_patrol_has_one_moving_traffic_cone_on_every_painted_exposure(self):
        import cv2 as cv
        from story_motion.validation import scheduled_cells
        art=ROOT/'assets/avatars'
        name='motion-foreman-patrol'
        spec=json.loads((art/'motion-manifest.json').read_text())[name]
        with Image.open(art/(name+'.webp')) as source:
            cells=scheduled_cells(np.array(source.convert('RGBA')),spec,160,128)
        centers={}
        for index,frame in cells.items():
            hue,saturation,value=cv.cvtColor(frame[:,:,:3],cv.COLOR_RGB2HSV).transpose(2,0,1)
            # The lower orange stripe remains visible when a paw covers the tip.
            stripe=(saturation>142)&(value>145)&(hue>5)&(hue<24)&(frame[:,:,3]>165)
            count,_,stats,centroids=cv.connectedComponentsWithStats(stripe[110:121].astype(np.uint8))
            cones=[centroids[i,0] for i in range(1,count) if stats[i,4]>=12 and stats[i,2]>=4]
            self.assertEqual(len(cones),1,(index,cones))
            centers[index]=cones[0]
        xs=[centers[index] for index in spec['schedule']]
        self.assertLessEqual(max(abs(np.diff(xs))),14)
        self.assertGreater(max(xs)-min(xs),50)

    def test_trophy_flash_appears_at_the_latch_for_three_encoded_ticks(self):
        from story_motion.validation import scheduled_cells
        art=ROOT/'assets/avatars'
        name='motion-avatar_thumbsup-trophy'
        spec=json.loads((art/'motion-manifest.json').read_text())[name]
        with Image.open(art/(name+'.webp')) as source:
            cells=scheduled_cells(np.array(source.convert('RGBA')),spec,250,200)
        # Match the whole three-ray pattern directly in each decoded exposure.
        from story_motion.samples import rgba, effect
        reference=rgba(effect((250,200),'latchFlash',(141,91))).astype(int)
        ink=(reference[:,:,3]>240)&(reference[:,:,0]>165)
        self.assertGreaterEqual(int(ink.sum()),20)
        active=[]
        for tick,index in enumerate(spec['schedule']):
            pixels=cells[index][ink].astype(int)
            matching=(np.abs(pixels[:,:3]-reference[ink,:3]).max(1)<=10)&(pixels[:,3]>230)
            if matching.mean()>.85:active.append(tick)
        self.assertEqual(active,[163,164,165])

    def test_pompom_layers_preserve_the_face_at_authored_poses(self):
        from story_motion.painted import ART
        name = 'motion-avatar_sunny-pompom'
        plan = json.loads((ART/(name+'.json')).read_text())
        rig = json.loads((ART.parent/'joint-tracks.json').read_text())[name]
        directory = ROOT/'assets/avatars'
        spec = json.loads((directory/'motion-manifest.json').read_text())[name]
        w, h = plan['tile']
        with Image.open(directory/(name+'.webp')) as image, Image.open(ART/(name+'.png')) as source:
            atlas, paper = np.array(image.convert('RGBA')), np.array(source.convert('RGBA'))
        for pose, sample in zip(rig['poses'], rig['frames']):
            cx, cy, radius = plan['landmarks'][pose]['collar']
            # Central face pixels are well inside the painted head. A mask that
            # includes skin while removing the red yarn would erase these pixels.
            face = np.s_[cy-radius:cy-4, cx-radius//3:cx+radius//3]
            row, col = divmod(pose, plan['cols'])
            original = paper[row*h:(row+1)*h, col*w:(col+1)*w][face]
            row, col = divmod(spec['schedule'][2*sample], spec['cols'])
            decoded = atlas[row*h:(row+1)*h, col*w:(col+1)*w][face]
            opaque = original[:,:,3] > 230
            self.assertGreater(opaque.sum(), 40, pose)
            self.assertGreater((decoded[:,:,3][opaque] > 180).mean(), .9, pose)

    def test_parcel_pose_keeps_clear_space_beyond_the_boxes(self):
        from story_motion.painted import ART
        with Image.open(ART/'motion-avatar_knitboy-parcels.png') as im:
            # The third transition shows the character alone with both arms
            # holding the boxes. A studio matte previously remained far right.
            alpha=np.array(im.convert('RGBA'))[:200,3*250+165:4*250,3]
        self.assertFalse((alpha>20).any())

    def test_real_camera_jumps_and_matte_failures_from_the_first_cut(self):
        from story_motion.painted import ART
        from story_motion.measurements import validate_drawing_sizes, image_defects
        fixtures=ROOT/'Tests/fixtures/story-camera'
        pairs={'inspector-glasses':(11,29),'avatar_polo-slalom':(25,26),
               'fortune-coin':(19,21),'electric-sprint':(19,21),'avatar_sunny-podium':(3,24)}
        for clip,indices in pairs.items():
            with self.subTest(clip=clip):
                name='motion-'+clip
                plan=json.loads((ART/(name+'.json')).read_text())
                scan=np.array(Image.open(fixtures/(name+'.png')).convert('RGBA'))
                poses=np.hsplit(scan,2)
                with self.assertRaisesRegex(AssertionError,'visible head scale jump'):
                    validate_drawing_sizes(poses,[plan['landmarks'][index] for index in indices])
        trophy=np.array(Image.open(fixtures/'motion-avatar_thumbsup-trophy.png').convert('RGBA'))
        parcel=np.array(Image.open(fixtures/'motion-avatar_knitboy-parcels.png').convert('RGBA'))
        self.assertTrue(image_defects(trophy)[0])
        self.assertTrue(image_defects(parcel)[1])
        sample=np.zeros((80,80,4),np.uint8)
        sample[5:45,5:40]=[210,90,45,255]
        sample[56:68,55:71]=[156,143,138,20]
        self.assertEqual(image_defects(sample)[1],[[55,56,16,12]])

    def test_seated_actors_stay_planted_between_matching_poses(self):
        from story_motion.painted import ART
        from story_motion.measurements import actor_geometry
        for clip,pairs in [('avatar_foldcat-stretch',[(20,21),(37,0)]),
                           ('inspector-glasses',[(11,29)])]:
            name='motion-'+clip
            plan=json.loads((ART/(name+'.json')).read_text())
            w,h=plan['tile']
            sheet=np.array(Image.open(ART/(name+'.png')).convert('RGBA'))
            for pair in pairs:
                with self.subTest(clip=clip,poses=pair):
                    left,right=[actor_geometry(sheet[k//8*h:(k//8+1)*h,k%8*w:(k%8+1)*w]) for k in pair]
                    self.assertLessEqual(max(left[0],right[0])/min(left[0],right[0]),1.08)
                    self.assertLessEqual(abs(left[1]-right[1]),8)
                    self.assertLessEqual(abs(left[2]-right[2]),1)

    def test_long_body_hold_and_resting_camera_change_are_rejected(self):
        from story_motion.beats import check_pose_order
        from story_motion.measurements import check_role_stance
        for ticks in (9,12):
            with self.assertRaisesRegex(AssertionError,'seven ticks'):
                check_pose_order([{'pose':0}]*4+[{'pose':1}]*ticks+[{'pose':0}]*4)
        with self.assertRaisesRegex(AssertionError,'height differs'):
            check_role_stance((52.1,[75,189]),61.2,[75,189])
        with self.assertRaisesRegex(AssertionError,'support moves'):
            check_role_stance((52.1,[75,189]),52.1,[81,189])

class DiskContractTests(unittest.TestCase):
    def test_actual_active_27_and_12_intros(self):
        result=validate_disk(ROOT/'assets/avatars',CATALOG)
        self.assertEqual(result['activeAtlases'],27)
        self.assertEqual(len(result['matteChecks']),27)
        for name,metrics in result['matteChecks'].items():
            self.assertEqual(metrics,{'opaqueEdgeTouches':[],'lowAlphaHazeBlocks':[]},name)

    def test_disk_invalid_manifest_rejected_before_asset_checks(self):
        with tempfile.TemporaryDirectory() as d:
            p=Path(d)/'motion-manifest.json';p.write_text('{}')
            with self.assertRaisesRegex(AssertionError,'catalog27'):validate_disk(d,CATALOG)

    def test_bad_schedule_and_intro_are_rejected(self):
        original=json.loads((ROOT/'assets/avatars/motion-manifest.json').read_text());key='motion-avatar_polo-paddle'
        with tempfile.TemporaryDirectory() as d:
            dest=Path(d)
            for name in original:
                for suffix in ('.webp','-intro.webp'):
                    source=ROOT/'assets/avatars'/(name+suffix)
                    if source.exists():(dest/source.name).symlink_to(source)
            bad=copy.deepcopy(original);bad[key]['schedule'][12]=999
            (dest/'motion-manifest.json').write_text(json.dumps(bad))
            with self.assertRaises(AssertionError):validate_disk(dest,CATALOG)
            (dest/'motion-manifest.json').write_text(json.dumps(original));intro=dest/(key+'-intro.webp');intro.unlink();Image.new('RGBA',(4000,200),'red').save(intro,lossless=True)
            with self.assertRaisesRegex(AssertionError,'intro differs'):validate_disk(dest,CATALOG)

if __name__=='__main__':unittest.main(verbosity=2)
