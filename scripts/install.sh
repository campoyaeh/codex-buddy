#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
source ./scripts/project-files.sh
if [[ $(id -u) == 0 ]]; then
    print -u2 '请以当前登录用户运行安装程序，无需 sudo。'
    exit 1
fi
if ! /usr/bin/python3 --version >/dev/null 2>&1; then
    print -u2 '请先安装 Python 3 和 Apple Command Line Tools（xcode-select --install）。'
    exit 1
fi
if [[ -d Sources ]]; then
    if [[ -z "${CODESIGN_IDENTITY:-}" ]] && ! security find-identity -v -p codesigning 2>/dev/null | grep -Fq '"Codex Buddy Local Signing"'; then
        if [[ -t 0 || "${SETUP_LOCAL_SIGNING:-0}" == "1" ]] && [[ -x ./scripts/setup-local-signing.sh ]]; then
            print '首次安装：正在创建本机长期代码签名证书（仅需确认一次，后续更新不再丢失辅助功能权限）…'
            ./scripts/setup-local-signing.sh || print -u2 '提示：跳过本地签名证书创建，将回退到临时签名。'
        fi
    fi
    ./scripts/build.sh
fi
bundle='工头喵.app'
executable='Contents/MacOS/codex-task-complete-popup'
[[ -f "build/$bundle.zip" && -f build/task_monitor.py ]]
backup_dir="$HOME/.codex/task-manager/backups/$(date +%Y%m%d-%H%M%S)-$$"
mkdir -p "$backup_dir" "$HOME/.codex/bin" "$HOME/Library/LaunchAgents"
app_path="/Applications/$bundle"
legacy_app_path="$HOME/.codex/bin/$bundle"
if [[ ! -w /Applications || -L "$app_path" ]]; then
    print -u2 "请确保 /Applications 可写且正式应用路径不是符号链接。"
    exit 1
fi
app_stage=$(mktemp -d "/Applications/.buddy-install.XXXXXX")
trap 'rm -r "$app_stage"' EXIT
/usr/bin/ditto -x -k "build/$bundle.zip" "$app_stage"
[[ -x "$app_stage/$bundle/$executable" ]]
/usr/bin/codesign --verify --strict "$app_stage/$bundle"
for source_file in codex-task-complete-popup $RUNTIME_NAMES ${NATIVE_SOURCES:t} ${NATIVE_HEADERS:t} CodexTaskCompletePopup.m DesktopObserver.h DesktopObserver.m; do
    if [[ -f "$HOME/.codex/bin/$source_file" ]]; then
        cp "$HOME/.codex/bin/$source_file" "$backup_dir/"
    fi
done
if [[ -d "$HOME/.codex/bin/opencode-plugin" ]]; then
    cp -R "$HOME/.codex/bin/opencode-plugin" "$backup_dir/"
fi
agent_plist="$HOME/Library/LaunchAgents/com.openai.codex-task-complete-popup.watch.plist"
if [[ -f "$agent_plist" ]]; then
    cp "$agent_plist" "$backup_dir/"
fi
/usr/bin/python3 - "$agent_plist.new" "$HOME" "$app_path/$executable" <<'PY'
import plistlib
import sys
from pathlib import Path

home = Path(sys.argv[2])
with open(sys.argv[1], 'wb') as handle:
    plistlib.dump({
        'Label': 'com.openai.codex-task-complete-popup.watch',
        'ProgramArguments': [sys.argv[3], '--watch'],
        'RunAtLoad': True,
        'KeepAlive': {'SuccessfulExit': False},
        'ProcessType': 'Interactive',
        'LimitLoadToSessionType': 'Aqua',
        'ThrottleInterval': 5,
        'StandardOutPath': str(home / '.codex/task-complete-popup-watch.log'),
        'StandardErrorPath': str(home / '.codex/task-complete-popup-watch.log'),
    }, handle)
PY
/usr/bin/plutil -lint "$agent_plist.new"
for source_file in $RUNTIME_NAMES; do
    cp "build/$source_file" "$HOME/.codex/bin/$source_file.new"
    mv "$HOME/.codex/bin/$source_file.new" "$HOME/.codex/bin/$source_file"
done
mkdir -p "$HOME/.codex/bin/opencode-plugin" "$HOME/.codex/bin/avatars"
cp build/opencode-plugin/index.js build/opencode-plugin/package.json "$HOME/.codex/bin/opencode-plugin/"
if [[ -d build/avatars ]]; then
    for artwork in $AVATAR_RESOURCES; do
        cp "build/avatars/${artwork:t}" "$HOME/.codex/bin/avatars/"
    done
fi
if [[ -d Sources ]]; then
    for source_file in $NATIVE_SOURCES $NATIVE_HEADERS; do
        if [[ "$source_file" == Sources/TaskPanel.m ]]; then
            cp "$source_file" "$HOME/.codex/bin/CodexTaskCompletePopup.m"
        else
            cp "$source_file" "$HOME/.codex/bin/"
        fi
    done
fi

cat > "$app_stage/codex-task-complete-popup" <<'SH'
#!/bin/zsh
exec "/Applications/工头喵.app/Contents/MacOS/codex-task-complete-popup" "$@"
SH
chmod +x "$app_stage/codex-task-complete-popup"
service="gui/$(id -u)/com.openai.codex-task-complete-popup.watch"
if launchctl print "$service" >/dev/null 2>&1; then
    if ! launchctl bootout "$service" && launchctl print "$service" >/dev/null 2>&1; then
        exit 1
    fi
fi
if [[ -d "$app_path" ]]; then
    mv "$app_path" "$backup_dir/"
fi
if ! mv "$app_stage/$bundle" "$app_path"; then
    if [[ -d "$backup_dir/$bundle" ]]; then
        mv "$backup_dir/$bundle" "$app_path"
    fi
    if [[ -f "$agent_plist" ]]; then
        launchctl bootstrap "gui/$(id -u)" "$agent_plist" || true
    fi
    exit 1
fi
if [[ -e "$legacy_app_path" && ! -L "$legacy_app_path" ]]; then
    mv "$legacy_app_path" "$backup_dir/legacy-$bundle"
fi
ln -sfn "$app_path" "$legacy_app_path"
mv "$app_stage/codex-task-complete-popup" "$HOME/.codex/bin/codex-task-complete-popup"
mv "$agent_plist.new" "$agent_plist"
launch_ready=0
for attempt in {1..10}; do
    if launchctl bootstrap "gui/$(id -u)" "$agent_plist" > "$HOME/.codex/task-manager/launch-install.log" 2>&1; then
        launch_ready=1
        break
    fi
    # bootout can leave the old service visible while it finishes unloading.
    # A surviving old entry does not mean this bootstrap succeeded.
    sleep 0.3
done
if (( launch_ready == 0 )); then
    cat "$HOME/.codex/task-manager/launch-install.log" >&2
    exit 1
fi
launchctl print "$service" >/dev/null
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$app_path"
/usr/bin/mdimport "$app_path"
legacy_jump_path="$HOME/.codex/bin/工头喵跳转助手.app"
if [[ -d "$legacy_jump_path" ]]; then
    mv "$legacy_jump_path" "$backup_dir/"
fi
/usr/bin/python3 "$HOME/.codex/bin/integrations.py" > "$HOME/.codex/task-manager/integration-install.log"
print '工头喵已安装并启动，将在登录时自动运行。点击菜单栏角色图标进入主面板，或右键选择「退出应用」。'
print '任务监测无需辅助功能权限。Antigravity 一键跳转由「工头喵」直接执行，可在主面板进入「任务跳转授权」。'
print "原有文件备份于 $backup_dir"
