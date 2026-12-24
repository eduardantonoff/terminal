if [[ $HISTFILE == "$ZDOTDIR/.zsh_history" ]]; then HISTFILE="$HOME/.zsh_history"; fi
unset ZDOTDIR
[[ ! -r "$HOME/.zshrc" ]] || source "$HOME/.zshrc"
PROMPT=''
RPROMPT=''

autoload -Uz add-zsh-hook

# Report only structured values. Never evaluate repository text in the shell.
_prompt_git() {
    emulate -L zsh
    local ref oid tracking
    local -x LC_ALL=C GIT_NO_LAZY_FETCH=1
    if ref=$(command git symbolic-ref -q HEAD 2>/dev/null); then
        # Compare only the checked-out branch with its locally stored upstream.
        tracking=$(command git for-each-ref --count=1 \
            --format='%(upstream:remotename):%(upstream:track,nobracket)' "$ref" 2>/dev/null) || tracking=':unknown'
        print -r -- "${ref#refs/heads/}:${tracking:-:unborn}"
    else
        oid=$(command git rev-parse --short HEAD 2>/dev/null) || return
        print -r -- "@${oid}::detached"
    fi
}

_prompt_cancel_git() {
    if [[ -n ${_prompt_fd:-} ]]; then
        zle -F "$_prompt_fd" 2>/dev/null
        exec {_prompt_fd}<&-
        unset _prompt_fd
    fi
}

_prompt_git_ready() {
    [[ $1 == ${_prompt_fd:-} ]] || return
    local snapshot=''
    IFS= read -r -u "$1" snapshot
    _prompt_cancel_git
    printf '\033]2;Prompt-Branch:%s\a' "$snapshot"
}

_prompt_context() {
    local result=$?
    emulate -L zsh
    _prompt_cancel_git
    printf '\033]2;phoshor\a'
    if [[ -n ${_prompt_started:-} ]]; then
        printf '\033]133;D;%d\a' "$result"
        unset _prompt_started
        if (( LINES >= 16 && _prompt_gap )); then print -r; fi
    fi
    # Preserve command navigation markers without printing a prompt or a badge row.
    PROMPT=$'%{\e]133;A\a\e]133;B\a%}'
    RPROMPT=''
    local dir=$PWD
    while [[ $dir == /* && $dir != / && ! -e $dir/.git ]]; do dir=${dir:h}; done
    if (( $+commands[git] )) && [[ $dir != / || -n $GIT_DIR ]]; then
        exec {_prompt_fd}< <(_prompt_git)
        zle -F "$_prompt_fd" _prompt_git_ready
    else
        printf '\033]2;Prompt-Branch:\a'
    fi
}

_prompt_before_command() {
    _prompt_cancel_git
    _prompt_gap=1
    [[ $1 == clear || $1 == reset ]] && _prompt_gap=0
    # Only label a plain destination. Never put arguments or credentials in the title.
    local -a words
    words=(${(z)1})
    local target=$words[2]
    if [[ $target == -p && $words[3] == <-> ]]; then target=$words[4]; fi
    if [[ ${words[1]:t} == ssh && $target == [[:alnum:]_]* && $target != *[^a-zA-Z0-9_@.-]* ]]; then
        printf '\033]2;Prompt-SSH:%s\a' "${target##*@}"
    fi
    _prompt_started=1
    printf '\033]133;C\a'
}
add-zsh-hook preexec _prompt_before_command
add-zsh-hook precmd _prompt_context

# Local completions for this app only. Reuse the user's completion definitions.
zmodload zsh/complist
if (( ! ${+functions[compdef]} )); then
    autoload -Uz compinit
    compinit -i -D
fi
zstyle ':completion:*' menu select=1
# Include less common Git commands alongside the common ones.
zstyle ':completion:*:*:git:*' tag-order '*'
zstyle ':completion:*' list-colors 'no=0;38;5;253' 'di=0;1;38;5;255' 'ex=0;38;5;250' 'ma=0;1;38;5;255;4'
zstyle ':completion:*:descriptions' format '%F{247}%d%f'
zstyle ':completion:*' verbose yes
bindkey '^I' menu-complete
bindkey -M menuselect '^[' send-break
bindkey -M menuselect '^[[Z' reverse-menu-complete

if (( ! ${+functions[_zsh_autosuggest_start]} )); then
    source "${${(%):-%x}:A:h}/zsh-autosuggestions.zsh"
fi
ZSH_AUTOSUGGEST_STRATEGY=(history)
ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE='fg=8'
ZSH_AUTOSUGGEST_CLEAR_WIDGETS+=(menu-complete)
KEYTIMEOUT=10
bindkey '^[' autosuggest-clear

bindkey '^R' history-incremental-search-backward
bindkey '^[b' backward-word
bindkey '^[f' forward-word

# Browser navigation never sends Return or submits an existing command.
_prompt_browse() {
    emulate -L zsh
    [[ $LBUFFER == *_PROMPT_CD_* ]] || return
    local encoded=${LBUFFER##*_PROMPT_CD_}
    LBUFFER=${LBUFFER%_PROMPT_CD_*}
    if [[ -n $BUFFER || -n $PREBUFFER ]]; then
        zle -M 'Finish or clear your command before changing folders.'
        return
    fi
    local dest=$(print -rn -- "$encoded" | /usr/bin/base64 -D 2>/dev/null) || return
    [[ $dest == /* && -d $dest ]] || return
    builtin cd -- "$dest" && zle .accept-line
}
zle -N _prompt_browse
bindkey '^[[99~' _prompt_browse

# Prefix-aware arrow history. Control-R retains incremental search.
autoload -Uz up-line-or-beginning-search down-line-or-beginning-search
zle -N up-line-or-beginning-search
zle -N down-line-or-beginning-search
bindkey '^[[A' up-line-or-beginning-search
bindkey '^[[B' down-line-or-beginning-search
bindkey '^[OA' up-line-or-beginning-search
bindkey '^[OB' down-line-or-beginning-search

if [[ -n $PHOSHOR_ASSIST ]]; then
    source "${${(%):-%x}:A:h}/assist.zsh"
fi

if [[ -n $PROMPT_TMUX_SESSION && $PROMPT_TMUX_SESSION != *[^a-zA-Z0-9_-]* ]]; then
    _prompt_session=$PROMPT_TMUX_SESSION
    unset PROMPT_TMUX_SESSION
    if (( $+commands[tmux] )); then
        command tmux new-session -A -s "$_prompt_session"
    else
        print 'tmux unavailable in this shell. Install tmux or check PATH.'
    fi
    unset _prompt_session
fi

# Only new tabs explicitly opened from Connections get this one-shot destination.
if [[ -n ${PHOSHOR_CONNECT:-} ]]; then
    _phoshor_host=$PHOSHOR_CONNECT
    _phoshor_control=${PHOSHOR_CONTROL:-}
    unset PHOSHOR_CONNECT PHOSHOR_CONTROL
    if [[ $_phoshor_host == [a-zA-Z0-9_]* && $_phoshor_host != *[^a-zA-Z0-9_.-]* ]]; then
        printf '\033]2;Prompt-SSH:%s\a' "$_phoshor_host"
        if [[ -n $_phoshor_control ]]; then
            /usr/bin/ssh -M -S "$_phoshor_control" -o ControlPersist=no -- "$_phoshor_host"
        else
            /usr/bin/ssh -- "$_phoshor_host"
        fi
    fi
    unset _phoshor_host _phoshor_control
fi

source "${${(%):-%x}:A:h}/saturn.zsh"
