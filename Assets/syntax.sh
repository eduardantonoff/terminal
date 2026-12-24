# Sourced by the app and smoke-test builds from the project root.
syntax_dependency() {
    local path=".build/$1"
    if [[ ! -d "$path" ]]; then
        git clone --depth 1 --branch "$2" "https://github.com/tree-sitter/$1.git" "$path"
    fi
    [[ "$(git -C "$path" rev-parse HEAD)" == "$3" ]] || { echo "Unexpected revision of $1" >&2; exit 1; }
}
syntax_dependency tree-sitter v0.25.10 da6fe9beb4f7f67beb75914ca8e0d48ae48d6406
syntax_dependency tree-sitter-python v0.25.0 293fdc02038ee2bf0e2e206711b69c90ac0d413f
runtime=.build/tree-sitter/lib
grammar=.build/tree-sitter-python/src
syntax=( -I "$runtime/include" -import-objc-header Assets/PythonSyntax.h )
for unit in "$runtime/src/lib.c" "$grammar/parser.c" "$grammar/scanner.c"; do
    obj=".build/syntax-$(basename "$unit" .c).o"
    if [[ ! -f "$obj" || "$unit" -nt "$obj" || Assets/syntax.sh -nt "$obj" ]]; then
        clang -mmacosx-version-min=13.0 -O2 -I "$runtime/include" -I "$(dirname "$unit")" -c "$unit" -o "$obj"
    fi
    syntax+=("$obj")
done
