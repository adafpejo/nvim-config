autoload -Uz vcs_info
setopt prompt_subst

zstyle ':vcs_info:*' enable git
zstyle ':vcs_info:git:*' check-for-changes true
zstyle ':vcs_info:git:*' stagedstr '+'
zstyle ':vcs_info:git:*' unstagedstr '*'

# Format string - will be modified by hook
zstyle ':vcs_info:git:*' formats '%c%u%b'
zstyle ':vcs_info:git:*' actionformats '%c%u%b (%a)'

zstyle ':vcs_info:git*+set-message:*' hooks git-colors

+vi-git-colors() {
    local bg_color

    if [[ -n "${hook_com[staged]}" || -n "${hook_com[unstaged]}" ]]; then
        bg_color="yellow"
    else
        bg_color="green"
    fi

    # Wrap the entire message with colors
    hook_com[staged]=''
    hook_com[unstaged]=''
    hook_com[branch]="%F{black}%K{${bg_color}} ${hook_com[branch]}${hook_com[staged]}${hook_com[unstaged]} %k%f"
}

precmd() { vcs_info }

PROMPT='%K{blue}%F{white} %n: %k%f%K{cyan}%F{black} %~ %k%f${vcs_info_msg_0_}# '
