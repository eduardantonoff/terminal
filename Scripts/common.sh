# Shared by the application, desktop checks and performance benchmark.
mkdir -p .build/modules
target="$(uname -m)-apple-macosx13.0"
flags=(-module-cache-path .build/modules -target "$target")

dependency() {
    local dir=".build/$1" url=$2 tag=$3 commit=$4
    if [[ ! -d "$dir" ]]; then
        git clone --depth 1 --branch "$tag" "$url" "$dir"
    fi
    if [[ "$(git -C "$dir" rev-parse HEAD)" != "$commit" ]] ||
       ! git -C "$dir" diff --quiet HEAD -- ||
       [[ -n "$(git -C "$dir" ls-files --others --exclude-standard)" ]]; then
        echo "Unexpected revision or local changes in $dir. Check the cached source before rebuilding." >&2
        exit 1
    fi
}

prepare_resources() {
    local resources=$1
    mkdir -p "$resources/zsh" "$resources/Fonts"
    cp Assets/*.ttf Assets/OFL.txt Assets/Lucide-LICENSE "$resources/Fonts/"
    cp -R Assets/BrowserIcons Assets/Seti-LICENSE Assets/solar.json "$resources/"
    cp Assets/zsh/{.zshenv,.zprofile,.zshrc,assist.zsh,commands.txt,zsh-autosuggestions.zsh,autosuggestions-LICENSE,saturn.zsh} \
       Assets/Saturn/saturn.py{,.lock} "$resources/zsh/"
    cp .build/SwiftTerm/LICENSE "$resources/SwiftTerm-LICENSE"
    cp .build/tree-sitter/LICENSE "$resources/Tree-sitter-LICENSE"
    cp .build/tree-sitter-python/LICENSE "$resources/Tree-sitter-python-LICENSE"
    bash -eo pipefail Scripts/grammars.sh "$resources"
    bash -euo pipefail Scripts/highlighting.sh "$resources"
}

source Scripts/swiftterm.sh
source Scripts/syntax.sh
app_sources=(Sources/*/*.swift)
compile_app() {
    swiftc "${syntax[@]}" "${flags[@]}" -warnings-as-errors -I .build -L .build -lSwiftTerm "${app_sources[@]}" "$@"
}
