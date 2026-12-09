#!/usr/bin/env python3
"""Read-only package/manifest check and import smoke test in a temporary copy."""
from itertools import groupby
import hashlib
import json
from pathlib import Path
import plistlib
import shutil
import struct
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
listing = subprocess.run(['zsh','-fc','cd "$1"; source scripts/project-files.sh; print -rl -- $RUNTIME_RESOURCES','_',str(root)],check=True,capture_output=True,text=True)
resources = [Path(p) for p in listing.stdout.splitlines()]
declared = {p for p in resources if p.suffix == '.py'}
assert declared == {p.relative_to(root) for p in (root/'Sources').glob('*.py')}, 'runtime manifest is incomplete'
package_copy = tempfile.TemporaryDirectory(prefix='buddy-bundle-check-')
import atexit
atexit.register(package_copy.cleanup)
subprocess.run(['/usr/bin/ditto','-x','-k',str(root/'build/工头喵.app.zip'),package_copy.name],check=True)
bundle = Path(package_copy.name)/'工头喵.app'
assert not (root/'build/工头喵.app').exists(), "persistent build App can reappear in Spotlight"
info = plistlib.loads((bundle/'Contents/Info.plist').read_bytes())
assert info['CFBundleShortVersionString'] == (root/'VERSION').read_text().strip()
for source in resources:
    expected = hashlib.sha256((root/source).read_bytes()).digest()
    for target in (root/'build'/source.name,bundle/'Contents/Resources'/source.name):
        assert hashlib.sha256(target.read_bytes()).digest() == expected, str(target)
artwork = sorted((root/'assets/avatars').glob('*.png')) + sorted((root/'assets/avatars').glob('*.webp')) + [root/'assets/avatars/motion-manifest.json']
packed_artwork = bundle/'Contents/Resources/avatars'
assert {p.name for p in packed_artwork.iterdir() if p.is_file()} == {p.name for p in artwork}, 'packaged avatar/motion assets differ'
for image in artwork:
    image_data = image.read_bytes()
    if image.suffix == '.png':
        side = 320 if image.name.startswith('avatar-') else 384
        assert image.name.startswith(('role-', 'avatar-')) and image_data[:8] == b'\x89PNG\r\n\x1a\n', image
        assert struct.unpack_from('>II', image_data, 16) == (side, side), f'expected one portrait: {image}'
    expected = hashlib.sha256(image_data).digest()
    for copy in (packed_artwork/image.name, root/'build/avatars'/image.name):
        assert hashlib.sha256(copy.read_bytes()).digest() == expected, str(copy)

def webp_size(path):
    data=path.read_bytes()
    assert data[:4]==b'RIFF' and data[8:12]==b'WEBP', path
    offset=12
    while offset+8<=len(data):
        kind=data[offset:offset+4];length=int.from_bytes(data[offset+4:offset+8],'little');payload=data[offset+8:offset+8+length]
        if kind==b'VP8X':return 1+int.from_bytes(payload[4:7],'little'),1+int.from_bytes(payload[7:10],'little')
        if kind==b'VP8L':
            assert payload[0]==0x2f,path
            bits=int.from_bytes(payload[1:5],'little');return (bits&16383)+1,((bits>>14)&16383)+1
        offset+=8+length+(length&1)
    raise AssertionError(f'lossless WebP size missing: {path}')

motion=json.loads((packed_artwork/'motion-manifest.json').read_text());assert len(motion)==27
roles={};intros=0
for clip,spec in motion.items():
    role=clip[len('motion-'):].rsplit('-',1)[0];roles[role]=roles.get(role,0)+1
    human=role.startswith('avatar_') and role!='avatar_foldcat';w,h=(250,200) if human else (160,128)
    assert spec['cols']==16 and type(spec['rows']) is int and 1<=spec['rows']<=8
    schedule=spec['schedule']
    assert spec['fps']==48 and spec['cyclesPerPair']==1 and len(schedule)==240 and schedule[0]==schedule[-1]==0
    holds=[sum(1 for _ in run) for _,run in groupby(schedule)]
    assert max(holds)<=8 and holds[0]+holds[-1]<=8
    assert all(type(i) is int and 0<=i<16*spec['rows'] for i in spec['schedule'])
    assert webp_size(packed_artwork/(clip+'.webp'))==(16*w,spec['rows']*h)
    if human:
        assert webp_size(packed_artwork/(clip+'-intro.webp'))==(4000,200);intros+=1
assert len(roles)==13 and roles['foreman']==3 and all(n==2 for r,n in roles.items() if r!='foreman') and intros==12
with tempfile.TemporaryDirectory(prefix='buddy-package-check-') as temporary:
    for source in resources:
        shutil.copy2(root/source,Path(temporary)/source.name)
    smoke = 'import sys; sys.path.insert(0,sys.argv[1]); import state_common,providers,task_monitor,task_bridge,integrations,update_apply; assert len(providers.PRODUCTS)==16; print("isolated imports passed")'
    checked = subprocess.run([sys.executable,'-I','-B','-c',smoke,temporary],cwd=temporary,check=True,capture_output=True,text=True)
symbols = subprocess.run(['nm','-j',str(bundle/'Contents/MacOS/codex-task-complete-popup')],check=True,capture_output=True,text=True).stdout
assert not any(name in symbols for name in ('_RunNativeCoreTests','_RunMirrorDomainTests','_RenderCelebration','_OBJC_CLASS_$_CelebrationTestView'))
subprocess.run(['zsh','-n',*[str(root/'scripts'/name) for name in ('build.sh','package.sh','install.sh','test-native.sh','project-files.sh')]],check=True)
print(json.dumps(dict(version=info['CFBundleShortVersionString'],runtime_resources=len(resources),artwork_files=len(artwork),story_clips=len(motion),story_roles=len(roles),human_story_intros=intros,isolated_imports=checked.stdout.strip(),production_excludes_test_symbols=True,install_check='syntax + shared manifest + isolated resource copy; installer not executed'),ensure_ascii=False))
