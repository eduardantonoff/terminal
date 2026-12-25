# Build the pinned dependency without modifying its checkout.
revision=2ac12e98beadedc67cd56e622285a38f369075b8
dependency SwiftTerm https://github.com/migueldeicaza/SwiftTerm.git v1.99.6 "$revision"
term=.build/SwiftTerm
bridge=Integrations/SwiftTerm
# Include compiler and SDK changes, even if their install paths stay the same.
fingerprint=$(
    {
        echo "$revision $target"
        swiftc -version 2>&1
        xcrun --show-sdk-build-version
        shasum -a 256 Scripts/swiftterm.sh Scripts/common.sh "$bridge"/*.patch "$bridge"/PromptSurface.swift
    } | shasum -a 256
)
if [[ ! -s .build/libSwiftTerm.a || ! -s .build/SwiftTerm.swiftmodule || ! -f .build/swiftterm.key ||
      "$(cat .build/swiftterm.key)" != "$fingerprint" ]]; then
    swiftc -module-cache-path .build/modules "$term"/Sources/SwiftTermBuildInfoGenerator/*.swift -o .build/generator
    .build/generator "$term" .build/Info.swift .build/Terminfo.swift
    patch -s -F 0 -o .build/SnapshotTextBuilder.swift "$term/Sources/SwiftTerm/Apple/SnapshotTextBuilder.swift" < "$bridge/surface.patch"
    patch -s -F 0 -o .build/AppleTerminalView.swift "$term/Sources/SwiftTerm/Apple/AppleTerminalView.swift" < "$bridge/decay.patch"
    patch -s -F 0 -o .build/MacTerminalView.swift "$term/Sources/SwiftTerm/Mac/MacTerminalView.swift" < "$bridge/findbar.patch"
    find "$term/Sources/SwiftTerm" -name '*.swift' ! -name SnapshotTextBuilder.swift ! -name AppleTerminalView.swift \
        ! -name MacTerminalView.swift | LC_ALL=C sort > .build/files
    swiftc "${flags[@]}" -O -whole-module-optimization -module-name SwiftTerm -emit-library -static -emit-module \
        -emit-module-path .build/SwiftTerm.swiftmodule @.build/files .build/{SnapshotTextBuilder,AppleTerminalView,MacTerminalView}.swift \
        "$bridge/PromptSurface.swift" .build/Info.swift .build/Terminfo.swift -o .build/libSwiftTerm.a
    echo "$fingerprint" > .build/swiftterm.key
fi
