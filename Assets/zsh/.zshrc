if [[ $HISTFILE == "$ZDOTDIR/.zsh_history" ]]; then HISTFILE="$HOME/.zsh_history"; fi
unset ZDOTDIR
[[ ! -r "$HOME/.zshrc" ]] || source "$HOME/.zshrc"
PROMPT=''
RPROMPT=''

autoload -Uz add-zsh-hook

_prompt_context() {
    local result=$?
    emulate -L zsh
    printf '\033]2;lumen\a'
    if [[ -n ${_prompt_started:-} ]]; then
        printf '\033]133;D;%d\a' "$result"
        unset _prompt_started
        if (( LINES >= 16 && _prompt_gap )); then print -r; fi
    fi
    # Preserve command navigation markers without printing a prompt or a badge row.
    PROMPT=$'%{\e]133;A\a\e]133;B\a%}'
    RPROMPT=''
}

_prompt_before_command() {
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

if [[ -n $LUMEN_ASSIST ]]; then
    source "${${(%):-%x}:A:h}/assist.zsh"
fi

if [[ -n $PROMPT_TMUX_SESSION && $PROMPT_TMUX_SESSION != *[^a-zA-Z0-9_-]* ]]; then
    _prompt_session=$PROMPT_TMUX_SESSION
    _prompt_reattach=${LUMEN_REATTACH:-}
    unset PROMPT_TMUX_SESSION LUMEN_REATTACH
    if (( $+commands[tmux] )); then
        if [[ $_prompt_reattach == 1 ]]; then
            command tmux attach-session -t "=$_prompt_session" ||
                print -r -- "Could not restore tmux session $_prompt_session. Local shell ready."
        else
            command tmux new-session -A -s "$_prompt_session"
        fi
    else
        print 'tmux unavailable in this shell. Install tmux or check PATH.'
    fi
    unset _prompt_session _prompt_reattach
fi

# Only new tabs explicitly opened from Connections get this one-shot destination.
if [[ -n ${LUMEN_CONNECT:-} ]]; then
    _lumen_host=$LUMEN_CONNECT
    _lumen_control=${LUMEN_CONTROL:-}
    unset LUMEN_CONNECT LUMEN_CONTROL
    if [[ $_lumen_host == [a-zA-Z0-9_]* && $_lumen_host != *[^a-zA-Z0-9_.-]* ]]; then
        printf '\033]2;Prompt-SSH:%s\a' "$_lumen_host"
        if [[ -n $_lumen_control ]]; then
            /usr/bin/ssh -M -S "$_lumen_control" -o ControlPersist=no -- "$_lumen_host"
        else
            /usr/bin/ssh -- "$_lumen_host"
        fi
        if (( $? == 255 )); then
            print -r -- "SSH disconnected. Use Session → Reconnect SSH… to retry."
        fi
    fi
    unset _lumen_host _lumen_control
fi

source "${${(%):-%x}:A:h}/saturn.zsh"

# Register after the other ZLE widgets. Keep a user's own highlighter in charge.
if [[ -o zle && -z ${NO_COLOR:-} ]] && (( ! $+functions[_zsh_highlight] && ! $+functions[-fast-highlight-process] )); then
    source "${${(%):-%x}:A:h}/solar.zsh"
    : ${ZSH_HIGHLIGHT_MAXLENGTH:=8192}
    source "${${(%):-%x}:A:h}/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh"
fi
