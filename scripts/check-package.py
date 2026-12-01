#!/usr/bin/env python3
"""Read-only package/manifest check and import smoke test in a temporary copy."""
import hashlib
import json
from pathlib import Path
import plistlib
import shutil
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
with tempfile.TemporaryDirectory(prefix='buddy-package-check-') as temporary:
    for source in resources:
        shutil.copy2(root/source,Path(temporary)/source.name)
    smoke = 'import sys; sys.path.insert(0,sys.argv[1]); import state_common,providers,task_monitor,task_bridge,integrations,update_apply; assert len(providers.PRODUCTS)==16; print("isolated imports passed")'
    checked = subprocess.run([sys.executable,'-I','-B','-c',smoke,temporary],cwd=temporary,check=True,capture_output=True,text=True)
symbols = subprocess.run(['nm','-j',str(bundle/'Contents/MacOS/codex-task-complete-popup')],check=True,capture_output=True,text=True).stdout
assert not any(name in symbols for name in ('_RunNativeCoreTests','_RunMirrorDomainTests','_RenderCelebration','_OBJC_CLASS_$_CelebrationTestView'))
subprocess.run(['zsh','-n',*[str(root/'scripts'/name) for name in ('build.sh','package.sh','install.sh','test-native.sh','project-files.sh')]],check=True)
print(json.dumps(dict(version=info['CFBundleShortVersionString'],runtime_resources=len(resources),isolated_imports=checked.stdout.strip(),production_excludes_test_symbols=True,install_check='syntax + shared manifest + isolated resource copy; installer not executed'),ensure_ascii=False))
