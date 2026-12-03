#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
source ./scripts/project-files.sh
probe_build_root="$PWD/.artifacts.noindex/mirror-probe"
mkdir -p "$probe_build_root"
probe_sign_identity="Codex Buddy Local Signing"
if ! security find-identity -v -p codesigning 2>/dev/null | rg -Fq "\"$probe_sign_identity\""; then
    print -u2 -- "Existing local test signing identity is unavailable; refusing an ad-hoc identity change."
    exit 1
fi
probe_request="${1:-}"
/usr/bin/python3 - "$probe_build_root" "$PWD" "$probe_request" "$probe_sign_identity" <<'PY'
import hashlib,json,pathlib,sys
build,project=pathlib.Path(sys.argv[1]),pathlib.Path(sys.argv[2])
request=sys.argv[3]; identity=sys.argv[4]
scenarios=['codex-fixture-160','dual-button-queue','strong-context-reconcile',
           'weak-empty-isolation','clipboard-full-restore','single-paste-literals']
options={}
if request and request not in ('all','--remaining'):
    options=json.loads(pathlib.Path(request).expanduser().read_text())
    if not isinstance(options,dict):raise SystemExit('Probe request must be a JSON object')
selected=options.get('scenarios',scenarios)
if not isinstance(selected,list) or len(set(selected))!=len(selected) or any(s not in scenarios for s in selected):
    raise SystemExit('scenarios must be a unique list of supported scenario names')
if options.get('required_runs',20)!=20:raise SystemExit('Every selected group requires exactly 20 trials')
paths=sorted(set([*project.glob('Sources/*.m'),*project.glob('Sources/*.h'),*project.glob('Sources/*.py'),
    project/'Sources/client_registry.json',project/'VERSION',project/'scripts/project-files.sh',
    project/'scripts/build-mirror-probe.sh',project/'Tests/MirrorTransportProbe.m',
    project/'Tests/MirrorQAHost.m',project/'Tests/MirrorQAHost.html']))
manifest={str(p.relative_to(project)):hashlib.sha256(p.read_bytes()).hexdigest() for p in paths}
source_hash=hashlib.sha256(json.dumps(manifest,sort_keys=True,separators=(',',':')).encode()).hexdigest()
report=pathlib.Path(options.get('report_path',str(project/'.workflow/codex-mirror-prod-rd-20261130/DEV/T6-CROSS-PROCESS-PROBE.json'))).expanduser()
if not report.is_absolute():report=project/report
if report.name.startswith('M1-'):raise SystemExit('Refusing to overwrite an M1 evidence report')
config={'host_executable':str(build/'MirrorQAHost.app/Contents/MacOS/MirrorQAHost'),
        'report_path':str(report),'scenarios':selected,'required_runs':20,
        'resume':bool(options.get('resume',True)),'source_version':(project/'VERSION').read_text().strip(),
        'source_hash':source_hash,'source_manifest':manifest,'signing_identity':identity}
(build/'pending-probe-config.json').write_text(json.dumps(config,ensure_ascii=False,indent=2))
PY
build_probe_bundle() {
    local name="$1" bundle="$2" source="$3"
    local app="$probe_build_root/$name.app"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
    /usr/bin/plutil -create xml1 "$app/Contents/Info.plist"
    /usr/bin/plutil -insert CFBundleIdentifier -string "$bundle" "$app/Contents/Info.plist"
    /usr/bin/plutil -insert CFBundleExecutable -string "$name" "$app/Contents/Info.plist"
    /usr/bin/plutil -insert CFBundleName -string "$name" "$app/Contents/Info.plist"
    /usr/bin/plutil -insert CFBundlePackageType -string APPL "$app/Contents/Info.plist"
    /usr/bin/plutil -insert CFBundleVersion -string 2 "$app/Contents/Info.plist"
    /usr/bin/plutil -insert CFBundleShortVersionString -string 2 "$app/Contents/Info.plist"
    /usr/bin/plutil -insert NSHighResolutionCapable -bool true "$app/Contents/Info.plist"
    if [[ "$name" == MirrorQAHost ]]; then
        clang -fobjc-arc -framework AppKit -framework WebKit "$source" -o "$app/Contents/MacOS/$name"
        cp Tests/MirrorQAHost.html "$app/Contents/Resources/"
    else
        local sources=($NATIVE_SOURCES)
        sources=(${sources:#Sources/TaskPanel.m})
        sources=(${sources:#Sources/InputMirror.m})
        clang -fobjc-arc -Wno-deprecated-declarations -I Sources -lsqlite3 -framework AppKit -framework WebKit -framework QuartzCore -framework CoreImage -framework ImageIO -framework CoreVideo -weak_framework Vision -framework ApplicationServices -framework Carbon "$source" $sources -o "$app/Contents/MacOS/$name"
        cp "$probe_build_root/pending-probe-config.json" "$app/Contents/Resources/probe-config.json"
    fi
    codesign --force --sign "$probe_sign_identity" "$app"
}
build_probe_bundle MirrorQAHost org.foreman.tests.MirrorQAHost Tests/MirrorQAHost.m
build_probe_bundle MirrorTransportProbe org.foreman.tests.MirrorTransportProbe Tests/MirrorTransportProbe.m
/usr/bin/python3 - "$probe_build_root" "$PWD" <<'PY'
import hashlib,json,pathlib,sys
build,project=pathlib.Path(sys.argv[1]),pathlib.Path(sys.argv[2])
config=json.loads((build/'pending-probe-config.json').read_text())
changed=[name for name,digest in config['source_manifest'].items()
         if hashlib.sha256((project/name).read_bytes()).hexdigest()!=digest]
if changed:raise SystemExit('Source changed during compilation; rebuild before testing: '+', '.join(changed))
print(json.dumps({'app':str(build/'MirrorTransportProbe.app'),'report_path':config['report_path'],
                  'source_version':config['source_version'],'source_hash':config['source_hash'],
                  'scenarios':config['scenarios'],'signing_identity':config['signing_identity']},ensure_ascii=False,indent=2))
PY
