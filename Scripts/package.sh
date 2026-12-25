#!/bin/bash
# This command only packages locally. Submission to Apple is a separate step.
set -euo pipefail
cd "$(dirname "$0")/.."
bundle=.build/phoshor.app
case ${1:-} in
    --local) label=local ;;
    --submission) label=submission ;;
    --release) label=release ;;
    *) echo "Usage: Scripts/package.sh --local|--submission|--release" >&2; exit 2 ;;
esac
Scripts/verify-bundle.sh "$bundle"
if [[ "$label" != local ]]; then
    signature=$(codesign -dvvv "$bundle" 2>&1)
    if [[ "$signature" != *"Authority=Developer ID Application:"* || "$signature" != *"runtime)"* ||
          "$signature" != *"Timestamp="* ]]; then
        echo "Distribution requires a timestamped Developer ID Application signature and hardened runtime." >&2
        exit 1
    fi
fi
if [[ "$label" == release ]]; then
    xcrun stapler validate "$bundle"
    spctl --assess --type execute --verbose "$bundle"
fi

version=$(plutil -extract CFBundleShortVersionString raw "$bundle/Contents/Info.plist")
build=$(plutil -extract CFBundleVersion raw "$bundle/Contents/Info.plist")
arch=$(lipo -archs "$bundle/Contents/MacOS/phoshor")
name="phoshor-$version-$build-$arch-$label.zip"
stage=$(mktemp -d .build/archive.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
ditto -c -k --keepParent "$bundle" "$stage/$name"
ditto -x -k "$stage/$name" "$stage/extracted"
Scripts/verify-bundle.sh "$stage/extracted/phoshor.app"
diff -qr "$bundle" "$stage/extracted/phoshor.app"
mkdir -p .build/packages
mv "$stage/$name" ".build/packages/$name"
(cd .build/packages && shasum -a 256 "$name" > "$name.sha256" && shasum -a 256 -c "$name.sha256")
echo ".build/packages/$name"
