# Package only the zsh-syntax-highlighting runtime and license, never the test suite.
version=0.8.0
name=zsh-syntax-highlighting
archive=.build/$name-$version.tar.gz
if [[ ! -f "$archive" ]]; then
    curl --retry 3 -fsSL "https://codeload.github.com/zsh-users/$name/tar.gz/refs/tags/$version" -o "$archive.tmp"
    mv "$archive.tmp" "$archive"
fi
echo "5981c19ebaab027e356fe1ee5284f7a021b89d4405cc53dc84b476c3aee9cc32  $archive" | shasum -a 256 -c -
target="$1/zsh/$name"
mkdir -p "$target"
tar xzf "$archive" -C "$target" --strip-components=1 \
    "$name-$version"/{.version,.revision-hash,COPYING.md,zsh-syntax-highlighting.zsh} \
    "$name-$version/highlighters/*/*-highlighter.zsh"

# Generate the ZLE styles once at build time from the native viewer's palette.
solar() {
    local color role
    color=$(plutil -extract "$1" raw Assets/solar.json)
    [[ $color =~ ^#[[:xdigit:]]{6}$ ]] || exit 1
    shift
    for role in "$@"; do
        printf ': ${ZSH_HIGHLIGHT_STYLES[%s]:=fg=%s}\n' "$role" "$color"
    done
}
{
    echo 'typeset -gA ZSH_HIGHLIGHT_STYLES'
    solar function arg0 precommand suffix-alias global-alias
    solar keyword reserved-word unknown-token
    solar decorator single-hyphen-option double-hyphen-option assign dollar-double-quoted-argument
    solar string single-quoted-argument double-quoted-argument dollar-quoted-argument
    solar operator commandseparator redirection globbing command-substitution-delimiter process-substitution-delimiter
    solar plain path autodirectory
    solar comment comment
} > "$1/zsh/solar.zsh"
