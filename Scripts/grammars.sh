# Prism 1.30.0. Only build-time code reads the npm archive.
archive=.build/prism.tgz
if [[ ! -f "$archive" ]]; then
    curl --retry 3 -fsSL https://registry.npmjs.org/prismjs/-/prismjs-1.30.0.tgz -o "$archive.tmp"
    mv "$archive.tmp" "$archive"
fi
echo "ac16a9106a28c53b6a6313993c816a3a02525fdfefd7614fc1703df915a9fc11  $archive" | shasum -a 256 -c -
mkdir -p .build/prism
tar xzf "$archive" -C .build/prism --strip-components=1 package/components package/LICENSE
cp .build/prism/LICENSE "$1/Prism-LICENSE"
# Load prerequisites before dependent languages (including JSX, TSX and PHP).
{
    for name in core markup css clike regex javascript typescript jsx tsx swift bash sql yaml toml json json5 \
        docker makefile ini markdown c cpp csharp go rust java kotlin scala ruby markup-templating php lua \
        perl dart r powershell graphql nginx scss sass less diff hcl protobuf objectivec groovy gradle git \
        ignore batch vim elixir erlang haskell zig julia clojure latex csv systemd shell-session solidity \
        wasm apacheconf cmake properties log; do
        cat ".build/prism/components/prism-$name.min.js"
        echo ';'
    done
    cat Assets/tokens.js
} > "$1/grammars.js"
