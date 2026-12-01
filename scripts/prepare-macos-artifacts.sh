#!/bin/sh
# Keep local app bundles out of Spotlight while preserving existing command paths.
set -eu
cd "$(dirname "$0")/.."

artifact_root=.artifacts.noindex
mkdir -p "$artifact_root"

# Validate both paths before moving anything. Never merge or replace old evidence.
for name in build dist; do
    target="$artifact_root/$name"
    if test -L "$name"; then
        if test "$(readlink "$name")" != "$target" || ! test -d "$target"; then
            printf 'Unexpected artifact link: %s\n' "$name" >&2
            exit 1
        fi
    elif test -e "$name"; then
        if ! test -d "$name" || test -e "$target" || test -L "$target"; then
            printf 'Artifact path conflict: %s -> %s\n' "$name" "$target" >&2
            exit 1
        fi
    elif test -L "$target" || { test -e "$target" && ! test -d "$target"; }; then
        printf 'Invalid artifact directory: %s\n' "$target" >&2
        exit 1
    fi
done

for name in build dist; do
    target="$artifact_root/$name"
    if test -L "$name"; then
        continue
    fi
    if test -d "$name"; then
        mv "$name" "$target"
        if ! ln -s "$target" "$name"; then
            mv "$target" "$name"
            exit 1
        fi
    else
        mkdir -p "$target"
        ln -s "$target" "$name"
    fi
done
