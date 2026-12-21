if [[ $HISTFILE == "$ZDOTDIR/.zsh_history" ]]; then HISTFILE="$HOME/.zsh_history"; fi
unset ZDOTDIR
[[ ! -r "$HOME/.zshrc" ]] || source "$HOME/.zshrc"
PROMPT=''
RPROMPT=''

autoload -Uz add-zsh-hook

# Report only structured values. Never evaluate repository text in the shell.
_prompt_git() {
    emulate -L zsh
    local record branch='' oid='' diff='0:0'
    local -i files=0 untracked=0 skip=0
    while IFS= read -r -d '' record; do
        if (( skip )); then skip=0; continue; fi
        case $record in
            '# branch.head '*) branch=${record#\# branch.head } ;;
            '# branch.oid '*) oid=${record#\# branch.oid } ;;
            '2 '*) (( ++files )); skip=1 ;;
            '1 '*|'u '*) (( ++files )) ;;
            '? '*) (( ++untracked )) ;;
        esac
    done < <(command git --no-optional-locks status --porcelain=v2 --branch -z --untracked-files=normal 2>/dev/null)
    [[ $branch == '(detached)' ]] && branch=@${oid[1,8]}
    if (( files )); then
        local base=HEAD
        [[ $oid != '(initial)' ]] || base=$(command git hash-object -t tree --stdin </dev/null)
        diff=$(command git --no-pager diff --no-ext-diff --no-textconv --numstat "$base" -- 2>/dev/null |
            LC_ALL=C awk '{a+=$1; d+=$2} END {printf "%d:%d",a,d}')
    fi
    # Read the locally recorded default. No network access or guessed branch names.
    local primary=''
    if [[ -n $branch && $branch != @* ]]; then
        primary=$(command git symbolic-ref -q refs/remotes/origin/HEAD 2>/dev/null)
        if [[ $primary == refs/remotes/origin/* ]]; then
            primary=${primary#refs/remotes/origin/}
        else
            primary=''
        fi
        [[ $primary != $branch ]] || primary=''
    fi
    # Colons are forbidden in Git refs. Send one complete snapshot.
    print -r -- "${primary}:${branch}:${files}:${untracked}:$diff"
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
    if [[ ${words[1]:t} == ssh && ${words[2]} == [[:alnum:]_]* && ${words[2]} != *[^a-zA-Z0-9_@.-]* ]]; then
        printf '\033]2;Prompt-SSH:%s\a' "${words[2]##*@}"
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
zstyle ':completion:*' list-colors 'no=0;38;5;222' 'di=0;1;38;5;215' 'ex=0;38;5;221' 'ma=0;1;38;5;214;4'
zstyle ':completion:*:descriptions' format '%F{179}%d%f'
zstyle ':completion:*' verbose yes
bindkey '^I' menu-complete
bindkey -M menuselect '^[' send-break
bindkey -M menuselect '^[[Z' reverse-menu-complete

if (( ! ${+functions[_zsh_autosuggest_start]} )); then
    source "${${(%):-%x}:A:h}/zsh-autosuggestions.zsh"
fi
ZSH_AUTOSUGGEST_STRATEGY=(history)
ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE='fg=#b98b50'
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
