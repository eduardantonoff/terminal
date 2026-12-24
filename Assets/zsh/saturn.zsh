# Convert literal questions to a fixed command before zsh parses substitutions,
# quotes, pipes or redirections. The question travels only through stdin.
typeset -g _saturn_script=${${(%):-%x}:A:h}/saturn.py
_saturn_finish() {
    emulate -L zsh
    setopt extendedglob
    local input=${BUFFER##[[:blank:]]#}
    [[ -z $PREBUFFER && $CONTEXT == start && ($input == saturn || $input == saturn[[:space:]]*) ]] || return 0
    typeset -g _saturn_question=${input#saturn}
    BUFFER='saturn'
    POSTDISPLAY=$_saturn_question
}
_saturn_history() {
    [[ $1 != saturn$'\n' ]]
}
function saturn {
    emulate -L zsh
    local question=${_saturn_question:-}
    unset _saturn_question
    if [[ -z ${question//[[:space:]]/} ]]; then
        print -r -- 'Usage: saturn How do I list listening ports?'
        return
    fi
    {
        [[ -n $_pa_token && -t 1 ]] && printf '\033]6974;%s:start\a' "$_pa_token"
        _saturn_request "$question"
    } always {
        [[ -n $_pa_token && -t 1 ]] && printf '\033]6974;%s:stop\a' "$_pa_token"
    }
}
_saturn_request() {
    local question=$1
    if [[ -z ${OPENAI_API_KEY:-} ]]; then
        local app=${_saturn_script:h:h:h}/MacOS/phoshor
        if [[ ! -x $app ]]; then
            print -u2 -r -- 'Saturn needs OPENAI_API_KEY or the installed phoshor app.'
            return 1
        fi
        print -rn -- "$question" | "$app" --saturn
        return $?
    fi
    local runner=${commands[uv]:-}
    [[ -x $runner ]] || runner=/opt/homebrew/bin/uv
    if [[ ! -x $runner ]]; then
        print -u2 -r -- 'Saturn needs uv. Install it with brew install uv.'
        return 1
    fi
    (
        builtin cd -q / || exit 1
        unset PYTHONPATH PYTHONHOME VIRTUAL_ENV
        print -rn -- "$question" | "$runner" --no-config run --locked --script "$_saturn_script"
    )
}
autoload -Uz add-zle-hook-widget add-zsh-hook
add-zle-hook-widget line-finish _saturn_finish
add-zsh-hook zshaddhistory _saturn_history
