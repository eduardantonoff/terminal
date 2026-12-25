# ZLE owns the buffer and all insertions. SwiftTerm receives only display rows
# over a private OSC, never the command line or raw history.
typeset -g _pa_token=$PHOSHOR_ASSIST
unset PHOSHOR_ASSIST
zmodload zsh/parameter
zmodload zsh/zselect || return
zmodload zsh/datetime || return
autoload -Uz add-zle-hook-widget
typeset -gA _pa_specs
typeset -ga _pa_choices
typeset -g _pa_snapshot='' _pa_prefix=''
_pa_load() {
    emulate -L zsh
    local scope word hint
    while IFS='|' read -r scope word hint; do
        [[ -n $word && $scope != '#'* ]] || continue
        _pa_specs[$scope]+="$word|$hint;"
    done < "$1/commands.txt"
}
_pa_load "${${(%):-%x}:A:h}"

# Called in a background process. Never evaluate words, source a project file,
# or invoke a command supplied by the current buffer.
_pa_collect() {
    emulate -L zsh
    local scope=$1 prefix=$2 item word hint name row key
    local -a common ranked candidates
    local -A recent seen
    local -i i
    for (( i=HISTCMD-1; i>0 && i>=HISTCMD-150; i-- )); do
        row=${history[$i]}
        if [[ $scope != @ ]]; then
            [[ $row == "$scope "* ]] || continue
            row=${row#"$scope "}
        fi
        key=${row%% *}
        [[ $key == "$prefix"* && $key == [[:alnum:]_-]* && $key != *[^[:alnum:]_.-]* ]] && recent[$key]=1
    done
    # Put flags before file lists, even in very large directories.
    candidates+=("${(@s:;:)_pa_specs[$scope]}")
    case $scope in
        'git switch'|'git checkout'|'git merge'|'git rebase'|'git diff')
            if [[ $prefix != -* && ($scope != 'git diff' || -n $prefix) ]]; then
                local current=$(command git symbolic-ref -q --short HEAD 2>/dev/null)
                for name in "${(@f)$(command git for-each-ref --sort=-committerdate --format='%(refname:short)' refs/heads 2>/dev/null)}"; do
                    [[ $name != "$current" && $name == "$prefix"* && $name != *[^a-zA-Z0-9_./:+@-]* ]] || continue
                    candidates+=("$name|Local branch")
                done
            fi ;;
        'npm run')
            if [[ -f package.json && ! -L package.json ]]; then
                for name in "${(@f)$(/usr/bin/plutil -extract scripts raw -o - package.json 2>/dev/null)}"; do
                    [[ $name != *[^a-zA-Z0-9_./:+@-]* ]] && candidates+=("$name|Project script")
                done
            fi ;;
        'docker logs'|'docker exec'|'docker inspect'|'docker stop'|'docker stats')
            # Only inspect a local engine. Do not contact remote Docker contexts.
            local socket=/var/run/docker.sock docker=${commands[docker]} context=${DOCKER_CONTEXT:-default}
            if [[ -z $DOCKER_CONTEXT && -f $HOME/.docker/config.json ]]; then
                context=$(/usr/bin/plutil -extract currentContext raw -o - "$HOME/.docker/config.json" 2>/dev/null) || context=default
            fi
            [[ $context == desktop-linux ]] && socket=$HOME/.docker/run/docker.sock
            if [[ $context == (default|desktop-linux) && -z $DOCKER_HOST && -S $socket &&
                  $docker == (/usr/local/bin/docker|/opt/homebrew/bin/docker|/Applications/Docker.app/Contents/Resources/bin/docker) ]]; then
                for name in "${(@f)$("$docker" --host "unix://$socket" ps --format '{{.Names}}' 2>/dev/null)}"; do
                    candidates+=("$name|Running container")
                done
            fi ;;
        cd|ls|cat|less|head|tail|python|source|'git add')
            if [[ $prefix != -* ]]; then
                if [[ $scope == source ]]; then
                    for name in .venv/bin/activate venv/bin/activate; do
                        [[ -f $name ]] && candidates+=("$name|Activate Python environment")
                    done
                fi
                for name in "$prefix"*(N[1,80]); do
                    [[ $name != *[^a-zA-Z0-9_./:+@-]* ]] || continue
                    if [[ -d $name ]]; then
                        candidates+=("$name/|Folder")
                    elif [[ $scope != cd && ($scope != python || $name == *.py) ]]; then
                        candidates+=("$name|File")
                    fi
                done
            fi ;;
    esac
    if [[ $scope == @ ]]; then
        for name in ${(o)${(M)${(k)commands}:#${prefix}*}}; do
            [[ $name == "$prefix"* ]] && candidates+=("$name|")
        done
    fi
    for item in "${candidates[@]}"; do
        word=${item%%|*}
        hint=${item#*|}
        [[ -n $word && $word == "$prefix"* && ${#word} -le 100 ]] || continue
        [[ $word != *[^a-zA-Z0-9_./:+@=-]* && $hint != *[\;\|[:cntrl:]]* ]] || continue
        [[ $scope != @ || -n ${commands[$word]} || -n ${builtins[$word]} || -n ${aliases[$word]} ]] || continue
        [[ -z ${seen[$word]} ]] || continue
        seen[$word]=1
        if [[ $word == "$prefix" ]]; then ranked=("$item" "${ranked[@]}")
        elif [[ -n ${recent[$word]} ]]; then ranked+=("$item"); else common+=("$item"); fi
    done
    # Keep Tab on the exact command. Offer common bundled flags immediately
    # after it, ahead of unrelated executables with the same prefix.
    if [[ $scope == @ && -n $prefix && ${ranked[1]%%|*} == "$prefix" ]]; then
        local -a flags
        for item in "${(@s:;:)_pa_specs[$prefix]}"; do
            word=${item%%|*}
            [[ $word == -[[:alnum:]-]* && $word != *[^a-zA-Z0-9-]* ]] || continue
            flags+=("$prefix $item")
            (( $#flags == 3 )) && break
        done
        ranked=("${ranked[1]}" "${flags[@]}" "${ranked[@]:1}")
    fi
    ranked+=("${common[@]}")
    print -r -- "${(j:;:)ranked[1,40]}"
}

_pa_clear() {
    if [[ -n ${_pa_fd:-} ]]; then
        zle -F "$_pa_fd" 2>/dev/null
        exec {_pa_fd}<&-
        unset _pa_fd
    fi
    if (( $#_pa_choices )); then printf '\033]6973;%s:\a' "$_pa_token"; fi
    _pa_choices=()
    _pa_snapshot=''
}

_pa_ready() {
    emulate -L zsh
    [[ $1 == ${_pa_fd:-} ]] || return
    local rows
    IFS= read -r -u "$1" rows
    zle -F "$1"
    exec {_pa_fd}<&-
    unset _pa_fd
    [[ -n $rows && $BUFFER == "$_pa_snapshot" && -z $RBUFFER ]] || return
    local -a entries=( "${(@s:;:)rows}" )
    _pa_choices=("${entries[@]%%|*}")
    printf '\033]6973;%s:%s\a' "$_pa_token" "$rows"
}

_pa_redraw() {
    emulate -L zsh
    if (( PENDING || KEYS_QUEUED_COUNT || ${_pa_menu:-0} )) ||
       [[ -n $RBUFFER || -n $PREBUFFER || $CONTEXT != start || $KEYMAP != (main|emacs|viins) ||
          -z $BUFFER || ${#BUFFER} -gt 160 || $BUFFER == *[^a-zA-Z0-9_./:+@=\ -]* ||
          $BUFFER == ' '* || $BUFFER == *'  '* || $LASTWIDGET == (menu-complete|expand-or-complete|history-incremental-search*|bracketed-paste) ]]; then
        _pa_clear
        return 0
    fi
    [[ $BUFFER != "$_pa_snapshot" ]] || return 0
    _pa_clear
    local scope=@ prefix=$BUFFER
    if [[ $BUFFER == *' '* ]]; then
        scope=${BUFFER% *}
        prefix=${BUFFER##* }
        case $scope in
            python3|python3\ *) scope=python${scope#python3} ;;
            pip3|pip3\ *) scope=pip${scope#pip3} ;;
        esac
        case $scope in
            'python -m pip'|'python -m pip '*|'uv pip'|'uv pip '*) scope=pip${scope#*pip} ;;
        esac
        [[ -n ${_pa_specs[$scope]} || $scope == (cd|cat|head|tail|less|source|'npm run'|'docker inspect'|'docker stop'|'docker stats'|'git merge'|'git rebase') ]] || return 0
    fi
    _pa_snapshot=$BUFFER
    _pa_prefix=$prefix
    _pa_scope=$scope
    _pa_due=$(( EPOCHREALTIME + 0.15 ))
    [[ -n ${_pa_timer:-} ]] || _pa_arm 15
}

# One pending timer per typing burst. Only the final buffer starts a collector.
_pa_arm() {
    exec {_pa_timer}< <(zselect -t "$1"; print -r -- tick)
    zle -F -w "$_pa_timer" _pa_fire
}

_pa_stop_timer() {
    if [[ -n ${_pa_timer:-} ]]; then
        zle -F "$_pa_timer" 2>/dev/null
        exec {_pa_timer}<&-
        unset _pa_timer
    fi
}

_pa_fire() {
    emulate -L zsh
    [[ $1 == ${_pa_timer:-} ]] || return
    _pa_stop_timer
    [[ -n $_pa_snapshot && $BUFFER == "$_pa_snapshot" && -z $RBUFFER ]] || return
    if (( EPOCHREALTIME < _pa_due )); then
        local -i ticks=$(( 1 + 100 * (_pa_due - EPOCHREALTIME) ))
        _pa_arm $(( ticks > 0 ? ticks : 1 ))
        return
    fi
    exec {_pa_fd}< <(_pa_collect "$_pa_scope" "$_pa_prefix")
    zle -F -w "$_pa_fd" _pa_ready
}

_pa_accept() {
    emulate -L zsh
    local -i index=${KEYS[6,-2]}
    local choice=${_pa_choices[$index]}
    if [[ -n $choice && -z $RBUFFER && $BUFFER == "$_pa_snapshot" && $choice == "$_pa_prefix"* ]]; then
        LBUFFER+=${choice#"$_pa_prefix"}
        [[ $choice == (*/|*=) ]] || LBUFFER+=' '
    fi
    _pa_clear
}

# When the user requests native completion before the delay expires,
# do not overlay the shell's own interactive completion menu.
_pa_tab() {
    local -i _pa_menu=1
    _pa_stop_timer
    _pa_clear
    zle menu-complete
    _pa_snapshot=$BUFFER
}
zle -N _pa_tab
bindkey '^I' _pa_tab
ZSH_AUTOSUGGEST_IGNORE_WIDGETS+=('_pa_*')
zle -N _pa_fire
zle -N _pa_ready
zle -N _pa_accept
add-zle-hook-widget line-pre-redraw _pa_redraw
add-zle-hook-widget line-finish _pa_stop_timer
add-zle-hook-widget line-finish _pa_clear
for _pa_i in {1..40}; do bindkey "^[[97;${_pa_i}~" _pa_accept; done
unset _pa_i
