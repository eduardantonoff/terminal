#!/bin/bash
# Extract the native formatter and its license. No Python runtime or network at launch.
set -euo pipefail
version=0.17.1
arch=$(uname -m)
case "$arch" in
    arm64)
        target=11_0_arm64
        path=8e/71/7a9029a81c8206ee01a98f6cfeeb56e6c095af86857581a37045c46d7e94
        sha=29b454f18ca3eeaf37fbf140841dcf27d36109e29dee9aae8acecb68c26c6f74 ;;
    x86_64)
        target=10_12_x86_64
        path=aa/d2/a2e28bc35b083ae51fa07dfba5280a667c8b01ecaee7802fc8849dcd5c46
        sha=8eadb09a788010be29c895418bdfa513e4e1c65e64b94e5b19e4cd381f6cc7fb ;;
    *) exit 1 ;;
esac
archive=".build/ruff-$version-$arch.whl"
if [[ ! -f "$archive" ]]; then
    curl --retry 3 -fsSL "https://files.pythonhosted.org/packages/$path/ruff-$version-py3-none-macosx_$target.whl" -o "$archive.tmp"
    mv "$archive.tmp" "$archive"
fi
echo "$sha  $archive" | shasum -a 256 -c -
unzip -p "$archive" "ruff-$version.data/scripts/ruff" > "$1/ruff"
chmod 755 "$1/ruff"
unzip -p "$archive" "ruff-$version.dist-info/licenses/LICENSE" > "$2/Ruff-LICENSE"
