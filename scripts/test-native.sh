#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
mkdir -p build/avatars
# The unbundled test host resolves artwork beside its executable.
source ./scripts/project-files.sh
cp -p $AVATAR_RESOURCES build/avatars/
version="$(<VERSION)"
native_sources=($NATIVE_SOURCES)
native_sources=(${native_sources:#Sources/TaskPanel.m})
native_sources=(${native_sources:#Sources/InputMirror.m})
clang "-DAPP_FALLBACK_VERSION=\"$version\"" -fobjc-arc -Wno-deprecated-declarations -I Sources -lsqlite3 -framework AppKit -framework QuartzCore -framework CoreImage -framework ImageIO -framework CoreVideo -weak_framework Vision -framework ApplicationServices -framework Carbon Tests/NativeTests.m Tests/NativeCoreTests.m $native_sources -o build/native-tests
native_test_data_root=$(mktemp -d)
trap 'rm -rf "$native_test_data_root"' EXIT
# Reproduce a standalone preview beside a same-named artist's working image.
cp build/native-tests "$native_test_data_root/native-tests"
mkdir -p "$native_test_data_root/avatars"
cp artwork/motion-keys/avatar_bear-type.png "$native_test_data_root/avatar-bear.png"
cp "$native_test_data_root/avatar-bear.png" "$native_test_data_root/avatars/avatar-bear.png"
TASK_PANEL_DATA_DIR="$native_test_data_root/panel" "$native_test_data_root/native-tests" --domain-tests "$PWD/Tests/fixtures/contract_vectors.json"
