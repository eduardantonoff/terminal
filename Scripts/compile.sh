#!/bin/bash
# Invoked by build.sh under the shared compiler lock.
set -euo pipefail
source Scripts/common.sh

if [[ $1 != app ]]; then
    if [[ $1 == benchmark ]]; then
        driver=(-O -D BENCHMARK Tests/Benchmark.swift)
        binary=.build/test/benchmark
    else
        driver=(Tests/Smoke.swift Tests/Core.swift Tests/Feishu.swift Tests/Codex.swift)
        binary=.build/test/shell-check
    fi
    mkdir -p .build/test/home
    prepare_resources .build/test
    bash Scripts/ruff.sh .build/test .build/test
    .build/test/ruff --version
    # Keep recall within the current shell without saving test commands between runs.
    printf '\nunset HISTFILE\nSAVEHIST=0\n' >> .build/test/zsh/.zshrc
    compile_app -D SHELL_CHECK Tests/TestEnvironment.swift "${driver[@]}" -o "$binary"
    exit 0
fi

# Assemble a clean bundle. A failed build must leave the last working app intact.
stage=$(mktemp -d .build/package.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
bundle="$stage/lumen.app"
app="$bundle/Contents"
mkdir -p "$app/MacOS"
cp Assets/Info.plist "$app/Info.plist"
plutil -lint "$app/Info.plist"
prepare_resources "$app/Resources"
bash Scripts/ruff.sh "$app/MacOS" "$app/Resources"
cp Assets/lumen.icns "$app/Resources/lumen.icns"
compile_app -O -o "$app/MacOS/lumen"

identity=${SIGN_IDENTITY:--}
signing=(--force --sign "$identity")
if [[ "$identity" != - ]]; then
    signing+=(--options runtime --timestamp)
fi
codesign "${signing[@]}" "$app/MacOS/ruff"
codesign "${signing[@]}" "$bundle"
Scripts/verify-bundle.sh "$bundle"

if [[ -e .build/lumen.app ]]; then
    mv .build/lumen.app "$stage/previous.app"
fi
if ! mv "$bundle" .build/lumen.app; then
    if [[ -d "$stage/previous.app" ]]; then
        trap - EXIT
        mv "$stage/previous.app" .build/lumen.app
    fi
    exit 1
fi
echo "Built .build/lumen.app ($target)"
