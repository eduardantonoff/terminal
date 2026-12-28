#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bundle=${1:-.build/lumen.app}
contents="$bundle/Contents"
resources="$contents/Resources"
codesign --verify --strict --verbose=1 "$bundle"
plutil -lint "$contents/Info.plist"
cmp Assets/Info.plist "$contents/Info.plist"
executable=$(plutil -extract CFBundleExecutable raw "$contents/Info.plist")
[[ -x "$contents/MacOS/$executable" ]]
[[ -x "$contents/MacOS/ruff" && -s "$resources/Ruff-LICENSE" ]]
codesign --verify --strict "$contents/MacOS/ruff"
"$contents/MacOS/ruff" --version
for item in lumen.icns grammars.js {Seti,SwiftTerm,Prism,Tree-sitter,Tree-sitter-python}-LICENSE \
    Fonts/{OFL.txt,Lucide-LICENSE,JetBrainsMono-{Regular,Bold,Thin,Italic,BoldItalic}.ttf} \
    zsh/solar.zsh zsh/zsh-syntax-highlighting/{.version,.revision-hash,COPYING.md,zsh-syntax-highlighting.zsh,highlighters/main/main-highlighter.zsh} \
    zsh/{.zprofile,.zshenv,.zshrc,assist.zsh,commands.txt,saturn.zsh,saturn.py,saturn.py.lock,zsh-autosuggestions.zsh,autosuggestions-LICENSE}; do
    if [[ ! -s "$resources/$item" ]]; then
        echo "Missing bundle resource $item" >&2
        exit 1
    fi
done
diff -qr Assets/BrowserIcons "$resources/BrowserIcons"
cmp Assets/solar.json "$resources/solar.json"
for source in Assets/zsh/{.zprofile,.zshenv,.zshrc,assist.zsh,commands.txt,saturn.zsh,zsh-autosuggestions.zsh} Assets/Saturn/saturn.py{,.lock}; do
    cmp "$source" "$resources/zsh/${source##*/}"
done
if [[ -n "$(find "$bundle" \( -name '.env*' -o -name '*.p8' -o -name '*.p12' -o -name '.zsh_history' \
        -o -name '__pycache__' -o -name '*.pyc' -o -name '*.log' -o -type l \) -print)" ]]; then
    echo "Unexpected local files or symlinks in app bundle" >&2
    exit 1
fi
if LC_ALL=C grep -aqE 'checkShell|EDIT-23|should-disappear' "$contents/MacOS/$executable"; then
    echo "Desktop test fixture found in application executable" >&2
    exit 1
fi
echo "Verified $bundle ($(lipo -archs "$contents/MacOS/$executable"))"
