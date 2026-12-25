#!/bin/bash
# Invoked by build.sh under the shared compiler lock.
set -euo pipefail
source Scripts/common.sh

if [[ $1 != app ]]; then
    if [[ $1 == benchmark ]]; then
        driver=(-O -D BENCHMARK Tests/Benchmark.swift)
        binary=.build/test/benchmark
    else
        driver=(Tests/Smoke.swift Tests/Core.swift)
        binary=.build/test/shell-check
    fi
    mkdir -p .build/test/home
    prepare_resources .build/test
    # Keep recall within the current shell without saving test commands between runs.
    printf '\nunset HISTFILE\nSAVEHIST=0\n' >> .build/test/zsh/.zshrc
    compile_app -D SHELL_CHECK Tests/TestEnvironment.swift "${driver[@]}" -o "$binary"
    exit 0
fi

# Assemble a clean bundle. A failed build must leave the last working app intact.
stage=$(mktemp -d .build/package.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
bundle="$stage/phoshor.app"
app="$bundle/Contents"
mkdir -p "$app/MacOS"
cp Assets/Info.plist "$app/Info.plist"
plutil -lint "$app/Info.plist"
prepare_resources "$app/Resources"
cp Assets/Prompt.icns "$app/Resources/phoshor.icns"
compile_app -O -o "$app/MacOS/phoshor"

identity=${SIGN_IDENTITY:--}
signing=(--force --sign "$identity")
if [[ "$identity" != - ]]; then
    signing+=(--options runtime --timestamp)
fi
codesign "${signing[@]}" "$bundle"
Scripts/verify-bundle.sh "$bundle"

if [[ -e .build/phoshor.app ]]; then
    mv .build/phoshor.app "$stage/previous.app"
fi
if ! mv "$bundle" .build/phoshor.app; then
    if [[ -d "$stage/previous.app" ]]; then
        trap - EXIT
        mv "$stage/previous.app" .build/phoshor.app
    fi
    exit 1
fi
echo "Built .build/phoshor.app ($target)"
