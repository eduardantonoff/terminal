#!/bin/bash
set -eu
cd "$(dirname "$0")"
app=".build/phoshor.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>phoshor</string>
<key>CFBundleIdentifier</key><string>local.lumen.console</string>
<key>CFBundleDisplayName</key><string>phoshor</string>
<key>CFBundleName</key><string>phoshor</string>
<key>CFBundleIconFile</key><string>phoshor.icns</string>
<key>ATSApplicationFontsPath</key><string>Fonts</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>100</string>
<key>CFBundleShortVersionString</key><string>1.0.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSDocumentsFolderUsageDescription</key><string>phoshor needs access to open project folders in Documents and restore terminal tabs.</string>
<key>CFBundleDocumentTypes</key><array><dict>
<key>CFBundleTypeName</key><string>Folder</string>
<key>CFBundleTypeRole</key><string>Viewer</string>
<key>LSHandlerRank</key><string>Alternate</string>
<key>LSItemContentTypes</key><array><string>public.folder</string></array>
</dict></array>
<key>NSServices</key><array><dict>
<key>NSMenuItem</key><dict><key>default</key><string>Open in phoshor</string></dict>
<key>NSMessage</key><string>openInPrompt</string>
<key>NSPortName</key><string>phoshor</string>
<key>NSSendTypes</key><array><string>public.file-url</string></array>
<key>NSRequiredContext</key><dict/>
</dict></array>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
</dict></plist>
PLIST
mkdir -p "$app/Resources/Fonts"
cp Assets/*.ttf Assets/OFL.txt Assets/Lucide-LICENSE "$app/Resources/Fonts/"
cp -R Assets/BrowserIcons Assets/Seti-LICENSE "$app/Resources/"
cp Assets/Prompt.icns "$app/Resources/phoshor.icns"
mkdir -p "$app/Resources/zsh"
cp Assets/zsh/.zshenv Assets/zsh/.zprofile Assets/zsh/.zshrc Assets/zsh/assist.zsh Assets/zsh/commands.txt Assets/zsh/zsh-autosuggestions.zsh Assets/zsh/autosuggestions-LICENSE "$app/Resources/zsh/"
cp Assets/zsh/saturn.zsh Assets/Saturn/saturn.py Assets/Saturn/saturn.py.lock "$app/Resources/zsh"/
term=.build/SwiftTerm
rev=2ac12e98beadedc67cd56e622285a38f369075b8
if [[ ! -d "$term" ]]; then
    git clone --depth 1 --branch v1.99.6 https://github.com/migueldeicaza/SwiftTerm.git "$term"
fi
[[ "$(git -C "$term" rev-parse HEAD)" == "$rev" ]] || exit 1
flags=(-module-cache-path .build/modules -target "$(uname -m)-apple-macosx13.0")
if [[ ! -f .build/libSwiftTerm.a || ! -f .build/SwiftTerm.swiftmodule || Assets/PromptSurface.swift -nt .build/libSwiftTerm.a || Assets/decay.patch -nt .build/libSwiftTerm.a || Assets/surface.patch -nt .build/libSwiftTerm.a ]]; then
    swiftc -module-cache-path .build/modules "$term"/Sources/SwiftTermBuildInfoGenerator/*.swift -o .build/generator
    .build/generator "$term" .build/Info.swift .build/Terminfo.swift
    patch -s -o .build/SnapshotTextBuilder.swift "$term/Sources/SwiftTerm/Apple/SnapshotTextBuilder.swift" < Assets/surface.patch
    patch -s -o .build/AppleTerminalView.swift "$term/Sources/SwiftTerm/Apple/AppleTerminalView.swift" < Assets/decay.patch
    find "$term/Sources/SwiftTerm" -name '*.swift' ! -name SnapshotTextBuilder.swift ! -name AppleTerminalView.swift > .build/files
    echo .build/AppleTerminalView.swift >> .build/files
    echo Assets/PromptSurface.swift >> .build/files
    echo .build/SnapshotTextBuilder.swift >> .build/files
    swiftc "${flags[@]}" -O -whole-module-optimization -module-name SwiftTerm -emit-library -static -emit-module -emit-module-path .build/SwiftTerm.swiftmodule @.build/files .build/Info.swift .build/Terminfo.swift -o .build/libSwiftTerm.a
fi
cp "$term/LICENSE" "$app/Resources/SwiftTerm-LICENSE"
. Assets/syntax.sh
bash -e Assets/grammars.sh "$app/Resources"
cp .build/tree-sitter/LICENSE "$app/Resources/Tree-sitter-LICENSE"
cp .build/tree-sitter-python/LICENSE "$app/Resources/Tree-sitter-python-LICENSE"
swiftc "${syntax[@]}" "${flags[@]}" -I .build -L .build -lSwiftTerm -O Sources/*.swift -o "$app/MacOS/phoshor"
codesign --force --sign "${SIGN_IDENTITY:--}" .build/phoshor.app
codesign --verify --strict .build/phoshor.app
