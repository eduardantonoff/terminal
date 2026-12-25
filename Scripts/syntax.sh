# Sourced by Scripts/common.sh.
dependency tree-sitter https://github.com/tree-sitter/tree-sitter.git v0.25.10 da6fe9beb4f7f67beb75914ca8e0d48ae48d6406
dependency tree-sitter-python https://github.com/tree-sitter/tree-sitter-python.git v0.25.0 293fdc02038ee2bf0e2e206711b69c90ac0d413f
runtime=.build/tree-sitter/lib
grammar=.build/tree-sitter-python/src
syntax=(-I "$runtime/include" -import-objc-header Assets/PythonSyntax.h)
for unit in "$runtime/src/lib.c" "$grammar/parser.c" "$grammar/scanner.c"; do
    obj=".build/syntax-$(basename "$unit" .c).o"
    clang -target "$target" -O2 -I "$runtime/include" -I "$grammar" -c "$unit" -o "$obj"
    syntax+=("$obj")
done
