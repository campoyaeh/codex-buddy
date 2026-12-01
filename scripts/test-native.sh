#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
mkdir -p build
source ./scripts/project-files.sh
version="$(<VERSION)"
native_sources=($NATIVE_SOURCES)
native_sources=(${native_sources:#Sources/TaskPanel.m})
native_sources=(${native_sources:#Sources/InputMirror.m})
clang "-DAPP_FALLBACK_VERSION=\"$version\"" -fobjc-arc -Wno-deprecated-declarations -I Sources -lsqlite3 -framework AppKit -framework QuartzCore -framework CoreImage -framework CoreVideo -weak_framework Vision -framework ApplicationServices -framework Carbon Tests/NativeTests.m Tests/NativeCoreTests.m $native_sources -o build/native-tests
native_test_data_root=$(mktemp -d)
trap 'rm -rf "$native_test_data_root"' EXIT
TASK_PANEL_DATA_DIR="$native_test_data_root/panel" ./build/native-tests --domain-tests "$PWD/Tests/fixtures/contract_vectors.json"
