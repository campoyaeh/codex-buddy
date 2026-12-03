#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
source ./scripts/project-files.sh
version="${1:-$(<VERSION)}"
[[ "$version" == <->.<->.<-> ]]
sh ./scripts/prepare-macos-artifacts.sh
mkdir -p build
stage=$(mktemp -d "$PWD/build/.bundle-stage.XXXXXX")
trap 'rm -rf "$stage"' EXIT
binary="build/codex-task-complete-popup"
clang -arch arm64 -arch x86_64 -mmacosx-version-min=12.0 -fobjc-arc -Wall -Wextra -Wno-unused-parameter -Wno-deprecated-declarations "-DAPP_FALLBACK_VERSION=\"$version\"" -lsqlite3 -framework AppKit -framework QuartzCore -framework CoreImage -framework ImageIO -framework CoreVideo -weak_framework Vision -framework ApplicationServices -framework Carbon $NATIVE_SOURCES -o "$binary"
bundle="$stage/工头喵.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources/avatars" build/avatars
cp Sources/Info.plist "$bundle/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :CFBundleShortVersionString string $version" -c "Add :CFBundleVersion string $version" "$bundle/Contents/Info.plist"
cp assets/foreman-app-icon.icns "$bundle/Contents/Resources/Foreman.icns"
if [[ -d assets/avatars ]]; then
    cp $AVATAR_RESOURCES "$bundle/Contents/Resources/avatars/"
    cp $AVATAR_RESOURCES build/avatars/
fi
cp "$binary" "$bundle/Contents/MacOS/"
cp $RUNTIME_RESOURCES "$bundle/Contents/Resources/"
mkdir -p "$bundle/Contents/Resources/opencode-plugin" build/opencode-plugin
cp Sources/opencode-plugin/index.js Sources/opencode-plugin/package.json "$bundle/Contents/Resources/opencode-plugin/"
sign_identity="${CODESIGN_IDENTITY:-}"
if [[ -z "$sign_identity" ]]; then
    if security find-identity -v -p codesigning 2>/dev/null | grep -Fq '"Codex Buddy Local Signing"'; then sign_identity="Codex Buddy Local Signing"; else sign_identity="-"; fi
fi
/usr/bin/codesign --force --deep --sign "$sign_identity" "$bundle"
/usr/bin/codesign --verify --deep --strict "$bundle"
# A .noindex directory does not stop Launch Services from registering an App.
# Persist only a signed ZIP; consumers unpack it into their short-lived staging directory.
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$bundle" "$stage/工头喵.app.zip"
if [[ -d build/工头喵.app ]]; then
    /usr/bin/ditto -c -k --sequesterRsrc --keepParent build/工头喵.app "$stage/previous.app.zip"
    mv "$stage/previous.app.zip" build/工头喵.previous.app.zip
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$PWD/build/工头喵.app" >/dev/null 2>&1 || true
    mv build/工头喵.app "$stage/previous.app"
fi
mv "$stage/工头喵.app.zip" build/工头喵.app.zip
# These flat copies support existing absolute hook paths and the CLI installer.
cp $RUNTIME_RESOURCES build/
cp Sources/opencode-plugin/index.js Sources/opencode-plugin/package.json build/opencode-plugin/
print "Built v$version: build/工头喵.app.zip"
